import 'package:flutter_test/flutter_test.dart';
import 'package:oniondlp/preview.dart';

void main() {
  test('separate audio receives only permitted HTTP headers', () {
    final source = PreviewSource.fromMetadata({
      'url': 'https://example.org/video',
      'audio_url': 'https://example.org/audio',
      'headers': {'User-Agent': 'player', 'Cookie': 'secret'},
      'audio_headers': {
        'Referer': 'https://example.org/watch',
        'Origin': 'https://example.org',
        'Accept': 'audio/*, */*',
        'Authorization': 'secret',
        'Accept-Language': 'bad\r\nInjected: header',
      },
    })!;
    expect(source.headers, {'user-agent': 'player'});
    expect(source.audioHeaders, {
      'referer': 'https://example.org/watch',
      'origin': 'https://example.org',
      'accept': 'audio/*, */*',
    });
    expect(
      mpvHeaderFields(source.audioHeaders!),
      r'referer: https://example.org/watch,origin: https://example.org,accept: audio/*\, */*',
    );
  });

  test('URLs with credentials are rejected and legacy headers fall back', () {
    expect(
      PreviewSource.fromMetadata({'url': 'https://user:pass@example.org/a'}),
      isNull,
    );
    final source = PreviewSource.fromMetadata({
      'url': 'https://example.org/video',
      'audio_url': 'https://example.org/audio',
      'headers': {'Origin': 'https://example.org'},
    })!;
    expect(source.audioHeaders ?? source.headers, {'origin': 'https://example.org'});
  });
}
