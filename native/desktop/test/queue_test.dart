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
}
