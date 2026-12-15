import 'dart:convert';

import 'package:http/http.dart' as http;
import 'package:pub_semver/pub_semver.dart';

const _repository = 'onion7654321/OniOnDLP';

Future<({Version version, Uri url})?> checkAppUpdate(
  Version current, {
  http.Client? client,
}) async {
  final connection = client ?? http.Client();
  try {
    final response = await connection
        .get(
          Uri.https('api.github.com', '/repos/$_repository/releases', {
            'per_page': '30',
          }),
          headers: {
            'Accept': 'application/vnd.github+json',
            'User-Agent': 'OniOnDLP',
          },
        )
        .timeout(const Duration(seconds: 12));
    if (response.statusCode != 200) {
      throw Exception('GitHub returned HTTP ${response.statusCode}.');
    }
    final releases = jsonDecode(utf8.decode(response.bodyBytes)) as List;
    ({Version version, Uri url})? update;
    for (final release in releases.whereType<Map<String, dynamic>>()) {
      final tag = release['tag_name'];
      if (tag is! String || release['draft'] == true) continue;
      final Version version;
      try {
        version = Version.parse(tag.startsWith('v') ? tag.substring(1) : tag);
      } on FormatException {
        continue;
      }
      if (!current.isPreRelease &&
          (release['prerelease'] == true || version.isPreRelease)) {
        continue;
      }
      if (version <= (update?.version ?? current)) continue;
      final url = Uri(
        scheme: 'https',
        host: 'github.com',
        pathSegments: [..._repository.split('/'), 'releases', 'tag', tag],
      );
      update = (version: version, url: url);
    }
    return update;
  } finally {
    if (client == null) connection.close();
  }
}
