import 'dart:async';

// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:webview_core/webview_core.dart';

import 'preview.dart' show PreviewVisibility;
import 'queue.dart' show timestamp;

const _origin = 'https://io.github.onion7654321.oniondlp';
const _page = '$_origin/youtube-preview';

class YouTubePreviewDialog extends StatefulWidget {
  const YouTubePreviewDialog({
    required this.title,
    required this.videoId,
    required this.canUseDirectPreview,
    this.onClose,
    this.onDirectPreview,
    this.position,
    this.onPosition,
    super.key,
  });

  final String title;
  final String videoId;
  final bool canUseDirectPreview;
  final VoidCallback? onClose;
  final VoidCallback? onDirectPreview;
  final Duration? position;
  final ValueChanged<Duration>? onPosition;

  @override
  State<YouTubePreviewDialog> createState() => _YouTubePreviewDialogState();
}

class _YouTubePreviewDialogState extends State<YouTubePreviewDialog> {
  final _controller = WebViewController();
  bool _configured = false;
  bool _ready = false;
  bool _copied = false;
  String? _error;
  bool _visible = true;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final visible = PreviewVisibility.of(context);
    if (_visible && !visible) {
      _copied = false;
      if (_ready) unawaited(_pause());
    }
    _visible = visible;
  }

  Future<void> _pause() async {
    try {
      final value = await _controller.evaluateJavaScript('pausePreview()');
      final seconds = double.tryParse(value ?? '');
      if (seconds != null && seconds.isFinite && seconds >= 0) {
        widget.onPosition?.call(
          Duration(milliseconds: (seconds * 1000).round()),
        );
      }
    } on PlatformException {
      // The native view may have closed while the request was pending.
    }
  }

  @override
  void initState() {
    super.initState();
    unawaited(_load());
  }

  Future<void> _load() async {
    try {
      final embed = Uri.https('www.youtube.com', '/embed/${widget.videoId}', {
        'enablejsapi': '1',
        'origin': _origin,
        'playsinline': '1',
        if ((widget.position?.inSeconds ?? 0) > 0)
          'start': '${widget.position!.inSeconds}',
      });
      await _controller.setBackgroundColor(Colors.black);
      await _controller.setJavaScriptMode(JavaScriptMode.unrestricted);
      if (!mounted) return;
      await _controller.loadHtmlString('''
<!doctype html>
<meta charset="utf-8">
<meta name="referrer" content="strict-origin-when-cross-origin">
<meta http-equiv="Content-Security-Policy"
      content="default-src 'none'; script-src 'unsafe-inline' https://www.youtube.com;
               style-src 'unsafe-inline'; frame-src https://www.youtube.com">
<style>html,body,iframe{width:100%;height:100%;margin:0;border:0;background:#000}</style>
<iframe id="youtube" title="YouTube video" src="${embed.toString().replaceAll('&', '&amp;')}"
        sandbox="allow-scripts allow-same-origin allow-presentation"
        allow="encrypted-media; picture-in-picture; fullscreen" allowfullscreen></iframe>
<script>
let player;
let previewStatus = 'loading';
function onYouTubeIframeAPIReady() {
  player = new YT.Player('youtube', {
    events: {
      onReady: () => { previewStatus = 'ready'; },
      onError: (event) => { previewStatus = String(event.data); }
    }
  });
}
function pausePreview() {
  const time = previewTime();
  if (player && typeof player.pauseVideo === 'function') player.pauseVideo();
  return time;
}
function previewTime() {
  return player && typeof player.getCurrentTime === 'function'
    ? player.getCurrentTime() : null;
}
</script>
<script src="https://www.youtube.com/iframe_api" onerror="previewStatus = 'unavailable'"></script>
''', baseUrl: _page);
      if (!mounted) return;
      // Configure the initial document before the native view snapshots it.
      setState(() => _configured = true);
      await _watchPlayer();
    } catch (_) {
      _fail('Could not open the embedded YouTube player.');
    }
  }

  Future<void> _watchPlayer() async {
    final loading = Stopwatch()..start();
    while (mounted && _error == null) {
      await Future<void>.delayed(const Duration(seconds: 1));
      if (!mounted) return;
      if (!_visible) continue;
      String? status;
      try {
        status = await _controller
            .evaluateJavaScript(
              "typeof previewStatus === 'string' ? previewStatus : ''",
            )
            .timeout(const Duration(seconds: 2));
      } on PlatformException {
        // JavaScript may be unavailable while the document is loading.
      } on TimeoutException {
        // Retry when the web process is ready.
      }
      if (!mounted) return;
      switch (status) {
        case 'ready':
          if (!_ready) setState(() => _ready = true);
        case '101' || '150':
          _fail('This video does not allow embedded playback.');
        case 'unavailable':
          _fail('Could not connect to the YouTube player.');
        case '153':
          _fail('YouTube rejected this embedded player (153).');
        case null || '' || 'loading':
          if (!_ready && loading.elapsed >= const Duration(seconds: 30)) {
            _fail('The YouTube player took too long to load.');
          }
        default:
          _fail('YouTube could not play this video in the embedded player.');
      }
    }
  }

  void _fail(String message) {
    if (mounted) setState(() => _error = message);
  }

  Future<void> _copyTimestamp() async {
    try {
      final time = await _controller.evaluateJavaScript('previewTime()');
      final seconds = double.tryParse(time ?? '');
      if (seconds == null || !seconds.isFinite || seconds < 0) return;
      await Clipboard.setData(ClipboardData(text: timestamp(seconds.floor())));
      if (mounted && _visible) setState(() => _copied = true);
    } on PlatformException {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Could not copy the timestamp.')),
        );
      }
    }
  }

  @override
  void dispose() {
    unawaited(_controller.dispose());
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final error = _error;
    return AlertDialog(
      title: Text(widget.title, maxLines: 1, overflow: TextOverflow.ellipsis),
      content: SizedBox(
        width: 740,
        child: AspectRatio(
          aspectRatio: 16 / 9,
          child: error == null
              ? _configured
                    ? WebViewWidget(controller: _controller)
                    : const ColoredBox(color: Colors.black)
              : Center(child: Text(error, textAlign: TextAlign.center)),
        ),
      ),
      actions: [
        if (error != null && widget.canUseDirectPreview)
          TextButton(
            onPressed:
                widget.onDirectPreview ?? () => Navigator.pop(context, true),
            child: const Text('Use local player'),
          ),
        if (error == null)
          TextButton.icon(
            onPressed: _ready ? _copyTimestamp : null,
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
}
