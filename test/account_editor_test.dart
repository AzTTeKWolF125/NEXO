import 'dart:async';

import 'package:nexo_player/config/device_mode.dart';
import 'package:nexo_player/models/models.dart';
import 'package:nexo_player/widgets/account_editor.dart';
import 'package:nexo_player/widgets/tv_controls.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

const original = Account(
    name: 'Perfil original',
    baseUrl: 'http://synthetic.invalid:8080',
    username: 'old-user',
    password: 'old-pass.',
    accountType: 'xtream_managed',
    expiresAtSeconds: 2000000000);

Future<void> finish(WidgetTester tester) async {
  await tester.pumpWidget(const SizedBox());
  debugDefaultTargetPlatformOverride = null;
}

Future<void> mount(WidgetTester tester,
    {required Future<void> Function(Account) onSave,
    Future<Map<String, dynamic>?> Function(Account)? validate,
    double textScale = 1}) async {
  await tester.pumpWidget(MaterialApp(
      builder: (context, child) => MediaQuery(
          data: MediaQuery.of(context)
              .copyWith(textScaler: TextScaler.linear(textScale)),
          child: child!),
      home: Builder(
          builder: (context) => Scaffold(
                  body: TextButton(
                onPressed: () => showDialog<Account>(
                    context: context,
                    builder: (_) => AccountEditorDialog(
                        initialAccount: original,
                        onSave: onSave,
                        validateCredentials: validate)),
                child: const Text('Abrir'),
              )))));
  await tester.tap(find.text('Abrir'));
  await tester.pumpAndSettle();
}

void main() {
  tearDown(() {
    debugDefaultTargetPlatformOverride = null;
    DeviceMode.setUiMode(DeviceUiMode.auto);
  });

  testWidgets('PC edits profile locally and keeps credentials and expiry',
      (tester) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.windows;
    DeviceMode.setUiMode(DeviceUiMode.tv);
    Account? saved;
    var requests = 0;
    await mount(tester,
        onSave: (account) async => saved = account,
        validate: (_) async {
          requests++;
          return null;
        });
    expect(find.byType(TextField), findsNWidgets(4));
    expect(find.byKey(const ValueKey('profile-server')), findsOneWidget);
    expect(find.byKey(const ValueKey('profile-photo')), findsOneWidget);
    await tester.enterText(
        find.byKey(const ValueKey('profile-name')), 'Nuevo nombre');
    await tester.ensureVisible(find.byKey(const ValueKey('profile-save')));
    await tester.tap(find.byKey(const ValueKey('profile-save')));
    await tester.pumpAndSettle();
    expect(saved?.name, 'Nuevo nombre');
    expect(saved?.password, original.password);
    expect(saved?.expiresAtSeconds, original.expiresAtSeconds);
    expect(requests, 0);
    expect(find.byType(AccountEditorDialog), findsNothing);
    await finish(tester);
  });

  testWidgets('invalid credentials never reach persistence', (tester) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.windows;
    var saves = 0;
    var requests = 0;
    await mount(tester,
        onSave: (_) async => saves++,
        validate: (_) async {
          requests++;
          return {
            'user_info': {'auth': 0, 'status': 'Disabled'}
          };
        });
    await tester.enterText(
        find.byKey(const ValueKey('profile-user')), 'invalid-user');
    await tester.tap(find.byKey(const ValueKey('profile-save')));
    await tester.pumpAndSettle();
    expect(requests, 1);
    expect(saves, 0);
    expect(find.textContaining('Tus datos anteriores se conservan'),
        findsOneWidget);
    expect(find.byType(AccountEditorDialog), findsOneWidget);
    expect(original.username, 'old-user');
    await finish(tester);
  });

  testWidgets('valid edit normalizes server and keeps exact password',
      (tester) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.windows;
    Account? checked;
    Account? saved;
    await mount(tester,
        onSave: (account) async => saved = account,
        validate: (account) async {
          checked = account;
          return {
            'user_info': {
              'auth': '1',
              'status': 'Active',
              'exp_date': '2100000000'
            }
          };
        });
    await tester.enterText(find.byKey(const ValueKey('profile-server')),
        'synthetic.invalid:2086/player_api.php?username=ignored');
    await tester.enterText(
        find.byKey(const ValueKey('profile-password')), 'new-password.');
    await tester.tap(find.byKey(const ValueKey('profile-save')));
    await tester.pumpAndSettle();
    expect(checked?.baseUrl, 'http://synthetic.invalid:2086');
    expect(checked?.password, 'new-password.');
    expect(saved?.expiresAtSeconds, 2100000000);
    expect(saved?.status, 'Active');
    await finish(tester);
  });

  testWidgets('save stays single-flight while validation is pending',
      (tester) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.windows;
    final pending = Completer<Map<String, dynamic>?>();
    var requests = 0;
    var saves = 0;
    await mount(tester,
        onSave: (_) async => saves++,
        validate: (_) {
          requests++;
          return pending.future;
        });
    await tester.enterText(
        find.byKey(const ValueKey('profile-user')), 'new-user');
    await tester.tap(find.byKey(const ValueKey('profile-save')));
    await tester.pump();
    expect(requests, 1);
    expect(
        tester
            .widget<FilledButton>(find.byKey(const ValueKey('profile-save')))
            .onPressed,
        isNull);
    pending.complete({
      'user_info': {'auth': 1, 'status': 'Active', 'exp_date': null}
    });
    await tester.pumpAndSettle();
    expect(saves, 1);
    await finish(tester);
  });

  testWidgets('TV exposes remote keyboard fields for all connection details',
      (tester) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.android;
    DeviceMode.setUiMode(DeviceUiMode.tv);
    await mount(tester, onSave: (_) async {});
    expect(find.byType(TvInputFieldTile), findsNWidgets(4));
    expect(find.byType(TextField), findsNothing);
    expect(tester.takeException(), isNull);
    await finish(tester);
  });

  testWidgets('phone editor scrolls without overflow with larger text',
      (tester) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.android;
    DeviceMode.setUiMode(DeviceUiMode.mobile);
    await tester.binding.setSurfaceSize(const Size(390, 844));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await mount(tester, onSave: (_) async {}, textScale: 1.4);
    await tester.ensureVisible(find.byKey(const ValueKey('profile-photo')));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    await tester.tap(find.text('Cancelar'));
    await tester.pumpAndSettle();
    expect(find.byType(AccountEditorDialog), findsNothing);
    await finish(tester);
  });

  testWidgets('TV focus reveals connection fields below the visible area',
      (tester) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.android;
    DeviceMode.setUiMode(DeviceUiMode.tv);
    await tester.binding.setSurfaceSize(const Size(960, 540));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await mount(tester, onSave: (_) async {});
    final field = find.byKey(const ValueKey('profile-password'));
    final target = find
        .descendant(of: field, matching: find.byType(GestureDetector))
        .first;
    Focus.of(tester.element(target)).requestFocus();
    await tester.pumpAndSettle();
    final scroll = tester.state<ScrollableState>(find
        .descendant(
            of: find.byType(AccountEditorDialog),
            matching: find.byType(Scrollable))
        .first);
    expect(scroll.position.pixels, greaterThan(0));
    final fieldRect = tester.getRect(field);
    final viewportRect = tester.getRect(find.byType(SingleChildScrollView));
    // The focus scale paints a small halo beyond the layout bounds.
    expect(viewportRect.contains(fieldRect.center), isTrue);
    expect(fieldRect.intersect(viewportRect).height,
        greaterThan(fieldRect.height * 0.9));
    expect(tester.takeException(), isNull);
    await finish(tester);
  });
}
