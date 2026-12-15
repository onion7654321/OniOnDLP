import 'dart:convert';
import 'dart:ffi';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:oniondlp/updates.dart';
import 'package:pub_semver/pub_semver.dart';

void main() {
  test('uses the saved HTTPS app update feed', () async {
    final client = MockClient((request) async {
      expect(request.url.toString(), 'https://example.org/app.json');
      return http.Response(
        jsonEncode({
          'version': '0.3.0',
          'url': 'https://example.org/app.zip',
          'sha256': List.filled(64, 'a').join(),
        }),
        200,
      );
    });
    final update = await checkAppUpdate(
      Version.parse('0.2.0-dev.8'),
      manifestUrl: 'https://example.org/app.json',
      client: client,
    );
    expect(update?.version, Version.parse('0.3.0'));
    expect(update?.url.toString(), 'https://example.org/app.zip');
    await expectLater(
      checkAppUpdate(
        Version.parse('0.2.0'),
        manifestUrl: 'http://example.org/app.json',
        client: client,
      ),
      throwsFormatException,
    );
  });

  test('the Flutter preview does not offer the older Flet release', () async {
    final client = MockClient(
      (_) async => http.Response(
        jsonEncode([
          {'tag_name': 'v0.1.1', 'prerelease': false},
        ]),
        200,
      ),
    );
    expect(
      await checkAppUpdate(Version.parse('0.2.0-dev.2'), client: client),
      isNull,
    );
  });

  test('checks newer published releases for the current channel', () async {
    final client = MockClient((request) async {
      expect(request.url.host, 'api.github.com');
      return http.Response(
        jsonEncode([
          {'tag_name': 'v0.2.0-dev.10', 'prerelease': true},
          {'tag_name': 'v0.2.0-dev.3', 'prerelease': true},
          {'tag_name': 'v0.9.0', 'draft': true},
          {'tag_name': 'v0.1.1'},
          {'tag_name': 'v0.2.0'},
        ]),
        200,
      );
    });

    final preview = await checkAppUpdate(
      Version.parse('0.2.0-dev.2'),
      client: client,
    );
    expect(preview?.version, Version.parse('0.2.0'));
    expect(
      preview?.url.toString(),
      'https://github.com/onion7654321/OniOnDLP/releases/tag/v0.2.0',
    );
    expect(
      await checkAppUpdate(Version.parse('0.2.0'), client: client),
      isNull,
    );
  });

  test('shows a request failure separately from having no updates', () async {
    final client = MockClient((_) async => http.Response('', 429));
    await expectLater(
      checkAppUpdate(Version.parse('0.2.0'), client: client),
      throwsException,
    );
  });
  test(
    'normalizes installed versions without treating FFmpeg nightly builds as stable',
    () {
      expect(parseToolVersion('yt-dlp', '2026.09.01'), Version(2026, 9, 1));
      expect(
        parseToolVersion('ffmpeg', 'ffmpeg version n7.1.2-0+deb'),
        Version(7, 1, 2),
      );
      expect(parseToolVersion('ffmpeg', 'ffmpeg version N-1234-g1234'), isNull);
      expect(
        parseToolVersion('ffprobe', 'ffprobe version 7.1-0'),
        Version(7, 1, 0),
      );
      expect(
        parseToolVersion('deno', 'deno 2.4.12 (stable, release)'),
        Version(2, 4, 12),
      );
    },
  );

  test('selects stable, verified packages for the active platform', () async {
    final digest = List.filled(64, 'a').join();
    Map<String, Object> asset(String name, {bool verified = true}) => {
      'name': name,
      'size': 32,
      if (verified) 'digest': 'sha256:$digest',
    };
    final client = MockClient((request) async {
      return switch (request.url.path) {
        '/repos/FFmpeg-Builds/FFmpeg-Builds/releases/latest' => http.Response(
          jsonEncode({
            'tag_name': 'latest',
            'assets': [
              asset('ffmpeg-n8.1-latest-win64-gpl-8.1.zip'),
              asset('ffmpeg-n9.1-latest-win64-gpl-9.1.zip'),
              asset('ffmpeg-n9.2-latest-win64-gpl-9.2.zip', verified: false),
              asset('ffmpeg-n10.0-latest-linux64-gpl-10.0.tar.xz'),
            ],
          }),
          200,
        ),
        '/repos/binmgr/ffmpeg/releases/latest' => http.Response(
          jsonEncode({
            'tag_name': 'v9.1',
            'assets': [
              asset('ffmpeg-darwin-amd64.tar.gz'),
              asset('ffmpeg-darwin-arm64.tar.gz'),
            ],
          }),
          200,
        ),
        '/repos/yt-dlp/yt-dlp/releases/latest' => http.Response(
          jsonEncode({
            'tag_name': '2026.09.01',
            'assets': [asset('yt-dlp.exe'), asset('yt-dlp_macos')],
          }),
          200,
        ),
        _ => http.Response('', 429),
      };
    });

    final updates = await checkToolUpdates(
      client: client,
      platform: Abi.windowsX64,
    );
    expect(updates['ffmpeg']?.version, Version(9, 1, 0));
    expect(
      updates['ffmpeg']?.asset?.filename,
      'ffmpeg-n9.1-latest-win64-gpl-9.1.zip',
    );
    expect(updates['yt-dlp']?.asset?.filename, 'yt-dlp.exe');
    expect(updates['deno'], isNull);
    final macUpdates = await checkToolUpdates(
      client: client,
      platform: Abi.macosArm64,
    );
    expect(macUpdates['ffmpeg']?.asset?.filename, 'ffmpeg-darwin-arm64.tar.gz');
    expect(macUpdates['yt-dlp']?.asset?.filename, 'yt-dlp_macos');
  });
}
