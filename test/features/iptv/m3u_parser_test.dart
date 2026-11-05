import 'package:flutter_test/flutter_test.dart';
import 'package:nexo_player/features/iptv/parsers/m3u_parser.dart';

void main() {
  test('M3U parser basic', () {
    const sample = '#EXTM3U\n#EXTINF:-1,Sample Channel\nhttp://example.com/stream.m3u8\n';
    final list = M3uParser.parse(sample);
    expect(list.length, 1);
    expect(list.first.name, contains('Sample Channel'));
  });
}
