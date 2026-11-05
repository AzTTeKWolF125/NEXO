import 'package:nexo_player/models/models.dart';
import 'package:nexo_player/widgets/account_profile.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('account avatar preferences survive serialization', () {
    const account = Account(
      name: 'Sala',
      baseUrl: 'http://example.test',
      username: 'user',
      password: 'pass',
      avatarId: 5,
      avatarPath: r'C:\profiles\sala.png',
    );

    final restored = Account.fromJson(account.toJson());
    expect(restored.avatarId, 5);
    expect(restored.avatarPath, account.avatarPath);
  });

  test('channels-only preference survives serialization', () {
    const account = Account(
      name: 'Canales',
      baseUrl: 'http://example.test',
      username: 'user',
      password: 'pass',
      channelsOnly: true,
    );

    final restored = Account.fromJson(account.toJson());
    expect(restored.channelsOnly, isTrue);
  });

  test('launcher account id is stable and never exposes credentials', () {
    const account = Account(
      name: 'Sala',
      baseUrl: 'http://private.example:8080',
      username: 'secret-user',
      password: 'secret-password',
    );

    expect(account.launcherAccountId, account.launcherAccountId);
    expect(account.launcherAccountId, isNot(contains(account.baseUrl)));
    expect(account.launcherAccountId, isNot(contains(account.username)));
    expect(account.launcherAccountId, isNot(contains(account.password)));
  });

  test('remaining account time is presented without rounding up days', () {
    final now = DateTime.utc(2026, 1, 1);
    final account = Account(
      name: 'Sala',
      baseUrl: 'http://example.test',
      username: 'user',
      password: 'pass',
      expiresAtSeconds:
          now.add(const Duration(hours: 50)).millisecondsSinceEpoch ~/ 1000,
    );

    expect(accountRemainingShort(account, now: now), '2 d 2 h');
  });
}
