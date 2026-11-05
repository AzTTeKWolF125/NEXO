import 'package:nexo_player/models/models.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  const legacy = Account(
      name: 'Perfil',
      baseUrl: 'http://Server.invalid/Base',
      username: 'Viewer',
      password: 'password.');

  test('old serialized accounts retain their existing content scope', () {
    final data = legacy.toJson()..remove('useExactContentIdentity');
    final restored = Account.fromJson(data);
    expect(restored.useExactContentIdentity, isFalse);
    expect(restored.accountKey, 'xtream|http://server.invalid/base|viewer');
    expect(restored.continueAccountKey, legacy.continueAccountKey);
  });

  test('opt-in identity separates case-sensitive source and user names', () {
    final exact = legacy.copyWith(useExactContentIdentity: true);
    expect(
        exact.accountKey, isNot(exact.copyWith(username: 'viewer').accountKey));
    expect(
        exact.accountKey,
        isNot(
            exact.copyWith(baseUrl: 'http://server.invalid/base').accountKey));
    expect(exact.accountKey,
        exact.copyWith(baseUrl: 'http://SERVER.invalid:80/Base/').accountKey);
    expect(exact.accountKey, isNot(contains('Viewer')));
    expect(exact.accountKey,
        exact.copyWith(name: 'Otro nombre', password: 'new.').accountKey);
  });

  test('opt-in source identity survives serialization and later edits', () {
    final exact = legacy.copyWith(useExactContentIdentity: true);
    final restored = Account.fromJson(exact.toJson());
    expect(restored.useExactContentIdentity, isTrue);
    expect(restored.accountKey, exact.accountKey);
    expect(restored.copyWith(avatarId: 4).accountKey, exact.accountKey);
  });

  test('signed M3U addresses remain exact and untouched in the model', () {
    const list = Account(
        name: 'Lista',
        baseUrl: '',
        username: '',
        password: '',
        accountType: 'm3u',
        m3uUrl: 'https://cdn.invalid/List?sig=AbC',
        useExactContentIdentity: true);
    expect(list.copyWith(m3uUrl: 'https://cdn.invalid/List?sig=abc').accountKey,
        isNot(list.accountKey));
    expect(Account.fromJson(list.toJson()).m3uUrl, list.m3uUrl);
  });
}
