import 'dart:async';

import 'package:nexo_player/config/device_mode.dart';
import 'package:nexo_player/models/models.dart';
import 'package:nexo_player/screens/series_detail_screen.dart';
import 'package:nexo_player/screens/vod_detail_screen.dart';
import 'package:nexo_player/services/api_service.dart';
import 'package:nexo_player/state/app_state.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

const _account = Account(
    name: 'Prueba',
    baseUrl: 'http://test.example',
    username: 'u',
    password: 'p');
const _plot = 'Datos disponibles antes de terminar la escritura';

class _SlowDiskState extends AppState {
  final writeFinished = Completer<void>();
  var flushStarted = false;

  @override
  void setAccountCache(Account account, String name, List data,
          {bool scheduleSave = true}) =>
      super.setAccountCache(account, name, data, scheduleSave: false);

  @override
  Future<void> flushPersistentCache() {
    flushStarted = true;
    return writeFinished.future;
  }
}

class _ImmediateInfoApi extends ApiService {
  _ImmediateInfoApi() : super(_account);

  @override
  Future<Map<String, dynamic>?> getVodInfo(String vodId) async => {
        'info': {'plot': _plot}
      };

  @override
  Future<Map<String, dynamic>?> getSeriesInfo(String seriesId) async => {
        'info': {'plot': _plot},
        'episodes': {
          '1': [
            {
              'id': 'episode',
              'title': 'Episodio listo',
              'container_extension': 'mp4'
            }
          ]
        },
      };
}

void main() {
  for (final series in [false, true]) {
    testWidgets(
        '${series ? 'series' : 'movie'} publishes API data while disk flush is pending',
        (tester) async {
      SharedPreferences.setMockInitialValues({});
      DeviceMode.setUiMode(DeviceUiMode.tv);
      await tester.binding.setSurfaceSize(const Size(1280, 720));
      final state = _SlowDiskState();
      await tester.runAsync(() => state.addAccount(_account));
      addTearDown(() async {
        state.dispose();
        DeviceMode.setUiMode(DeviceUiMode.auto);
        await tester.binding.setSurfaceSize(null);
      });
      final api = _ImmediateInfoApi();
      await tester.pumpWidget(MaterialApp(
          home: series
              ? SeriesDetailScreen(
                  api: api,
                  appState: state,
                  seriesId: 'one',
                  title: 'Serie',
                  coverUrl: '')
              : VodDetailScreen(api: api, appState: state, item: const {
                  'stream_id': 'one',
                  'name': 'Película',
                  'stream_icon': ''
                })));
      await tester.pump(const Duration(milliseconds: 100));
      expect(state.flushStarted, isTrue);
      expect(state.writeFinished.isCompleted, isFalse);
      expect(find.text(_plot), findsOneWidget);
      state.writeFinished.complete();
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox());
    });
  }
}
