import 'package:nexo_player/config/device_mode.dart';
import 'package:nexo_player/models/models.dart';
import 'package:nexo_player/screens/series_tab.dart';
import 'package:nexo_player/screens/vod_tab.dart';
import 'package:nexo_player/state/app_state.dart';
import 'package:nexo_player/widgets/common.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  for (final type in ['vod', 'series']) {
    testWidgets('$type search finds an accented title outside the recent 30',
        (tester) async {
      SharedPreferences.setMockInitialValues({});
      DeviceMode.setUiMode(DeviceUiMode.mobile);
      await tester.binding.setSurfaceSize(const Size(800, 600));
      final state = AppState();
      const account = Account(
          name: 'Prueba',
          baseUrl: 'http://test.example',
          username: 'u',
          password: 'p');
      await tester.runAsync(() => state.addAccount(account));
      state.setAccountCache(account, '${type}_cats', [], scheduleSave: false);
      state.setAccountCache(
          account,
          type == 'vod' ? 'vod_streams' : 'series',
          [
            for (var i = 0; i < 40; i++)
              {
                'stream_id': '$i',
                'series_id': '$i',
                'name': i == 0 ? 'Árbol lejano' : 'Título $i',
                'added': '$i',
                'last_modified': '$i',
                'stream_icon': '',
                'cover': '',
              },
          ],
          scheduleSave: false);
      addTearDown(() async {
        state.dispose();
        DeviceMode.setUiMode(DeviceUiMode.auto);
        await tester.binding.setSurfaceSize(null);
      });
      await tester.pumpWidget(MaterialApp(
          home: type == 'vod'
              ? VodTab(account: account, state: state)
              : SeriesTab(account: account, state: state)));
      await tester.pumpAndSettle();
      expect(tester.widget<ContentGrid>(find.byType(ContentGrid)).items,
          hasLength(30));
      await tester.enterText(find.byType(TextField), '  ARBOL   lejano ');
      await tester.pump(const Duration(milliseconds: 300));
      await tester.pumpAndSettle();
      final results =
          tester.widget<ContentGrid>(find.byType(ContentGrid)).items;
      expect(results, hasLength(1));
      expect(results.single['name'], 'Árbol lejano');
      expect(
          tester
              .widget<CategoryBar>(find.byType(CategoryBar))
              .selectedCategoryId,
          isNull);
      expect(
          tester.widget<TextField>(find.byType(TextField)).focusNode!.hasFocus,
          isTrue,
          reason: 'Switching from recent to all must not close mobile search');
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox());
    });
  }
}
