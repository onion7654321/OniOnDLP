import 'dart:io';

import 'package:archive/archive.dart';
import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:oniondlp/tool_download.dart';
import 'package:oniondlp/updates.dart';
import 'package:path/path.dart' as p;
import 'package:pub_semver/pub_semver.dart';

void main() {
  late Directory root;
  setUp(
    () async =>
        root = await Directory.systemTemp.createTemp('oniondlp-tools-test'),
  );
  tearDown(() async => root.delete(recursive: true));

  ToolRelease release(String name, List<int> bytes, {String? digest}) => (
    version: Version(9, 1, 0),
    url: Uri.https('github.com', '/BtbN/FFmpeg-Builds/releases/tag/latest'),
    asset: ToolAsset(
      Uri.https(
        'github.com',
        '/BtbN/FFmpeg-Builds/releases/download/latest/$name',
      ),
      name,
      bytes.length,
      digest ?? sha256.convert(bytes).toString(),
    ),
  );

  test(
    'stages a verified FFmpeg pair on disk and reuses it after restart',
    () async {
      final suffix = Platform.isWindows ? '.exe' : '';
      final archive = Archive()
        ..addFile(ArchiveFile.bytes('release/bin/ffmpeg$suffix', [1, 2, 3]))
        ..addFile(ArchiveFile.bytes('release/bin/ffprobe$suffix', [4, 5, 6]))
        ..addFile(ArchiveFile.bytes('../../put-in-wrong-folder', [7]));
      final bytes = ZipEncoder().encode(archive);
      final client = MockClient((_) async => http.Response.bytes(bytes, 200));
      final package = release('ffmpeg.zip', bytes);
      final downloaded = await downloadTool(
        root.path,
        'ffmpeg',
        package,
        client: client,
        onProgress: (_) {},
      );
      final directory = p.join(root.path, 'packages', downloaded.id);
      expect(await File(p.join(directory, 'ffmpeg$suffix')).readAsBytes(), [
        1,
        2,
        3,
      ]);
      expect(await File(p.join(directory, 'ffprobe$suffix')).readAsBytes(), [
        4,
        5,
        6,
      ]);
      expect(
        await File(p.join(root.path, 'put-in-wrong-folder')).exists(),
        isFalse,
      );
      expect(await File(p.join(root.path, 'active.json')).exists(), isFalse);
      expect(readyToolDownloads(root.path).single, downloaded);
      final offline = MockClient(
        (_) async => throw StateError('Unexpected download'),
      );
      expect(
        await downloadTool(
          root.path,
          'ffmpeg',
          package,
          client: offline,
          onProgress: (_) {},
        ),
        downloaded,
      );
    },
  );

  test('refuses corrupt bytes before preparing the tool', () async {
    final bytes = [1, 2, 3];
    final client = MockClient((_) async => http.Response.bytes(bytes, 200));
    final package = release(
      'yt-dlp',
      bytes,
      digest: List.filled(64, '0').join(),
    );
    await expectLater(
      downloadTool(
        root.path,
        'yt-dlp',
        package,
        client: client,
        onProgress: (_) {},
      ),
      throwsFormatException,
    );
    expect(readyToolDownloads(root.path), isEmpty);
  });

  test('refuses an untrusted redirect', () async {
    final package = release('yt-dlp', [1, 2, 3]);
    var requests = 0;
    final client = MockClient((_) async {
      requests++;
      return http.Response(
        '',
        302,
        headers: {'location': 'https://example.org/yt-dlp'},
      );
    });
    await expectLater(
      downloadTool(
        root.path,
        'yt-dlp',
        package,
        client: client,
        onProgress: (_) {},
      ),
      throwsFormatException,
    );
    expect(requests, 1);
  });
}
