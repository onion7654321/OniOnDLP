import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:isolate';

import 'package:archive/archive_io.dart';
import 'package:crypto/crypto.dart';
import 'package:http/http.dart' as http;
import 'package:path/path.dart' as p;
import 'package:pub_semver/pub_semver.dart';

import 'updates.dart';

typedef PreparedTool = ({String id, String tool, Version version});

const _githubDownloadHosts = {
  'github.com',
  'release-assets.githubusercontent.com',
  'objects.githubusercontent.com',
};
const _maxBinaryBytes = 250 * 1024 * 1024;

List<String> _filenames(String tool, bool windows) {
  final suffix = windows ? '.exe' : '';
  return switch (tool) {
    'yt-dlp' => ['yt-dlp$suffix'],
    'ffmpeg' => ['ffmpeg$suffix', 'ffprobe$suffix'],
    'deno' => ['deno$suffix'],
    _ => throw const FormatException('Unknown update tool.'),
  };
}

PreparedTool? _readPrepared(Directory directory) {
  final id = p.basename(directory.path);
  final match = RegExp(r'^(yt-dlp|ffmpeg|deno)-[a-f0-9]{64}$').firstMatch(id);
  if (match == null) return null;
  final tool = match.group(1)!;
  try {
    final metadata =
        jsonDecode(
              File(p.join(directory.path, 'verified.json')).readAsStringSync(),
            )
            as Map;
    if (metadata['tool'] != tool) return null;
    final numbers = (metadata['version'] as List).cast<int>();
    final files = metadata['files'] as Map;
    if (numbers.length != 3 || numbers.any((value) => value < 0)) return null;
    for (final name in _filenames(tool, Platform.isWindows)) {
      if (files[name] is! String ||
          !File(p.join(directory.path, name)).existsSync()) {
        return null;
      }
    }
    return (
      id: id,
      tool: tool,
      version: Version(numbers[0], numbers[1], numbers[2]),
    );
  } on FormatException {
    return null;
  } on FileSystemException {
    return null;
  } on TypeError {
    return null;
  }
}

List<PreparedTool> readyToolDownloads(String root) {
  final directory = Directory(p.join(root, 'packages'));
  if (!directory.existsSync()) return [];
  return directory
      .listSync(followLinks: false)
      .whereType<Directory>()
      .map(_readPrepared)
      .whereType<PreparedTool>()
      .toList();
}

Future<List<PreparedTool>> findReadyToolDownloads(String root) =>
    Isolate.run(() => readyToolDownloads(root));

Future<PreparedTool> downloadTool(
  String root,
  String tool,
  ToolRelease release, {
  required void Function(double progress) onProgress,
  http.Client? client,
}) async {
  final asset = release.asset;
  if (asset == null) throw StateError('No verified package for this platform.');
  if (!RegExp(r'^[a-f0-9]{64}$').hasMatch(asset.digest) ||
      !RegExp(r'^[a-zA-Z0-9][\w.+-]*$').hasMatch(asset.filename) ||
      asset.size <= 0 ||
      asset.size > 320 * 1024 * 1024) {
    throw const FormatException('Invalid tool package metadata.');
  }
  final files = _filenames(tool, Platform.isWindows);
  final id = '$tool-${asset.digest}';
  final packages = Directory(p.join(root, 'packages'));
  await packages.create(recursive: true);
  final destination = Directory(p.join(packages.path, id));
  final cached = _readPrepared(destination);
  if (cached != null) return cached;

  final staging = await Directory(root).createTemp('.incoming-');
  http.Client? connection;
  try {
    connection = client ?? createUpdateClient();
    final package = File(p.join(staging.path, asset.filename));
    await _downloadVerified(connection, asset, package, onProgress);
    final verified = await _unpackInBackground(
      package.path,
      staging.path,
      files,
    );
    await File(p.join(staging.path, 'verified.json')).writeAsString(
      jsonEncode({
        'tool': tool,
        'version': [
          release.version.major,
          release.version.minor,
          release.version.patch,
        ],
        'files': verified,
      }),
      flush: true,
    );
    try {
      await staging.rename(destination.path);
    } on FileSystemException {
      // Another instance may have placed an identical verified package first.
      if (_readPrepared(destination) == null) rethrow;
    }
    return (id: id, tool: tool, version: release.version);
  } finally {
    if (client == null) connection?.close();
    if (await staging.exists()) await staging.delete(recursive: true);
  }
}

Future<void> _downloadVerified(
  http.Client client,
  ToolAsset asset,
  File target,
  void Function(double) report,
) async {
  var url = asset.url;
  http.StreamedResponse? response;
  for (var redirects = 0; redirects <= 5; redirects++) {
    if (url.scheme != 'https' ||
        url.port != 443 ||
        url.userInfo.isNotEmpty ||
        !_githubDownloadHosts.contains(url.host)) {
      throw const FormatException('Untrusted tool download address.');
    }
    final request = http.Request('GET', url)..followRedirects = false;
    final reply = await client
        .send(request)
        .timeout(const Duration(seconds: 25));
    if (reply.statusCode == 200) {
      response = reply;
      break;
    }
    final location = reply.headers['location'];
    if (!const [301, 302, 303, 307, 308].contains(reply.statusCode) ||
        location == null) {
      throw HttpException(
        'Tool download returned HTTP ${reply.statusCode}.',
        uri: url,
      );
    }
    await reply.stream.drain<void>().timeout(const Duration(seconds: 10));
    url = url.resolve(location);
  }
  if (response == null) {
    throw const FormatException('Too many download redirects.');
  }
  if (response.contentLength != null && response.contentLength != asset.size) {
    throw const FormatException('Tool package size differs from its release.');
  }

  final writer = target.openWrite();
  var total = 0;
  var lastProgress = 0;
  final clock = Stopwatch()..start();
  try {
    await writer.addStream(
      response.stream.timeout(const Duration(seconds: 30)).map((bytes) {
        total += bytes.length;
        if (total > asset.size || clock.elapsed > const Duration(minutes: 12)) {
          throw const FormatException(
            'Tool download exceeded its package limits.',
          );
        }
        if (clock.elapsedMilliseconds - lastProgress >= 250) {
          lastProgress = clock.elapsedMilliseconds;
          report(total / asset.size);
        }
        return bytes;
      }),
    );
    await writer.flush();
  } finally {
    await writer.close();
  }

  if (total != asset.size ||
      (await sha256.bind(target.openRead()).first).toString() != asset.digest) {
    throw const FormatException('Tool package failed SHA-256 verification.');
  }
  report(1);
}

Future<Map<String, String>> _unpackInBackground(
  String package,
  String directory,
  List<String> names,
) => Isolate.run(() => _unpack(package, directory, names));

Future<Map<String, String>> _unpack(
  String package,
  String directory,
  List<String> names,
) async {
  final archived =
      package.endsWith('.zip') ||
      package.endsWith('.tar.xz') ||
      package.endsWith('.tar.gz');
  if (archived) {
    final zip = package.endsWith('.zip');
    final archivePath = zip ? package : '$package.tar';
    if (!zip) {
      final input = InputFileStream(package);
      final output = OutputFileStream(archivePath);
      try {
        const maxOutput = 800 * 1024 * 1024;
        if (package.endsWith('.tar.gz')) {
          GZipDecoder().decodeStream(
            input,
            output,
            throwOnError: true,
            maxOutputSize: maxOutput,
          );
        } else {
          XZDecoder().decodeStream(
            input,
            output,
            throwOnError: true,
            maxOutputSize: maxOutput,
          );
        }
      } finally {
        input.closeSync();
        output.closeSync();
      }
      File(package).deleteSync();
    }

    final input = InputFileStream(archivePath);
    try {
      final seen = <String>{};
      void write(ArchiveFile member) {
        // Archive paths never determine the destination on disk.
        final name = member.name.replaceAll('\\', '/').split('/').last;
        if (!names.contains(name)) return;
        if (!member.isFile ||
            member.isSymbolicLink ||
            member.size <= 0 ||
            member.size > _maxBinaryBytes ||
            !seen.add(name)) {
          throw FormatException(
            'Invalid executable $name in the tool archive.',
          );
        }
        final output = OutputFileStream(p.join(directory, name));
        try {
          member.writeContent(output);
        } finally {
          output.closeSync();
        }
      }

      if (zip) {
        final archive = ZipDecoder().decodeStream(input, throwOnError: true);
        for (final member in archive) {
          write(member);
        }
      } else {
        TarDecoder().decodeStream(
          input,
          throwOnError: true,
          keepEntries: false,
          callback: write,
        );
      }
      if (seen.length != names.length) {
        throw const FormatException(
          'Required executables are missing from the tool archive.',
        );
      }
    } finally {
      input.closeSync();
    }
    File(archivePath).deleteSync();
  } else {
    final target = p.join(directory, names.single);
    if (target != package) File(package).renameSync(target);
  }

  final digests = <String, String>{};
  for (final name in names) {
    final file = File(p.join(directory, name));
    final size = file.lengthSync();
    if (size <= 0 || size > _maxBinaryBytes) {
      throw FormatException('Invalid size for $name.');
    }
    digests[name] = (await sha256.bind(file.openRead()).first).toString();
  }
  return digests;
}
