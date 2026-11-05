import 'package:nexo_player/config/device_mode.dart';
import 'package:nexo_player/models/models.dart';
import 'package:nexo_player/screens/home_screen.dart';
import 'package:nexo_player/screens/vod_detail_screen.dart';
import 'package:nexo_player/screens/vod_tab.dart';
import 'package:nexo_player/state/app_state.dart';
import 'package:nexo_player/widgets/common.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  testWidgets(
      'a refreshing section opens on the first press and cached content stays interactive',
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
    state.setAccountCache(account, 'vod_cats', [], scheduleSave: false);
    state.setAccountCache(
        account,
        'vod_streams',
        [
          {'stream_id': 'one', 'name': 'Película en caché', 'stream_icon': ''}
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
    state.beginContentRefresh(
        scope: 'vod',
        accountKey: account.accountKey,
        manual: false,
        message: 'Actualizando películas');
    addTearDown(() async {
      state.dispose();
      DeviceMode.setUiMode(DeviceUiMode.auto);
      await tester.binding.setSurfaceSize(null);
    });
    await tester.pumpWidget(ChangeNotifierProvider.value(
        value: state, child: const MaterialApp(home: HomeScreen())));
    await tester.pump(const Duration(milliseconds: 100));
    await tester.tap(find.byKey(const ValueKey('tv-home-section-vod')));
    await tester.pump(const Duration(milliseconds: 100));
    await tester.pump();
    expect(find.byType(VodTab), findsOneWidget);
    expect(find.text('Película en caché').hitTestable(), findsOneWidget);
    expect(find.byType(ContentRefreshOverlay), findsOneWidget);
    expect(
        find.descendant(
            of: find.byType(ContentRefreshOverlay),
            matching: find.byType(AbsorbPointer)),
        findsNothing);
    await tester.tap(find.text('Película en caché'));
    await tester.pump(const Duration(milliseconds: 450));
    await tester.pump();
    expect(find.byType(VodDetailScreen), findsOneWidget);
    state.endContentRefresh(scope: 'vod', accountKey: account.accountKey);
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox());
  });
}
