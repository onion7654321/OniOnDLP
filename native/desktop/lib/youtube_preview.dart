import 'dart:async';

// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:webview_core/webview_core.dart';

import 'queue.dart' show timestamp;

const _origin = 'https://io.github.onion7654321.oniondlp';
const _page = '$_origin/youtube-preview';

class YouTubePreviewDialog extends StatefulWidget {
  const YouTubePreviewDialog({
    required this.title,
    required this.videoId,
    required this.canUseDirectPreview,
    super.key,
  });

  final String title;
  final String videoId;
  final bool canUseDirectPreview;

  @override
  State<YouTubePreviewDialog> createState() => _YouTubePreviewDialogState();
}

class _YouTubePreviewDialogState extends State<YouTubePreviewDialog> {
  final _controller = WebViewController();
  Timer? _timeout;
  bool _ready = false;
  bool _copied = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    _timeout = Timer(const Duration(seconds: 25), () {
      _fail('The YouTube player took too long to load.');
    });
    unawaited(_load());
  }

  Future<void> _load() async {
    try {
      final embed = Uri.https('www.youtube.com', '/embed/${widget.videoId}', {
        'enablejsapi': '1',
        'origin': _origin,
        'playsinline': '1',
      });
      await _controller.setBackgroundColor(Colors.black);
      await _controller.setJavaScriptMode(JavaScriptMode.unrestricted);
      await _controller.setNavigationDelegate(
        NavigationDelegate(
          onNavigationRequest: (request) {
            final uri = Uri.tryParse(request.url);
            // WebKitGTK can report iframe navigations as main-frame requests.
            final isEmbed =
                uri != null &&
                uri.scheme == 'https' &&
                uri.host == embed.host &&
                uri.port == embed.port &&
                uri.userInfo.isEmpty &&
                uri.path == embed.path;
            return !request.isMainFrame ||
                    request.url == _page ||
                    request.url == 'about:blank' ||
                    isEmbed
                ? NavigationDecision.navigate
                : NavigationDecision.prevent;
          },
          onWebResourceError: (error) {
            if (error.isForMainFrame == true) {
              _fail('Could not load the embedded YouTube player.');
            }
          },
        ),
      );
      await _controller.addJavaScriptChannel(
        'PreviewStatus',
        onMessageReceived: (message) {
          if (!mounted || _error != null) return;
          if (message.message == 'ready') {
            _timeout?.cancel();
            setState(() => _ready = true);
          } else if (message.message == '101' || message.message == '150') {
            _fail('This video does not allow embedded playback.');
          } else {
            _fail('YouTube could not play this video in the embedded player.');
          }
        },
      );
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
        allow="encrypted-media; picture-in-picture; fullscreen" allowfullscreen></iframe>
<script>
let player;
function onYouTubeIframeAPIReady() {
  player = new YT.Player('youtube', {
    events: {
      onReady: () => PreviewStatus.postMessage('ready'),
      onError: (event) => PreviewStatus.postMessage(String(event.data))
    }
  });
}
function previewTime() {
  return player && typeof player.getCurrentTime === 'function'
    ? player.getCurrentTime() : null;
}
</script>
<script src="https://www.youtube.com/iframe_api"></script>
''', baseUrl: _page);
    } catch (_) {
      _fail('Could not open the embedded YouTube player.');
    }
  }

  void _fail(String message) {
    _timeout?.cancel();
    if (mounted) setState(() => _error = message);
  }

  Future<void> _copyTimestamp() async {
    try {
      final time = await _controller.evaluateJavaScript('previewTime()');
      final seconds = double.tryParse(time ?? '');
      if (seconds == null || !seconds.isFinite || seconds < 0) return;
      await Clipboard.setData(ClipboardData(text: timestamp(seconds.floor())));
      if (mounted) setState(() => _copied = true);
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
    _timeout?.cancel();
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
              ? WebViewWidget(controller: _controller)
              : Center(child: Text(error, textAlign: TextAlign.center)),
        ),
      ),
      actions: [
        if (error != null && widget.canUseDirectPreview)
          TextButton(
            onPressed: () => Navigator.pop(context, true),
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
          onPressed: () => Navigator.pop(context),
          child: const Text('Close'),
        ),
      ],
    );
  }
}
