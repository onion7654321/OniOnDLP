import 'dart:convert';
import 'dart:io';

import 'package:http/http.dart' as http;
import 'package:http/io_client.dart';
import 'package:pub_semver/pub_semver.dart';

const _repository = 'onion7654321/OniOnDLP';
const buildVersion = String.fromEnvironment('ONIONDLP_VERSION');
const toolNames = ['yt-dlp', 'ffmpeg', 'ffprobe', 'deno'];

typedef Release = ({Version version, Uri url});

http.Client _updateClient() {
  final path = Platform.environment['SSL_CERT_FILE'];
  if (path != null && path.isNotEmpty && File(path).existsSync()) {
    final context = SecurityContext(withTrustedRoots: true);
    context.setTrustedCertificates(path);
    return IOClient(HttpClient(context: context));
  }
  return http.Client();
}

Future<Object?> _github(
  http.Client client,
  String path, {
  int? pageSize,
}) async {
  final response = await client
      .get(
        Uri.https('api.github.com', path, {
          if (pageSize != null) 'per_page': pageSize.toString(),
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
  return jsonDecode(utf8.decode(response.bodyBytes));
}

Uri _releasePage(String repository, String tag) => Uri(
  scheme: 'https',
  host: 'github.com',
  pathSegments: [...repository.split('/'), 'releases', 'tag', tag],
);

Future<Release?> checkAppUpdate(Version current, {http.Client? client}) async {
  final connection = client ?? _updateClient();
  try {
    final releases =
        await _github(connection, '/repos/$_repository/releases', pageSize: 30)
            as List;
    Release? update;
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
      update = (version: version, url: _releasePage(_repository, tag));
    }
    return update;
  } finally {
    if (client == null) connection.close();
  }
}

Version? parseToolVersion(String name, String? text) {
  if (text == null) return null;
  final prefix = switch (name) {
    'ffmpeg' || 'ffprobe' => '^$name version n?',
    'deno' => r'^deno\s+',
    _ => '^',
  };
  final match = RegExp(
    '${prefix}r?(\\d+)\\.(\\d+)(?:\\.(\\d+))?',
  ).firstMatch(text);
  if (match == null) return null;
  if (match.end < text.length && text[match.end] == '.') return null;
  return Version(
    int.parse(match.group(1)!),
    int.parse(match.group(2)!),
    int.parse(match.group(3) ?? '0'),
  );
}

Future<Release> _toolRelease(http.Client client, String tool) async {
  if (tool == 'ffmpeg') {
    final response =
        await _github(client, '/repos/FFmpeg/FFmpeg/tags', pageSize: 50)
            as List;
    final versions = [
      for (final tag in response.whereType<Map<String, dynamic>>())
        if (tag['name'] is String &&
            RegExp(r'^n\d+\.\d+(?:\.\d+)?$').hasMatch(tag['name'] as String))
          parseToolVersion('ffmpeg', 'ffmpeg version ${tag['name']}')!,
    ]..sort();
    if (versions.isEmpty) {
      throw const FormatException('No stable FFmpeg version found.');
    }
    return (
      version: versions.last,
      url: Uri.https('ffmpeg.org', '/download.html'),
    );
  }

  final repo = tool == 'deno' ? 'denoland/deno' : 'yt-dlp/yt-dlp';
  final response = await _github(client, '/repos/$repo/releases/latest') as Map;
  final tag = response['tag_name'] as String;
  final version = parseToolVersion(
    tool,
    tool == 'deno' ? 'deno ${tag.replaceFirst(RegExp(r'^v'), '')}' : tag,
  );
  if (version == null) throw FormatException('Unknown $tool release version.');
  return (version: version, url: _releasePage(repo, tag));
}

Future<Map<String, Release?>> checkToolUpdates({http.Client? client}) async {
  final connection = client ?? _updateClient();
  try {
    return Map.fromEntries(
      await Future.wait([
        for (final tool in ['yt-dlp', 'ffmpeg', 'deno'])
          _toolRelease(connection, tool).then(
            (latest) => MapEntry<String, Release?>(tool, latest),
            onError: (Object _) => MapEntry<String, Release?>(tool, null),
          ),
      ]),
    );
  } finally {
    if (client == null) connection.close();
  }
}
