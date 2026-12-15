import 'dart:async';

// The desktop app uses the Flutter SDK's Material widgets.
// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:media_kit/media_kit.dart';
import 'package:media_kit_video/media_kit_video.dart';

import 'queue.dart' show timestamp;

class PreviewDialog extends StatefulWidget {
  const PreviewDialog({
    required this.title,
    required this.uri,
    required this.headers,
    this.audioUrl,
    super.key,
  });

  final String title;
  final Uri uri;
  final Map<String, String> headers;
  final String? audioUrl;

  @override
  State<PreviewDialog> createState() => _PreviewDialogState();
}

class _PreviewDialogState extends State<PreviewDialog> {
  Player? _player;
  VideoController? _video;
  StreamSubscription<String>? _errors;
  StreamSubscription<Duration>? _start;
  Duration? _scrubPosition;
  String? _error;
  bool _copied = false;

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
      _errors = player.stream.error.listen((_) {
        if (mounted && player.state.position == Duration.zero) {
          setState(() => _error = 'Could not play this preview.');
        }
      });
      _start = player.stream.position
          .where((position) => position > Duration.zero)
          .take(1)
          .listen((_) {
            if (mounted && _error != null) setState(() => _error = null);
          });
      setState(() => _video = VideoController(player));
      await player.open(
        Media(widget.uri.toString(), httpHeaders: widget.headers),
      );
      final audioUrl = widget.audioUrl;
      if (mounted && audioUrl != null) {
        await player.setAudioTrack(AudioTrack.uri(audioUrl));
      }
    } catch (_) {
      if (mounted) setState(() => _error = 'Could not open the in-app player.');
    }
  }

  @override
  void dispose() {
    unawaited(_errors?.cancel());
    unawaited(_start?.cancel());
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
                  child: _video != null
                      ? Video(controller: _video!, controls: NoVideoControls)
                      : _error == null
                      ? const Center(
                          child: CircularProgressIndicator(color: Colors.white),
                        )
                      : null,
                ),
              ),
            ),
            if (_error != null)
              Padding(
                padding: const EdgeInsets.only(top: 12),
                child: Text(_error!),
              ),
            if (player != null) _controls(player),
          ],
        ),
      ),
      actions: [
        TextButton.icon(
          onPressed: player == null || _error != null
              ? null
              : () async {
                  await Clipboard.setData(
                    ClipboardData(
                      text: timestamp(player.state.position.inSeconds),
                    ),
                  );
                  if (mounted) setState(() => _copied = true);
                },
          icon: const Icon(Icons.copy_outlined),
          label: Text(_copied ? 'Timestamp copied' : 'Copy timestamp'),
        ),
        TextButton(
          style: TextButton.styleFrom(
            foregroundColor: Theme.of(context).colorScheme.onSurface,
          ),
          onPressed: () => Navigator.pop(context),
          child: const Text('Close'),
        ),
      ],
    );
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
        final seekable = duration > Duration.zero;
        return Row(
          children: [
            StreamBuilder<bool>(
              stream: player.stream.playing,
              initialData: player.state.playing,
              builder: (context, playing) => IconButton(
                tooltip: playing.data == true ? 'Pause' : 'Play',
                onPressed: _error == null ? player.playOrPause : null,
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
