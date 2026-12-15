import 'dart:convert';
import 'dart:ffi';
import 'dart:io';

import 'package:http/http.dart' as http;
import 'package:http/io_client.dart';
import 'package:pub_semver/pub_semver.dart';

const _repository = 'onion7654321/OniOnDLP';
const buildVersion = String.fromEnvironment('ONIONDLP_VERSION');
const toolNames = ['yt-dlp', 'ffmpeg', 'ffprobe', 'deno'];

typedef Release = ({Version version, Uri url});

class ToolAsset {
  const ToolAsset(this.url, this.filename, this.size, this.digest);
  final Uri url;
  final String filename;
  final int size;
  final String digest;
}

typedef ToolRelease = ({Version version, Uri url, ToolAsset? asset});

http.Client createUpdateClient() {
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
      .timeout(const Duration(seconds: 30));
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

Future<Release?> checkAppUpdate(
  Version current, {
  http.Client? client,
  String manifestUrl = '',
}) async {
  final connection = client ?? createUpdateClient();
  try {
    if (manifestUrl.isNotEmpty) {
      final feed = Uri.parse(manifestUrl);
      if (feed.scheme != 'https' ||
          !feed.hasAuthority ||
          feed.userInfo.isNotEmpty) {
        throw const FormatException('App update feed must use HTTPS.');
      }
      final response = await connection
          .get(feed)
          .timeout(const Duration(seconds: 30));
      if (response.statusCode != 200 || response.bodyBytes.length > 100000) {
        throw const FormatException('Could not read the app update feed.');
      }
      final data = jsonDecode(utf8.decode(response.bodyBytes)) as Map;
      final version = Version.parse(data['version'] as String);
      if (version <= current ||
          (!current.isPreRelease && version.isPreRelease)) {
        return null;
      }
      final url = Uri.parse(data['url'] as String);
      if (url.scheme != 'https' ||
          !url.hasAuthority ||
          url.userInfo.isNotEmpty ||
          !RegExp(
            r'^[a-fA-F0-9]{64}$',
          ).hasMatch(data['sha256'] as String? ?? '')) {
        throw const FormatException(
          'App update needs an HTTPS URL and SHA-256 checksum.',
        );
      }
      return (version: version, url: url);
    }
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

const _maxPackageBytes = 320 * 1024 * 1024;

ToolAsset? _asset(String repo, String tag, Map entry) {
  final name = entry['name'];
  final size = entry['size'];
  final digest = entry['digest'];
  if (name is! String ||
      !RegExp(r'^[\w.+-]+$').hasMatch(name) ||
      size is! int ||
      size <= 0 ||
      size > _maxPackageBytes ||
      digest is! String ||
      !RegExp(r'^sha256:[a-fA-F0-9]{64}$').hasMatch(digest)) {
    return null;
  }
  return ToolAsset(
    Uri(
      scheme: 'https',
      host: 'github.com',
      pathSegments: [...repo.split('/'), 'releases', 'download', tag, name],
    ),
    name,
    size,
    digest.substring(7).toLowerCase(),
  );
}

Future<ToolRelease> _ffmpegRelease(http.Client client, Abi abi) async {
  final platform = switch (abi) {
    Abi.windowsX64 => ('win64', 'zip'),
    Abi.windowsArm64 => ('winarm64', 'zip'),
    Abi.linuxX64 => ('linux64', 'tar.xz'),
    Abi.linuxArm64 => ('linuxarm64', 'tar.xz'),
    _ => null,
  };
  if (platform != null) {
    const repo = 'FFmpeg-Builds/FFmpeg-Builds';
    final response =
        await _github(client, '/repos/$repo/releases/latest') as Map;
    final tag = response['tag_name'] as String;
    final (target, extension) = platform;
    final pattern = RegExp(
      '^ffmpeg-n([0-9.]+)-latest-$target-gpl-([0-9.]+)'
      r'\.'
      '${RegExp.escape(extension)}'
      r'$',
    );
    ToolRelease? newest;
    for (final entry in (response['assets'] as List).whereType<Map>()) {
      final name = entry['name'];
      final match = name is String ? pattern.firstMatch(name) : null;
      if (match == null) continue;
      final version = parseToolVersion('ffmpeg', 'ffmpeg version ${match[2]}');
      final asset = _asset(repo, tag, entry);
      if (version != null &&
          asset != null &&
          (newest == null || version > newest.version)) {
        newest = (version: version, url: _releasePage(repo, tag), asset: asset);
      }
    }
    if (newest != null) return newest;
  }

  final macArch = switch (abi) {
    Abi.macosX64 => 'amd64',
    Abi.macosArm64 => 'arm64',
    _ => null,
  };
  if (macArch != null) {
    const repo = 'binmgr/ffmpeg';
    final response =
        await _github(client, '/repos/$repo/releases/latest') as Map;
    final tag = response['tag_name'] as String;
    final version = parseToolVersion(
      'ffmpeg',
      'ffmpeg version ${tag.replaceFirst(RegExp(r'^v'), '')}',
    );
    final filename = 'ffmpeg-darwin-$macArch.tar.gz';
    for (final entry
        in (response['assets'] as List? ?? const []).whereType<Map>()) {
      if (version != null && entry['name'] == filename) {
        final asset = _asset(repo, tag, entry);
        if (asset != null) {
          return (version: version, url: _releasePage(repo, tag), asset: asset);
        }
      }
    }
  }

  final response =
      await _github(client, '/repos/FFmpeg/FFmpeg/tags', pageSize: 50) as List;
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
    asset: null,
  );
}

Future<ToolRelease> _toolRelease(
  http.Client client,
  String tool,
  Abi abi,
) async {
  if (tool == 'ffmpeg') return _ffmpegRelease(client, abi);
  final repo = tool == 'deno' ? 'denoland/deno' : 'yt-dlp/yt-dlp';
  final response = await _github(client, '/repos/$repo/releases/latest') as Map;
  final tag = response['tag_name'] as String;
  final version = parseToolVersion(
    tool,
    tool == 'deno' ? 'deno ${tag.replaceFirst(RegExp(r'^v'), '')}' : tag,
  );
  if (version == null) throw FormatException('Unknown $tool release version.');
  final String? filename;
  if (tool == 'deno') {
    filename = switch (abi) {
      Abi.windowsX64 => 'deno-x86_64-pc-windows-msvc.zip',
      Abi.windowsArm64 => 'deno-aarch64-pc-windows-msvc.zip',
      Abi.linuxX64 => 'deno-x86_64-unknown-linux-gnu.zip',
      Abi.linuxArm64 => 'deno-aarch64-unknown-linux-gnu.zip',
      Abi.macosX64 => 'deno-x86_64-apple-darwin.zip',
      Abi.macosArm64 => 'deno-aarch64-apple-darwin.zip',
      _ => null,
    };
  } else {
    filename = switch (abi) {
      Abi.windowsX64 => 'yt-dlp.exe',
      Abi.windowsArm64 => 'yt-dlp_arm64.exe',
      Abi.windowsIA32 => 'yt-dlp_x86.exe',
      Abi.linuxX64 => 'yt-dlp_linux',
      Abi.linuxArm64 => 'yt-dlp_linux_aarch64',
      Abi.macosX64 || Abi.macosArm64 => 'yt-dlp_macos',
      _ => null,
    };
  }
  ToolAsset? asset;
  for (final entry
      in (response['assets'] as List? ?? const []).whereType<Map>()) {
    if (filename != null && entry['name'] == filename) {
      asset = _asset(repo, tag, entry);
      break;
    }
  }
  return (version: version, url: _releasePage(repo, tag), asset: asset);
}

Future<Map<String, ToolRelease?>> checkToolUpdates({
  http.Client? client,
  Abi? platform,
  void Function(String tool, Object error)? onError,
}) async {
  final connection = client ?? createUpdateClient();
  final abi = platform ?? Abi.current();
  try {
    return Map.fromEntries(
      await Future.wait([
        for (final tool in ['yt-dlp', 'ffmpeg', 'deno'])
          _toolRelease(connection, tool, abi).then(
            (latest) => MapEntry<String, ToolRelease?>(tool, latest),
            onError: (Object error) {
              onError?.call(tool, error);
              return MapEntry<String, ToolRelease?>(tool, null);
            },
          ),
      ]),
    );
  } finally {
    if (client == null) connection.close();
  }
}
