import 'package:nexo_player/config/device_mode.dart';
import 'package:nexo_player/models/models.dart';
import 'package:nexo_player/screens/series_detail_screen.dart';
import 'package:nexo_player/screens/vod_detail_screen.dart';
import 'package:nexo_player/services/api_service.dart';
import 'package:nexo_player/state/app_state.dart';
import 'package:nexo_player/widgets/common.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

const _account = Account(
    name: 'Perfil prueba',
    baseUrl: 'http://test.example',
    username: 'u',
    password: 'p');

void main() {
  testWidgets('movie Up to toolbar reveals the title of a scrolled hero',
      (tester) async {
    SharedPreferences.setMockInitialValues({});
    DeviceMode.setUiMode(DeviceUiMode.tv);
    await tester.binding.setSurfaceSize(const Size(960, 540));
    final state = AppState();
    await tester.runAsync(() => state.addAccount(_account));
    state.setAccountCache(
        _account,
        'vod_info_header',
        [
          {
            'info': {'plot': 'Sinopsis de prueba', 'rating': '8.4'}
          }
        ],
        scheduleSave: false);
    addTearDown(() async {
      state.dispose();
      DeviceMode.setUiMode(DeviceUiMode.auto);
      await tester.binding.setSurfaceSize(null);
    });
    await tester.pumpWidget(MaterialApp(
        home: VodDetailScreen(
      item: const {'stream_id': 'header', 'name': 'Cabecera película'},
      api: ApiService(_account),
      appState: state,
    )));
    await tester.pumpAndSettle();
    Focus.of(tester.element(find.text('Reproducir'))).requestFocus();
    await tester.pumpAndSettle();
    final scroll = tester
        .widget<CustomScrollView>(
            find.byKey(const ValueKey('vod-detail-scroll')))
        .controller!;
    scroll.jumpTo(150);
    await tester.pumpAndSettle();
    expect(tester.getTopLeft(find.text('Cabecera película')).dy, lessThan(64));
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowUp);
    await tester.pumpAndSettle();
    expect(scroll.offset, 0);
    expect(tester.getTopLeft(find.text('Cabecera película')).dy,
        greaterThanOrEqualTo(64));
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('TV synopsis can be read and scrolled with the remote',
      (tester) async {
    SharedPreferences.setMockInitialValues({});
    DeviceMode.setUiMode(DeviceUiMode.tv);
    await tester.binding.setSurfaceSize(const Size(960, 540));
    final state = AppState();
    await tester.runAsync(() => state.addAccount(_account));
    final synopsis =
        List.filled(90, 'Una descripción extensa y legible.').join('\n');
    state.setAccountCache(
        _account,
        'vod_info_long',
        [
          {
            'info': {'plot': synopsis}
          }
        ],
        scheduleSave: false);
    addTearDown(() async {
      state.dispose();
      DeviceMode.setUiMode(DeviceUiMode.auto);
      await tester.binding.setSurfaceSize(null);
    });
    await tester.pumpWidget(MaterialApp(
        home: VodDetailScreen(
      item: const {'stream_id': 'long', 'name': 'Película', 'stream_icon': ''},
      api: ApiService(_account),
      appState: state,
    )));
    await tester.pumpAndSettle();
    Focus.of(tester.element(find.text(synopsis))).requestFocus();
    await tester.pumpAndSettle();
    final scroll = tester
        .widget<CustomScrollView>(
            find.byKey(const ValueKey('vod-detail-scroll')))
        .controller!;
    final before = scroll.offset;
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
    await tester.pumpAndSettle();
    expect(scroll.offset, greaterThan(before));
    final after = scroll.offset;
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowUp);
    await tester.pumpAndSettle();
    expect(scroll.offset, lessThan(after));
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('long series season builds only visible episode cards',
      (tester) async {
    SharedPreferences.setMockInitialValues({});
    DeviceMode.setUiMode(DeviceUiMode.tv);
    await tester.binding.setSurfaceSize(const Size(1280, 720));
    final state = AppState();
    await tester.runAsync(() => state.addAccount(_account));
    state.setAccountCache(
        _account,
        'series_info_one',
        [
          {
            'info': {'plot': 'Una serie de prueba', 'rating': '8.4'},
            'episodes': {
              '1': [
                for (var i = 0; i < 120; i++)
                  {
                    'id': '$i',
                    'title': 'Capítulo $i',
                    'episode_num': i + 1,
                    'container_extension': 'mp4',
                    'info': {
                      'plot': 'Descripción del episodio $i',
                      'movie_image': ''
                    },
                  }
              ]
            },
          }
        ],
        scheduleSave: false);
    addTearDown(() async {
      state.dispose();
      DeviceMode.setUiMode(DeviceUiMode.auto);
      await tester.binding.setSurfaceSize(null);
    });
    await tester.pumpWidget(MaterialApp(
        home: SeriesDetailScreen(
      api: ApiService(_account),
      appState: state,
      seriesId: 'one',
      title: 'Serie de prueba',
      coverUrl: '',
    )));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('episode-119')), findsNothing);
    expect(tester.widgetList<CachedImage>(find.byType(CachedImage)).length,
        lessThan(20));
    FocusManager.instance.primaryFocus?.unfocus();
    final scrollable = find
        .descendant(
            of: find.byKey(const ValueKey('series-detail-scroll')),
            matching: find.byType(Scrollable))
        .first;
    await tester.scrollUntilVisible(
        find.byKey(const ValueKey('episode-119')), 1500,
        scrollable: scrollable, maxScrolls: 40);
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('episode-119')).hitTestable(),
        findsOneWidget);
    expect(find.byKey(const ValueKey('episode-0')), findsNothing);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('movie details keep actions and title usable on a narrow phone',
      (tester) async {
    SharedPreferences.setMockInitialValues({});
    DeviceMode.setUiMode(DeviceUiMode.mobile);
    await tester.binding.setSurfaceSize(const Size(320, 700));
    final state = AppState();
    await tester.runAsync(() => state.addAccount(_account));
    state.setAccountCache(
        _account,
        'vod_info_movie',
        [
          {
            'info': {
              'plot': 'Sinopsis legible',
              'genre': 'Aventura',
              'cast': 'Reparto de prueba',
              'rating': '8.2',
              'releasedate': '2026-01-01'
            },
          }
        ],
        scheduleSave: false);
    addTearDown(() async {
      state.dispose();
      DeviceMode.setUiMode(DeviceUiMode.auto);
      await tester.binding.setSurfaceSize(null);
    });
    await tester.pumpWidget(MaterialApp(
        home: VodDetailScreen(
      item: const {
        'stream_id': 'movie',
        'name': 'Una película con un título extenso',
        'stream_icon': ''
      },
      api: ApiService(_account),
      appState: state,
    )));
    await tester.pumpAndSettle();
    expect(find.text('Una película con un título extenso'), findsOneWidget);
    expect(find.text('Reproducir'), findsOneWidget);
    expect(find.byTooltip('Inicio'), findsOneWidget);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox());
  });

  test('backdrops use the provider image and tolerate incomplete metadata', () {
    expect(
        contentBackdrop({
          'backdrop_path': ['', 'https://img.example/back.jpg']
        }, fallback: 'poster'),
        'https://img.example/back.jpg');
    expect(
        contentBackdrop({'backdrop_path': null}, fallback: 'poster'), 'poster');
  });
}
