// Real Flutter screens, synthetic data and artwork served only on loopback.
// This target is never included in a normal APK or Windows installer.
import 'dart:io';
import 'dart:ui' as ui;

import 'package:nexo_player/config/device_mode.dart';
import 'package:nexo_player/models/models.dart';
import 'package:nexo_player/models/offline_download.dart';
import 'package:nexo_player/screens/account_selection_screen.dart';
import 'package:nexo_player/screens/dashboard_screen.dart';
import 'package:nexo_player/screens/live_tab.dart';
import 'package:nexo_player/screens/login_screen.dart';
import 'package:nexo_player/screens/offline_downloads_screen.dart';
import 'package:nexo_player/screens/settings_screen.dart';
import 'package:nexo_player/screens/series_detail_screen.dart';
import 'package:nexo_player/screens/series_tab.dart';
import 'package:nexo_player/screens/vod_detail_screen.dart';
import 'package:nexo_player/screens/vod_tab.dart';
import 'package:nexo_player/services/api_service.dart';
import 'package:nexo_player/services/offline_download_service.dart';
import 'package:nexo_player/services/image_cache_manager.dart';
import 'package:nexo_player/state/app_state.dart';
import 'package:nexo_player/theme/app_theme.dart';
import 'package:nexo_player/widgets/account_editor.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

const _titles = [
  'La última órbita',
  'Horizonte azul',
  'Tiempo de volver',
  'Después de la lluvia',
  'Luces del norte',
  'Ciudad nocturna'
];

class _PreviewDownloads extends ChangeNotifier
    implements OfflineDownloadService {
  final List<OfflineDownloadItem> items;
  _PreviewDownloads(this.items);
  @override
  bool get isSupported => true;
  @override
  List<OfflineDownloadItem> get downloads => List.unmodifiable(items);
  @override
  Future<void> load() async {}
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

Future<void> _fonts(WidgetTester tester) => tester.runAsync(() async {
      final flutterRoot = Platform.environment['FLUTTER_ROOT']!;
      final folder = '$flutterRoot/bin/cache/artifacts/material_fonts';
      for (final family in ['Roboto', 'Ahem']) {
        final loader = FontLoader(family);
        for (final weight in ['regular', 'bold']) {
          final bytes = await File('$folder/roboto-$weight.ttf').readAsBytes();
          loader.addFont(Future.value(ByteData.sublistView(bytes)));
        }
        await loader.load();
      }
      final bytes =
          await File('$folder/materialicons-regular.otf').readAsBytes();
      await (FontLoader('MaterialIcons')
            ..addFont(Future.value(ByteData.sublistView(bytes))))
          .load();
    });

Future<Uint8List> _poster(int index) async {
  final recorder = ui.PictureRecorder();
  final canvas = Canvas(recorder);
  const size = Size(420, 630);
  final colors = <List<Color>>[
    [const Color(0xFF07536C), const Color(0xFF080F27), const Color(0xFF78E5EE)],
    [const Color(0xFF443974), const Color(0xFF0C152D), const Color(0xFFE2B4FF)],
    [const Color(0xFF755634), const Color(0xFF10243B), const Color(0xFFF4CC87)],
  ][index % 3];
  canvas.drawRect(
      Offset.zero & size,
      Paint()
        ..shader = LinearGradient(
                begin: Alignment.topLeft,
                end: Alignment.bottomRight,
                colors: colors.take(2).toList())
            .createShader(Offset.zero & size));
  canvas.drawCircle(const Offset(280, 176), 96, Paint()..color = colors[2]);
  final ridge = Path()
    ..moveTo(0, 430)
    ..lineTo(120, 220)
    ..lineTo(236, 392)
    ..lineTo(348, 252)
    ..lineTo(420, 410)
    ..lineTo(420, 630)
    ..lineTo(0, 630)
    ..close();
  canvas.drawPath(ridge, Paint()..color = const Color(0xFF102336));
  for (var i = 0; i < 8; i++) {
    canvas.drawLine(
        Offset(0, 430 + i * 17),
        Offset(420, 400 + i * 24),
        Paint()
          ..color = colors[2].withValues(alpha: .12)
          ..strokeWidth = 1);
  }
  final caption = TextPainter(
      textDirection: TextDirection.ltr,
      text: const TextSpan(
          text: 'VISTA DE DISEÑO',
          style: TextStyle(
              fontFamily: 'Roboto',
              color: Colors.white70,
              fontWeight: FontWeight.w700,
              letterSpacing: 2.5,
              fontSize: 16)))
    ..layout(maxWidth: 360);
  caption.paint(canvas, const Offset(28, 34));
  final title = TextPainter(
      textDirection: TextDirection.ltr,
      text: TextSpan(
          text: _titles[index % _titles.length].toUpperCase(),
          style: const TextStyle(
              fontFamily: 'Roboto',
              color: Colors.white,
              fontWeight: FontWeight.w900,
              fontSize: 35,
              height: 1.05)))
    ..layout(maxWidth: 360);
  title.paint(canvas, Offset(28, 580 - title.height));
  final image = await recorder.endRecording().toImage(420, 630);
  final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
  image.dispose();
  return bytes!.buffer.asUint8List();
}

Future<void> _save(WidgetTester tester, GlobalKey key, String name) =>
    tester.runAsync(() async {
      final boundary =
          key.currentContext!.findRenderObject()! as RenderRepaintBoundary;
      final image = await boundary.toImage(pixelRatio: 1);
      final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
      await File('.tmp/mobile_preview/$name.png')
          .writeAsBytes(bytes!.buffer.asUint8List());
      image.dispose();
    });

void main() {
  testWidgets(
      'capture complete mobile presentation with marked synthetic content',
      (tester) async {
    HttpOverrides.global = null;
    DeviceMode.setUiMode(DeviceUiMode.mobile);
    // Fixture target only: never read or persist the user's preferences.
    // ignore: invalid_use_of_visible_for_testing_member
    SharedPreferences.setMockInitialValues({});
    final directory = Directory(
            '.tmp/mobile_preview/cache_${DateTime.now().microsecondsSinceEpoch}')
        .absolute;
    await tester.runAsync(() => directory.create(recursive: true));
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      const MethodChannel('plugins.flutter.io/path_provider'),
      (_) async => directory.path,
    );
    await _fonts(tester);
    final posters = <Uint8List>[];
    for (var i = 0; i < _titles.length; i++) {
      final poster = await tester.runAsync(() => _poster(i));
      posters.add(poster!);
    }
    late HttpServer server;
    await tester.runAsync(() async {
      server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      server.listen((request) async {
        if (request.uri.path.startsWith('/art/')) {
          final index =
              int.tryParse(request.uri.pathSegments.last.split('.').first) ?? 0;
          request.response.headers.contentType = ContentType('image', 'png');
          request.response.add(posters[index % posters.length]);
        } else {
          request.response.statusCode = HttpStatus.notFound;
        }
        await request.response.close();
      });
    });
    final origin = 'http://127.0.0.1:${server.port}';
    final account = Account(
        name: 'Perfil de ejemplo',
        baseUrl: origin,
        username: 'synthetic',
        password: 'synthetic');
    final state = AppState();
    await tester.runAsync(() => state.addAccount(account));
    final movies = [
      for (var index = 0; index < 24; index++)
        {
          'stream_id': '$index',
          'series_id': '$index',
          'name': _titles[index % _titles.length],
          'stream_icon': '$origin/art/${index % posters.length}.png',
          'cover': '$origin/art/${index % posters.length}.png',
          'category_id': 'one',
          'year': '2026',
          'rating': '8.${index % 9}',
          'added': '${1000 + index}',
          'container_extension': 'mp4',
        }
    ];
    for (final scope in ['live', 'vod', 'series']) {
      state.setAccountCache(
          account,
          '${scope}_cats',
          [
            {'category_id': 'one', 'category_name': 'Aventura'},
            {'category_id': 'two', 'category_name': 'Drama'},
          ],
          scheduleSave: false);
      state.setAccountCache(
          account, scope == 'series' ? scope : '${scope}_streams', movies,
          scheduleSave: false);
    }
    final info = {
      'plot':
          'Una misión inesperada une a dos viajeros que intentan regresar a casa. '
              'Una historia de aventura y nuevos comienzos. Datos de ejemplo.',
      'cover': '$origin/art/0.png',
      'cover_big': '$origin/art/0.png',
      'movie_image': '$origin/art/0.png',
      'backdrop_path': ['$origin/art/1.png'],
      'releasedate': '2026-08-20',
      'releaseDate': '2026-08-20',
      'rating': '8.4',
      'duration': '1h48min',
      'genre': 'Aventura · Ciencia ficción',
      'cast': 'Reparto de ejemplo',
      'director': 'Dirección de ejemplo'
    };
    state.setAccountCache(
        account,
        'vod_info_0',
        [
          {'info': info}
        ],
        scheduleSave: false);
    state.setAccountCache(
        account,
        'series_info_0',
        [
          {
            'info': info,
            'episodes': {
              for (var season = 1; season <= 2; season++)
                '$season': [
                  for (var episode = 1; episode <= 8; episode++)
                    {
                      'id': '$season$episode',
                      'title': 'Episodio de ejemplo$episode',
                      'episode_num': episode,
                      'container_extension': 'mp4',
                      'season': season,
                      'info': {
                        'movie_image':
                            '$origin/art/${episode % posters.length}.png',
                        'duration': '42min',
                        'plot': 'Un nuevo capítulo de esta historia de ejemplo.'
                      },
                    },
                ],
            }
          }
        ],
        scheduleSave: false);
    await tester.runAsync(() async {
      for (var i = 2; i < 5; i++) {
        await state.toggleWatchLater(WatchLaterItem(
            id: '$i',
            title: _titles[i],
            imageUrl: '$origin/art/$i.png',
            type: i == 2 ? 'series' : 'vod',
            accountKey: account.accountKey,
            addedAt: DateTime.now()));
      }
    });
    final downloads = _PreviewDownloads([
      for (var i = 0; i < 4; i++)
        OfflineDownloadItem(
          key: 'example-$i',
          contentId: '$i',
          type: i == 0 ? 'vod' : 'series',
          title: i == 0 ? _titles[2] : 'Episodio de ejemplo$i',
          imageUrl: '$origin/art/$i.png',
          parentImageUrl: '$origin/art/0.png',
          sourceUrl: 'https://synthetic.invalid/media',
          localPath: '',
          accountKey: account.accountKey,
          parentId: i == 0 ? null : 'example-series',
          parentTitle: i == 0 ? null : _titles.first,
          seasonTitle: i <= 2 ? 'Temporada1' : 'Temporada2',
          seasonNumber: i <= 2 ? 1 : 2,
          episodeNumber: i,
          status: i == 0 ? 'paused' : 'downloading',
          bytesReceived: (i + 1) * 16000000,
          totalBytes: 100000000,
          queueOrder: i + 1,
          createdAt: DateTime(2026),
          updatedAt: DateTime(2026),
        ),
    ]);
    final scenes = <(String, Widget)>[
      ('home', DashboardScreen(account: account, state: state)),
      ('live', LiveTab(account: account, state: state)),
      ('movies', VodTab(account: account, state: state)),
      ('series', SeriesTab(account: account, state: state)),
      (
        'movie_detail',
        VodDetailScreen(
            item: movies.first, api: ApiService(account), appState: state)
      ),
      (
        'series_detail',
        SeriesDetailScreen(
            api: ApiService(account),
            appState: state,
            seriesId: '0',
            title: _titles.first,
            coverUrl: '$origin/art/0.png')
      ),
      ('profiles', const AccountSelectionScreen()),
      ('login', const LoginScreen()),
      ('settings', SettingsScreen(state: state)),
      (
        'downloads',
        OfflineDownloadsScreen(appState: state, downloads: downloads)
      ),
      (
        'profile_editor',
        Scaffold(
            body: Center(
                child: AccountEditorDialog(
                    initialAccount: account, onSave: (_) async {})))
      ),
    ];
    for (final scene in scenes) {
      await tester.binding.setSurfaceSize(const Size(390, 844));
      final key = GlobalKey();
      await tester.pumpWidget(ChangeNotifierProvider<AppState>.value(
          value: state,
          child: MaterialApp(
              theme: AppTheme.dark,
              builder: (context, child) => RepaintBoundary(
                  key: key,
                  child: MediaQuery(
                      data: MediaQuery.of(context).copyWith(
                          padding: const EdgeInsets.only(top: 26, bottom: 20),
                          viewPadding:
                              const EdgeInsets.only(top: 26, bottom: 20)),
                      child: Stack(children: [
                        child!,
                        const Positioned(
                            top: 5,
                            left: 0,
                            right: 0,
                            child: Text('VISTA DE DISEÑO · DATOS DE EJEMPLO',
                                textAlign: TextAlign.center,
                                style: TextStyle(
                                    fontFamily: 'Roboto',
                                    fontSize: 9,
                                    color: AppColors.accent)))
                      ]))),
              home: KeyedSubtree(key: ValueKey(scene.$1), child: scene.$2))));
      for (var wait = 0; wait < 20; wait++) {
        await tester.runAsync(
            () => Future<void>.delayed(const Duration(milliseconds: 40)));
        await tester.pump(const Duration(milliseconds: 60));
      }
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull, reason: scene.$1);
      await _save(tester, key, '${scene.$1}_390');
      if (scene.$1 == 'home') {
        await tester.runAsync(() => state.addToHistory(WatchedItem(
            id: '0',
            title: _titles.first,
            imageUrl: '$origin/art/0.png',
            streamUrl: '',
            type: 'vod',
            watchedAt: DateTime.now(),
            progressSeconds: 1800,
            durationSeconds: 6000,
            accountKey: account.accountKey)));
        for (var wait = 0; wait < 16; wait++) {
          await tester.runAsync(
              () => Future<void>.delayed(const Duration(milliseconds: 40)));
          await tester.pump(const Duration(milliseconds: 60));
        }
        await tester.pumpAndSettle();
        await _save(tester, key, 'home_history_390');
      }
    }
    await tester.pumpWidget(const SizedBox());
    state.dispose();
    downloads.dispose();
    await tester.runAsync(() async {
      NexoImageCacheManager.visibleArtwork.dispose();
      await NexoImageCacheManager.instance.dispose();
    });
    await tester.runAsync(() => server.close(force: true));
    // Drain the local HTTP client's15-second keep-alive timers on the fake clock.
    await tester.pump(const Duration(seconds: 16));
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        const MethodChannel('plugins.flutter.io/path_provider'), null);
    DeviceMode.setUiMode(DeviceUiMode.auto);
    await tester.binding.setSurfaceSize(null);
  });
}
