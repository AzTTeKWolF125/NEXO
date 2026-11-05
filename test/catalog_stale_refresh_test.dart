import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:nexo_player/config/device_mode.dart';
import 'package:nexo_player/models/models.dart';
import 'package:nexo_player/screens/live_tab.dart';
import 'package:nexo_player/screens/series_tab.dart';
import 'package:nexo_player/screens/vod_tab.dart';
import 'package:nexo_player/state/app_state.dart';
import 'package:nexo_player/widgets/common.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _HeldPersistenceState extends AppState {
  final diskStarted = Completer<void>();
  final diskFinished = Completer<void>();

  @override
  void setAccountCache(Account account, String name, List data,
          {bool scheduleSave = true}) =>
      super.setAccountCache(account, name, data, scheduleSave: false);

  @override
  Future<void> flushPersistentCache() {
    if (!diskStarted.isCompleted) diskStarted.complete();
    return diskFinished.future;
  }
}

Future<void> _pumpUntil(WidgetTester tester, bool Function() ready) async {
  // HTTP events need the real event loop while API pacing and widget updates
  // use the test clock. Advance both instead of blocking either on a Future.
  for (var attempt = 0; attempt < 100 && !ready(); attempt++) {
    await tester.pump(const Duration(milliseconds: 50));
    await tester
        .runAsync(() => Future<void>.delayed(const Duration(milliseconds: 10)));
  }
  expect(ready(), isTrue, reason: 'The refresh must reach its next phase');
}

void main() {
  for (final type in ['live', 'vod', 'series']) {
    testWidgets(
        '$type keeps cached content during manual refresh and publishes RAM before disk',
        (tester) async {
      HttpOverrides.global = null;
      SharedPreferences.setMockInitialValues({});
      DeviceMode.setUiMode(DeviceUiMode.tv);
      await tester.binding.setSurfaceSize(const Size(1280, 720));
      final networkStarted = Completer<void>();
      final networkFinished = Completer<void>();
      final state = _HeldPersistenceState();
      late HttpServer server;
      late StreamSubscription<HttpRequest> subscription;
      await tester.runAsync(() async {
        server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
        subscription = server.listen((request) async {
          final action = request.uri.queryParameters['action'] ?? 'user_info';
          Object response;
          if (action == 'user_info') {
            response = {
              'user_info': {'auth': 1, 'status': 'Active'}
            };
          } else if (action.endsWith('_categories')) {
            response = [
              {'category_id': '1', 'category_name': 'Prueba'}
            ];
          } else {
            if (!networkStarted.isCompleted) networkStarted.complete();
            await networkFinished.future;
            response = [
              {
                'stream_id': 'new',
                'series_id': 'new',
                'name': 'Contenido nuevo',
                'stream_icon': '',
                'cover': '',
                'category_id': '1',
                'added': '2',
              }
            ];
          }
          request.response.persistentConnection = false;
          request.response.headers.contentType = ContentType.json;
          request.response.write(jsonEncode(response));
          await request.response.close();
        });
      });
      final account = Account(
          name: 'Prueba',
          baseUrl: 'http://127.0.0.1:${server.port}',
          username: 'synthetic',
          password: 'synthetic');
      await tester.runAsync(() => state.addAccount(account));
      state.setAccountCache(account, '${type}_cats', [
        {'category_id': '1', 'category_name': 'Prueba'}
      ]);
      state.setAccountCache(
          account, type == 'series' ? 'series' : '${type}_streams', [
        {
          'stream_id': 'old',
          'series_id': 'old',
          'name': 'Contenido guardado',
          'stream_icon': '',
          'cover': '',
          'category_id': '1',
          'added': '1'
        }
      ]);
      if (type == 'live') {
        state.setAccountCache(account, 'live_streams_cat_1',
            state.getAccountCache(account, 'live_streams')!);
      }
      addTearDown(() async {
        if (!networkFinished.isCompleted) networkFinished.complete();
        if (!state.diskFinished.isCompleted) state.diskFinished.complete();
        await tester.runAsync(() async {
          await Future<void>.delayed(const Duration(milliseconds: 60));
          await subscription.cancel();
          await server.close(force: true);
        });
        state.dispose();
        DeviceMode.setUiMode(DeviceUiMode.auto);
        await tester.binding.setSurfaceSize(null);
      });
      await tester.pumpWidget(MaterialApp(
          home: type == 'live'
              ? LiveTab(account: account, state: state)
              : type == 'vod'
                  ? VodTab(account: account, state: state)
                  : SeriesTab(account: account, state: state)));
      await tester.pump(const Duration(milliseconds: 100));
      await tester.pump();
      if (type == 'live') {
        await tester.tap(find.byWidgetPredicate((widget) =>
            widget is CategoryChip && widget.label.startsWith('Prueba')));
        await tester.pump(const Duration(milliseconds: 100));
      }
      final refresh = find.byWidgetPredicate((widget) =>
          widget is IconButton &&
          widget.icon is Icon &&
          (widget.icon as Icon).icon == Icons.refresh);
      await tester.tap(refresh);
      await _pumpUntil(tester, () => networkStarted.isCompleted);
      await tester.pump();
      expect(find.text('Contenido guardado').hitTestable(), findsOneWidget,
          reason: 'Refreshing must not replace usable content with a skeleton');
      networkFinished.complete();
      await _pumpUntil(tester, () => state.diskStarted.isCompleted);
      await tester.pump();
      expect(state.diskFinished.isCompleted, isFalse);
      expect(find.text('Contenido nuevo').hitTestable(), findsOneWidget,
          reason:
              'Fresh RAM data must not wait behind a slow persistence queue');
      state.diskFinished.complete();
      await _pumpUntil(tester, () => !state.isRefreshingContentScope(type));
      await tester.pump(const Duration(milliseconds: 100));
      await tester.pump();
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox());
    });
  }
}
