import 'package:nexo_player/models/account_expiry.dart';
import 'package:nexo_player/models/models.dart';
import 'package:nexo_player/theme/app_theme.dart';
import 'package:nexo_player/widgets/account_profile.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

final _now = DateTime.utc(2026, 10, 28, 12);
Account _account(Duration? remaining) => Account(
    name: 'Perfil de prueba',
    baseUrl: 'https://synthetic.invalid',
    username: 'synthetic',
    password: 'synthetic',
    expiresAtSeconds: remaining == null
        ? null
        : _now.add(remaining).millisecondsSinceEpoch ~/ 1000);

void main() {
  final cases = <(Duration?, AccountExpiryLevel, Color, bool)>[
    (null, AccountExpiryLevel.unlimited, AppColors.accent, false),
    (
      const Duration(days: 11),
      AccountExpiryLevel.healthy,
      AppColors.success,
      false
    ),
    (
      const Duration(days: 10, seconds: 1),
      AccountExpiryLevel.healthy,
      AppColors.success,
      false
    ),
    (
      const Duration(days: 10),
      AccountExpiryLevel.warning,
      AppColors.warning,
      false
    ),
    (
      const Duration(days: 5),
      AccountExpiryLevel.warning,
      AppColors.warning,
      true
    ),
    (
      const Duration(days: 4, hours: 23),
      AccountExpiryLevel.critical,
      AppColors.error,
      true
    ),
    (
      const Duration(days: 4, hours: 12),
      AccountExpiryLevel.critical,
      AppColors.error,
      true
    ),
    (
      const Duration(hours: 3, minutes: 12),
      AccountExpiryLevel.critical,
      AppColors.error,
      true
    ),
    (Duration.zero, AccountExpiryLevel.expired, AppColors.error, true),
    (
      const Duration(seconds: -1),
      AccountExpiryLevel.expired,
      AppColors.error,
      true
    ),
  ];
  for (final value in cases) {
    test('expiry boundary ${value.$1} has ${value.$2} state and correct notice',
        () {
      final account = _account(value.$1);
      final expiry = AccountExpirySnapshot.forAccount(account, now: _now);
      expect(expiry.level, value.$2);
      expect(accountRemainingColor(account, now: _now), value.$3);
      expect(expiry.showWarning, value.$4);
    });
  }
  test('labels never round four days up to five and keep hours below one day',
      () {
    expect(
        accountRemainingShort(_account(const Duration(days: 4, hours: 23)),
            now: _now),
        '4 d 23 h');
    expect(
        accountRemainingShort(_account(const Duration(hours: 3, minutes: 12)),
            now: _now),
        '3 h 12 min');
    expect(accountRemainingShort(_account(null), now: _now), '∞');
  });

  testWidgets('badge has the requested color and exact expiry tooltip',
      (tester) async {
    final account = _account(const Duration(days: 4, hours: 23));
    await tester.pumpWidget(MaterialApp(
        home: Scaffold(
            body: AccountExpiryBadge(account: account, clock: () => _now))));
    final label = tester.widget<Text>(find.text('4 d 23 h'));
    expect(label.style!.color, AppColors.error);
    final date = account.expiresAt!;
    String two(int value) => value.toString().padLeft(2, '0');
    expect(
        find.byTooltip(RegExp(
            'Vence el ${two(date.day)}/${two(date.month)}/${date.year} ${two(date.hour)}:${two(date.minute)}')),
        findsOneWidget);
    expect(tester.binding.transientCallbackCount, 0);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('top notice consumes safe area once and fits large phone text',
      (tester) async {
    await tester.binding.setSurfaceSize(const Size(390, 844));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.pumpWidget(MaterialApp(
        builder: (context, child) => MediaQuery(
            data: MediaQuery.of(context).copyWith(
                padding: const EdgeInsets.only(top: 24),
                textScaler: const TextScaler.linear(2)),
            child: child!),
        home: AccountExpiryFrame(
            account: _account(const Duration(days: 3)),
            clock: () => _now,
            child: Scaffold(body: Builder(builder: (context) {
              expect(MediaQuery.paddingOf(context).top, 0);
              return const Text('Contenido');
            })))));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('account-expiry-notice')), findsOneWidget);
    expect(tester.getTopLeft(find.text('Contenido')).dy, greaterThan(24));
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('unlimited, logged out and playback never show a warning',
      (tester) async {
    for (final value in [
      (null, false),
      (_account(null), false),
      (_account(const Duration(days: 3)), true)
    ]) {
      await tester.pumpWidget(MaterialApp(
          home: AccountExpiryFrame(
              account: value.$1,
              playbackActive: value.$2,
              clock: () => _now,
              child: const Scaffold(body: Text('Contenido')))));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('account-expiry-notice')), findsNothing);
    }
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('counter refreshes at a minute boundary and pauses offstage',
      (tester) async {
    var now = _now;
    var reads = 0;
    DateTime clock() {
      reads++;
      return now;
    }

    final account = _account(const Duration(hours: 2));
    Future<void> mount(bool visible) => tester.pumpWidget(MaterialApp(
        home: Scaffold(
            body: TickerMode(
                enabled: visible,
                child: AccountExpiryBadge(account: account, clock: clock)))));
    await mount(true);
    expect(find.text('2 h'), findsOneWidget);
    now = now.add(const Duration(minutes: 1));
    await tester.pump(const Duration(minutes: 1));
    expect(find.text('1 h 59 min'), findsOneWidget);
    await mount(false);
    final pausedReads = reads;
    now = now.add(const Duration(minutes: 10));
    await tester.pump(const Duration(minutes: 10));
    expect(reads, pausedReads);
    await mount(true);
    expect(find.text('1 h 49 min'), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
  });
}
