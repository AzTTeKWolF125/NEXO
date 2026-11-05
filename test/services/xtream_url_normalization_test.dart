import 'package:nexo_player/models/models.dart';
import 'package:nexo_player/services/api_service.dart';
import 'package:nexo_player/services/xtream_login_service.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('Xtream URL normalization', () {
    test('does not leave empty query or fragment delimiters', () {
      expect(
        XtreamLoginService.normalizeBaseUrl('http://example.com:2086'),
        'http://example.com:2086',
      );
      expect(
        XtreamLoginService.normalizeBaseUrl(
          'http://example.com:2086/player_api.php?legacy=1#portal',
        ),
        'http://example.com:2086',
      );
    });

    test('builds live candidates with the path before the query or fragment',
        () {
      final api = ApiService(
        const Account(
          name: 'Test',
          baseUrl: 'http://example.com:2086?#',
          username: 'user',
          password: 'pass',
        ),
      );

      expect(
        api.liveCandidates(1924),
        const [
          'http://example.com:2086/live/user/pass/1924.ts',
          'http://example.com:2086/live/user/pass/1924.m3u8',
          'http://example.com:2086/live/user/pass/1924',
        ],
      );
    });
  });
}
