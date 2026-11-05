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
    testWidgets(
        '$type opens recent before Todo; Todo still shows the full catalog',
        (tester) async {
      SharedPreferences.setMockInitialValues({});
      DeviceMode.setUiMode(DeviceUiMode.tv);
      await tester.binding.setSurfaceSize(const Size(1280, 720));
      final state = AppState();
      const account = Account(
          name: 'Test',
          baseUrl: 'http://test.example',
          username: 'u',
          password: 'p');
      await tester.runAsync(() => state.addAccount(account));
      state.setAccountCache(account, '${type}_cats', [], scheduleSave: false);
      state.setAccountCache(
          account,
          type == 'vod' ? 'vod_streams' : 'series',
          [
            for (var i = 0; i < 35; i++)
              {
                'stream_id': '$i',
                'series_id': '$i',
                'name': 'Titulo $i',
                'added': '$i',
                'last_modified': '$i',
                'stream_icon': '',
                'cover': ''
              }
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
      expect(
          tester
              .widget<CategoryBar>(find.byType(CategoryBar))
              .selectedCategoryId,
          '__recently_added__');
      expect(tester.widget<ContentGrid>(find.byType(ContentGrid)).items,
          hasLength(30));
      expect(tester.getCenter(find.text('Recién añadido')).dx,
          lessThan(tester.getCenter(find.text('Todo')).dx));
      await tester.tap(find.text('Todo'));
      await tester.pumpAndSettle();
      expect(tester.widget<ContentGrid>(find.byType(ContentGrid)).items,
          hasLength(35));
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox());
    });
  }
}
