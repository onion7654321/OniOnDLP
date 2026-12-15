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
}
