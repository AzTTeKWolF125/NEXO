import 'package:nexo_player/config/device_mode.dart';
import 'package:nexo_player/models/models.dart';
import 'package:nexo_player/screens/home_screen.dart';
import 'package:nexo_player/screens/vod_detail_screen.dart';
import 'package:nexo_player/state/app_state.dart';
import 'package:nexo_player/theme/app_theme.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  testWidgets('Mi lista restores its cyan selected card after detail Back',
      (tester) async {
    SharedPreferences.setMockInitialValues({});
    DeviceMode.setUiMode(DeviceUiMode.tv);
    await tester.binding.setSurfaceSize(const Size(1280, 720));
    final state = AppState();
    const account = Account(
        name: 'Prueba',
        baseUrl: 'http://test.example',
        username: 'u',
        password: 'p');
    await tester.runAsync(() => state.addAccount(account));
    final item = WatchLaterItem(
        id: 'one',
        title: 'Mi película',
        imageUrl: '',
        type: 'vod',
        accountKey: account.continueAccountKey,
        addedAt: DateTime(2026));
    await tester.runAsync(() => state.toggleWatchLater(item));
    state.setAccountCache(
        account,
        'vod_streams',
        [
          {'stream_id': 'one', 'name': 'Mi película', 'stream_icon': ''}
        ],
        scheduleSave: false);
    state.setAccountCache(
        account,
        'vod_info_one',
        [
          {
            'info': {'plot': 'Sinopsis de prueba'}
          }
        ],
        scheduleSave: false);
    addTearDown(() async {
      state.dispose();
      DeviceMode.setUiMode(DeviceUiMode.auto);
      await tester.binding.setSurfaceSize(null);
    });
    await tester.pumpWidget(ChangeNotifierProvider.value(
        value: state,
        child: MaterialApp(theme: AppTheme.dark, home: const HomeScreen())));
    await tester.pumpAndSettle();
    final cell = find.byKey(const ValueKey('watch-later-vod-one'));
    await tester.ensureVisible(cell);
    Focus.of(tester.element(find.text('Mi película'))).requestFocus();
    await tester.pumpAndSettle();
    final originalFocus = FocusManager.instance.primaryFocus;
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pumpAndSettle();
    expect(find.byType(VodDetailScreen), findsOneWidget);
    await tester.tap(find.byTooltip('Atrás'));
    await tester.pumpAndSettle();
    expect(find.byType(VodDetailScreen), findsNothing);
    expect(FocusManager.instance.primaryFocus, same(originalFocus));
    final visual = tester.widget<AnimatedContainer>(find
        .descendant(of: cell, matching: find.byType(AnimatedContainer))
        .first);
    final decoration = visual.decoration! as BoxDecoration;
    expect(decoration.color, AppColors.accent);
    expect((decoration.border! as Border).top.color, Colors.white);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox());
  });
}
