import 'package:flutter/foundation.dart';
// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:oniondlp/youtube_preview.dart';
import 'package:oniondlp/preview.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const channel = MethodChannel('com.infradise.webview_core');

  testWidgets('loads and copies timestamps without native WebView callbacks', (
    tester,
  ) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.linux;
    Map<Object?, Object?>? creation;
    String? clipboard;
    var mounts = 0;
    var pauses = 0;
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(channel, (
      call,
    ) async {
      if (call.method == 'create') {
        mounts++;
        creation = call.arguments as Map<Object?, Object?>;
        return 0;
      }
      if (call.method == 'runJavaScriptReturningResult') {
        final arguments = call.arguments as Map<Object?, Object?>;
        if (arguments['script'] == 'pausePreview()') pauses++;
        return switch (arguments['script']) {
          'pausePreview()' || 'previewTime()' => '83.75',
          _ => 'ready',
        };
      }
      return null;
    });
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      SystemChannels.platform,
      (call) async {
        if (call.method == 'Clipboard.setData') {
          clipboard = (call.arguments as Map)['text'] as String;
        }
        return null;
      },
    );
    addTearDown(() {
      debugDefaultTargetPlatformOverride = null;
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        channel,
        null,
      );
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        SystemChannels.platform,
        null,
      );
    });

    Widget preview(bool visible) => MaterialApp(
      home: Visibility(
        visible: visible,
        maintainState: true,
        child: PreviewVisibility(
          visible: visible,
          child: const YouTubePreviewDialog(
            title: 'Video preview',
            videoId: 'abcdefghijk',
            canUseDirectPreview: true,
          ),
        ),
      ),
    );
    await tester.pumpWidget(preview(true));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));
    expect(creation?['initialHtml'], contains('/embed/abcdefghijk'));
    expect(
      creation?['initialBaseUrl'],
      'https://io.github.onion7654321.oniondlp/youtube-preview',
    );
    expect(creation?['hasNavigationDecision'], isFalse);

    await tester.pump(const Duration(seconds: 1));
    await tester.pump();
    await tester.tap(find.text('Copy timestamp'));
    await tester.pump();
    expect(clipboard, '00:01:23');
    expect(find.text('Timestamp copied'), findsOneWidget);

    await tester.pumpWidget(preview(false));
    await tester.pumpWidget(preview(true));
    expect(mounts, 1);
    expect(pauses, 1);
    expect(find.text('Copy timestamp'), findsOneWidget);

    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pump(const Duration(seconds: 2));
    expect(tester.takeException(), isNull);
  });
}
