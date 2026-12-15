import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:oniondlp/updates.dart';
import 'package:pub_semver/pub_semver.dart';

void main() {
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

  test(
    'checks tool sources independently and selects the latest stable FFmpeg tag',
    () async {
      final client = MockClient((request) async {
        return switch (request.url.path) {
          '/repos/FFmpeg/FFmpeg/tags' => http.Response(
            jsonEncode([
              {'name': 'n8.1-dev'},
              {'name': 'n7.1.4'},
              {'name': 'n8.0.1'},
              {'name': 'n8.0'},
            ]),
            200,
          ),
          '/repos/yt-dlp/yt-dlp/releases/latest' => http.Response(
            jsonEncode({'tag_name': '2026.09.01'}),
            200,
          ),
          _ => http.Response('', 429),
        };
      });
      final updates = await checkToolUpdates(client: client);
      expect(updates['ffmpeg']?.version, Version(8, 0, 1));
      expect(updates['yt-dlp']?.version, Version(2026, 9, 1));
      expect(updates['deno'], isNull);
    },
  );
}
