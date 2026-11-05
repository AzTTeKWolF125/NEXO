import 'package:nexo_player/services/xtream_login_service.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('private access requires positive authorization and rejects blocked statuses',
      () {
    bool authorized(Object? auth, Object? status) =>
        XtreamLoginService.isAuthorized({
          'user_info': {'auth': auth, 'status': status},
        });

    expect(authorized(1, 'Active'), isTrue);
    expect(authorized(true, ' ACTIVE '), isTrue);
    expect(authorized(0, 'Active'), isFalse);
    expect(authorized(null, 'Active'), isFalse);
    expect(authorized(1, 'Disabled'), isFalse);
    expect(authorized(1, 'Expired'), isFalse);
    expect(authorized(1, null), isTrue);
    expect(XtreamLoginService.isAuthorized(null), isFalse);
  });

  group('XtreamLoginService.normalizeBaseUrl', () {
    test('local addresses work with no scheme, HTTP, HTTPS and pasted spaces',
        () {
      for (final raw in [
        '192.0.2.10',
        ' http://192.0.2.10/ ',
        'HTTP://192.0.2.10',
        '192.0.2.10&#x20;'
      ]) {
        expect(XtreamLoginService.normalizeBaseUrl(raw), 'http://192.0.2.10');
      }
      expect(XtreamLoginService.normalizeBaseUrl('HTTPS://192.0.2.10:8443/'),
          'https://192.0.2.10:8443');
      expect(XtreamLoginService.normalizeBaseUrl('http://not a host'), isEmpty);
      expect(XtreamLoginService.normalizeBaseUrl('http://host:99999'), isEmpty);
    });
    test('adds HTTP and removes known API files', () {
      expect(
        XtreamLoginService.normalizeBaseUrl(
          'panel.example.com:8080/player_api.php?username=test',
        ),
        'http://panel.example.com:8080',
      );
    });

    test('preserves a valid HTTPS path and removes trailing slashes', () {
      expect(
        XtreamLoginService.normalizeBaseUrl(
          'https://panel.example.com/xtream///',
        ),
        'https://panel.example.com/xtream',
      );
    });

    test('rejects unsupported schemes and invalid hosts', () {
      expect(
        XtreamLoginService.normalizeBaseUrl('ftp://panel.example.com'),
        isEmpty,
      );
      expect(XtreamLoginService.normalizeBaseUrl('http://'), isEmpty);
    });
  });
}
