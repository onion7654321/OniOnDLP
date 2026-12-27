import 'dart:async';
import 'dart:io';

// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:media_kit/media_kit.dart';
import 'package:media_kit_video/media_kit_video.dart';

import 'queue.dart' show timestamp;

class PreviewSource {
  const PreviewSource(
    this.uri, {
    this.height,
    this.audio,
    this.headers = const {},
  });

  final Uri uri;
  final int? height;
  final Uri? audio;
  final Map<String, String> headers;

  String get label => height == null ? 'Source' : '${height}p';

  static PreviewSource? fromMetadata(Object? data) {
    if (data is! Map) return null;
    final uri = _webUri(data['url']);
    if (uri == null) return null;
    final height = data['height'];
    return PreviewSource(
      uri,
      height: height is int && height > 0 ? height : null,
      audio: _webUri(data['audio_url']),
      headers: Map<String, String>.from(data['headers'] as Map? ?? const {}),
    );
  }

  static Uri? _webUri(Object? value) {
    final uri = value is String ? Uri.tryParse(value) : null;
    return uri != null &&
            ['http', 'https'].contains(uri.scheme) &&
            uri.hasAuthority
        ? uri
        : null;
  }
}

class PreviewVisibility extends InheritedWidget {
  const PreviewVisibility({
    required this.visible,
    required super.child,
    super.key,
  });
  final bool visible;
  static bool of(BuildContext context) =>
      context
          .dependOnInheritedWidgetOfExactType<PreviewVisibility>()
          ?.visible ??
      true;

  @override
  bool updateShouldNotify(PreviewVisibility oldWidget) =>
      visible != oldWidget.visible;
}

class PreviewDialog extends StatefulWidget {
  const PreviewDialog({
    required this.title,
    required this.sources,
    this.live = false,
    this.onClose,
    this.position,
    this.onPosition,
    super.key,
  }) : assert(sources.length > 0);

  final String title;
  final List<PreviewSource> sources;
  final bool live;
  final VoidCallback? onClose;
  final Duration? position;
  final ValueChanged<Duration>? onPosition;

  @override
  State<PreviewDialog> createState() => _PreviewDialogState();
}

class _PreviewDialogState extends State<PreviewDialog> {
  static const _rates = [0.25, 0.5, 0.75, 1.0, 1.25, 1.5, 1.75, 2.0];

  Player? _player;
  VideoController? _video;
  late PreviewSource _source = widget.sources.first;
  Completer<bool>? _loadingTracks;
  Duration? _scrubPosition;
  String? _error;
  String? _notice;
  bool _loading = true;
  bool _copied = false;
  bool _visible = true;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final visible = PreviewVisibility.of(context);
    if (_visible && !visible) {
      _copied = false;
      final player = _player;
      if (player != null) {
        if (!widget.live && !_loading) {
          widget.onPosition?.call(player.state.position);
        }
        unawaited(player.pause());
      }
    }
    _visible = visible;
  }

  double _volume = 100;
  double _audibleVolume = 100;
  double _rate = 1;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) unawaited(_open());
    });
  }

  Future<void> _open() async {
    try {
      MediaKit.ensureInitialized();
      final player = _player = Player();
      final localOnWindows = Platform.isWindows && _source.uri.scheme == 'file';
      setState(
        () => _video = VideoController(
          player,
          configuration: VideoControllerConfiguration(
            enableHardwareAcceleration: !localOnWindows,
            hwdec: localOnWindows ? 'no' : null,
          ),
        ),
      );
      await _load(player, _source, play: true, position: widget.position);
    } catch (_) {
      if (mounted) setState(() => _error = 'Could not play this preview.');
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  Future<void> _load(
    Player player,
    PreviewSource source, {
    required bool play,
    Duration? position,
  }) async {
    final ready = _loadingTracks = Completer<bool>();
    final tracks = player.stream.tracks.listen((tracks) {
      final hasMedia = [
        ...tracks.video,
        ...tracks.audio,
      ].any((track) => track.id != 'auto' && track.id != 'no');
      if (hasMedia && !ready.isCompleted) ready.complete(true);
    });
    final errors = player.stream.error.listen((_) {
      if (!ready.isCompleted) ready.complete(false);
    });
    try {
      await player.open(
        Media(source.uri.toString(), httpHeaders: source.headers),
        play: false,
      );
      if (!mounted) return;
      if (!await ready.future.timeout(const Duration(seconds: 20))) {
        throw StateError('Preview tracks could not be loaded.');
      }
      if (!mounted) return;
      final audio = source.audio;
      final platform = player.platform;
      if (platform is NativePlayer) {
        String? userAgent;
        String? referrer;
        final extraHeaders = <String>[];
        if (audio != null) {
          for (final entry in source.headers.entries) {
            final key = entry.key.toLowerCase();
            final value = entry.value;
            if (key.contains('\n') ||
                key.contains('\r') ||
                value.contains('\n') ||
                value.contains('\r')) {
              continue;
            }
            if (key == 'user-agent') {
              userAgent = value;
            } else if (key == 'referer') {
              referrer = value;
            } else if (!value.contains(',')) {
              extraHeaders.add('${entry.key}: $value');
            }
          }
        }
        await platform.setProperty('user-agent', userAgent ?? '');
        await platform.setProperty('referrer', referrer ?? '');
        await platform.setProperty('http-header-fields', extraHeaders.join(','));
      }
      if (audio != null) {
        await player.setAudioTrack(AudioTrack.uri(audio.toString()));
      }
      if (mounted &&
          position != null &&
          platform is NativePlayer &&
          await platform.getProperty('seekable') == 'yes' &&
          mounted) {
        final length = player.state.duration;
        await player.seek(
          length > Duration.zero && position >= length
              ? Duration.zero
              : position,
        );
      }
      if (mounted && play && _visible) await player.play();
    } finally {
      _loadingTracks = null;
      await tracks.cancel();
      await errors.cancel();
    }
  }

  Future<void> _changeQuality(Player player, PreviewSource? source) async {
    if (source == null || source == _source || _loading) return;
    final previous = _source;
    final play = player.state.playing;
    final position = !widget.live && player.state.position > Duration.zero
        ? player.state.position
        : null;
    setState(() {
      _source = source;
      _loading = true;
      _error = null;
      _notice = null;
      _copied = false;
      _scrubPosition = null;
    });
    try {
      await _load(player, source, play: play, position: position);
    } catch (_) {
      if (!mounted) return;
      setState(() => _source = previous);
      try {
        await _load(player, previous, play: play, position: position);
        if (mounted) setState(() => _notice = 'Could not switch quality.');
      } catch (_) {
        if (mounted) setState(() => _error = 'Could not play this preview.');
      }
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  void _setVolume(Player player, double volume) {
    setState(() {
      _volume = volume;
      if (volume > 0) _audibleVolume = volume;
    });
    unawaited(player.setVolume(volume));
  }

  @override
  void dispose() {
    final loading = _loadingTracks;
    if (loading != null && !loading.isCompleted) loading.complete(false);
    unawaited(_player?.dispose());
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final player = _player;
    return AlertDialog(
      title: Text(widget.title, maxLines: 1, overflow: TextOverflow.ellipsis),
      contentPadding: const EdgeInsets.fromLTRB(24, 12, 24, 4),
      content: SizedBox(
        width: 740,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Flexible(
              child: AspectRatio(
                aspectRatio: 16 / 9,
                child: ColoredBox(
                  color: Colors.black,
                  child: Stack(
                    alignment: Alignment.center,
                    children: [
                      if (_video != null)
                        Video(controller: _video!, controls: NoVideoControls),
                      if (_loading)
                        const CircularProgressIndicator(color: Colors.white),
                    ],
                  ),
                ),
              ),
            ),
            if ((_error ?? _notice) case final message?)
              Padding(
                padding: const EdgeInsets.only(top: 12),
                child: Text(message),
              ),
            if (player != null) ...[
              _controls(player),
              _playbackOptions(player),
            ],
          ],
        ),
      ),
      actions: [
        TextButton.icon(
          onPressed: player == null || _loading || _error != null
              ? null
              : () async {
                  await Clipboard.setData(
                    ClipboardData(
                      text: timestamp(player.state.position.inSeconds),
                    ),
                  );
                  if (mounted && _visible) setState(() => _copied = true);
                },
          icon: const Icon(Icons.copy_outlined),
          label: Text(_copied ? 'Timestamp copied' : 'Copy timestamp'),
        ),
        TextButton(
          style: TextButton.styleFrom(
            foregroundColor: Theme.of(context).colorScheme.onSurface,
          ),
          onPressed: widget.onClose ?? () => Navigator.pop(context),
          child: const Text('Close'),
        ),
      ],
    );
  }

  Widget _playbackOptions(Player player) {
    final enabled = !_loading && _error == null;
    final colors = Theme.of(context).colorScheme;
    final qualities = [...widget.sources]
      ..sort((a, b) => (b.height ?? 0).compareTo(a.height ?? 0));
    return Wrap(
      alignment: WrapAlignment.center,
      crossAxisAlignment: WrapCrossAlignment.center,
      spacing: 16,
      children: [
        Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            IconButton(
              tooltip: _volume == 0 ? 'Unmute' : 'Mute',
              icon: Icon(_volume == 0 ? Icons.volume_off : Icons.volume_up),
              onPressed: enabled
                  ? () => _setVolume(player, _volume > 0 ? 0 : _audibleVolume)
                  : null,
            ),
            SizedBox(
              width: 110,
              child: Slider(
                value: _volume,
                max: 100,
                activeColor: colors.onSurface,
                inactiveColor: colors.outlineVariant,
                semanticFormatterCallback: (value) =>
                    'Volume ${value.round()}%',
                onChanged: enabled
                    ? (value) => _setVolume(player, value)
                    : null,
              ),
            ),
            SizedBox(width: 38, child: Text('${_volume.round()}%')),
          ],
        ),
        if (qualities.length > 1)
          Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              const Text('Quality'),
              const SizedBox(width: 8),
              DropdownButton<PreviewSource>(
                value: _source,
                dropdownColor: colors.surface,
                items: [
                  for (final source in qualities)
                    DropdownMenuItem(value: source, child: Text(source.label)),
                ],
                onChanged: enabled
                    ? (source) => _changeQuality(player, source)
                    : null,
              ),
            ],
          ),
        Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Text('Speed'),
            const SizedBox(width: 8),
            DropdownButton<double>(
              value: _rate,
              dropdownColor: colors.surface,
              items: [
                for (final rate in _rates)
                  DropdownMenuItem(
                    value: rate,
                    child: Text(
                      '${rate == rate.round() ? rate.round() : rate}×',
                    ),
                  ),
              ],
              onChanged: enabled
                  ? (rate) {
                      if (rate == null) return;
                      setState(() => _rate = rate);
                      unawaited(player.setRate(rate));
                    }
                  : null,
            ),
          ],
        ),
      ],
    );
  }

  Future<void> _togglePlayback(Player player) async {
    final state = player.state;
    if (!state.playing &&
        (state.completed ||
            (state.duration > Duration.zero &&
                state.position >= state.duration))) {
      await player.seek(Duration.zero);
      await player.play();
      return;
    }
    await player.playOrPause();
  }

  Widget _controls(Player player) => StreamBuilder<Duration>(
    stream: player.stream.duration,
    initialData: player.state.duration,
    builder: (context, durationSnapshot) => StreamBuilder<Duration>(
      stream: player.stream.position,
      initialData: player.state.position,
      builder: (context, positionSnapshot) {
        final duration = durationSnapshot.data ?? Duration.zero;
        final position =
            _scrubPosition ?? positionSnapshot.data ?? Duration.zero;
        final seekable =
            !_loading && _error == null && duration > Duration.zero;
        return Row(
          children: [
            StreamBuilder<bool>(
              stream: player.stream.playing,
              initialData: player.state.playing,
              builder: (context, playing) => IconButton(
                tooltip: playing.data == true ? 'Pause' : 'Play',
                onPressed: !_loading && _error == null
                    ? () => _togglePlayback(player)
                    : null,
                icon: Icon(
                  playing.data == true ? Icons.pause : Icons.play_arrow,
                ),
              ),
            ),
            Expanded(
              child: Slider(
                activeColor: Theme.of(context).colorScheme.onSurface,
                inactiveColor: Theme.of(context).colorScheme.outlineVariant,
                max: seekable ? duration.inMilliseconds.toDouble() : 1,
                value: seekable
                    ? position.inMilliseconds
                          .clamp(0, duration.inMilliseconds)
                          .toDouble()
                    : 0,
                onChanged: seekable
                    ? (value) {
                        setState(
                          () => _scrubPosition = Duration(
                            milliseconds: value.round(),
                          ),
                        );
                      }
                    : null,
                onChangeEnd: seekable
                    ? (value) async {
                        await player.seek(
                          Duration(milliseconds: value.round()),
                        );
                        if (mounted) setState(() => _scrubPosition = null);
                      }
                    : null,
              ),
            ),
            Text(timestamp(position.inSeconds)),
          ],
        );
      },
    ),
  );
}
