import 'package:flutter_test/flutter_test.dart';
import 'package:nexo_player/models/models.dart';
import 'package:nexo_player/services/api_service.dart';
import 'package:nexo_player/features/iptv/models/iptv_models.dart';
import 'package:nexo_player/features/iptv/services/stream_builder.dart';

void main() {
  test('StreamBuilder prepares playback info with credentials and token', () {
    final stream = IptvStream(streamId: '12345', name: 'Test Channel');
    final builder = StreamBuilderService();

    final info = builder.preparePlaybackInfo(
      baseUrl: 'http://example.com',
      stream: stream,
      format: 'm3u8',
      username: 'user1',
      password: 'p@ss',
      authToken: 'tok-abc',
    );

    expect(info['url'], isNotNull);
    expect(info['url'], contains('user1'));
    final url = info['url'] as String;
    expect(url.contains('p%40ss') || url.contains('p@ss'), true);
    final headers = info['headers'] as Map<String, String>;
    expect(headers.containsKey('User-Agent'), true);
    expect(headers['Authorization'], 'Bearer tok-abc');
  });

  test('Xtream live candidates prefer MPEG-TS before HLS', () {
    final api = ApiService(
      const Account(
        name: 'Test',
        baseUrl: 'http://example.com',
        username: 'user1',
        password: 'p@ss',
      ),
    );

    final candidates = api.liveCandidates(12345);

    expect(candidates, hasLength(3));
    expect(candidates.first, endsWith('/12345.ts'));
    expect(candidates[1], endsWith('/12345.m3u8'));
  });
}
