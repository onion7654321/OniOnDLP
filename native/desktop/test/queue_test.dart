import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:oniondlp/queue.dart';

void main() {
  test('format choices follow the selected source and real heights', () {
    final soundcloud = MediaItem({
      'url': 'https://soundcloud.com/a/b',
      'source': 'SoundCloud',
      'mode': 'video',
      'enabled': true,
    }, false);
    expect(soundcloud.availableFormats, isNot(contains('mp4')));
    expect(qualities('mp4', [1080, 720]), [1080, 720]);
    expect(qualities('wav'), [0]);
    expect(qualities('opus'), [256, 192, 128]);
  });

  test('cut timestamps parse seconds and reject broken ranges', () {
    expect(readTime(' 01:04:32 '), 3872);
    expect(readTime(''), isNull);
    expect(readTime('192'), 192);
    expect(() => readTime('1:70'), throwsFormatException);
    expect(() => readTime('-1'), throwsFormatException);
  });

  test('YouTube previews accept normal video URLs and ignore playlist IDs', () {
    String? id(String url) => MediaItem({
      'url': url,
      'source': 'YouTube',
      'mode': 'video',
      'enabled': true,
    }, false).youtubeId;

    expect(id('https://www.youtube.com/watch?v=abcdefghijk'), 'abcdefghijk');
    expect(id('https://youtu.be/abc-def_ijk'), 'abc-def_ijk');
    expect(id('https://www.youtube.com/shorts/abcdefghijk'), 'abcdefghijk');
    expect(id('https://www.youtube.com/playlist?list=abcdefghijk'), isNull);
    expect(id('https://www.youtube.com/watch?v=bad'), isNull);
  });

  test('normalizeFilename aligns duplicate detection with Rust safe_name', () {
    expect(normalizeFilename('clip.mp4', 'mp4'), 'clip');
    expect(normalizeFilename('clip', 'mp4'), 'clip');
    expect(normalizeFilename('a:b?', 'mp4'), 'a_b_');
    expect(normalizeFilename('a_b_', 'mp4'), 'a_b_');
    expect(normalizeFilename('CON.mp4', 'mp4'), '_con');
    expect(normalizeFilename('  ...  ', 'mp4'), '');
    expect(normalizeFilename('a\u0085b', 'mp4'), 'a_b');
    expect(normalizeFilename('あ' * 120, 'mp4'), 'あ' * 50);
    expect(normalizeFilename('🎵' * 80, 'mp4'), '🎵' * 37);
    expect(utf8.encode(normalizeFilename('CON.${'あ' * 80}', 'mp4')).length,
        lessThanOrEqualTo(150));
  });
}
