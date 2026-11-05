// Production Flutter widgets with synthetic data and an inert native transport.
// Visual references only: no device, decoder, provider account or media request.
import 'dart:async';
import 'dart:io';
import 'dart:ui' as ui;
import 'package:nexo_player/config/device_mode.dart';
import 'package:nexo_player/models/models.dart';
import 'package:nexo_player/screens/home_screen.dart';
import 'package:nexo_player/screens/login_screen.dart';
import 'package:nexo_player/screens/player_screen_native.dart';
import 'package:nexo_player/screens/series_detail_screen.dart';
import 'package:nexo_player/services/api_service.dart';
import 'package:nexo_player/services/player_manager.dart';
import 'package:nexo_player/state/app_state.dart';
import 'package:nexo_player/theme/app_theme.dart';
import 'package:nexo_player/widgets/tv_keyboard_dialog.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

const _account = Account(name: 'Perfil de ejemplo', baseUrl: 'https://synthetic.invalid', username: 'synthetic', password: 'synthetic');

Future<void> _fonts(WidgetTester tester) => tester.runAsync(() async {
  final sdk = Platform.environment['FLUTTER_ROOT']!;
  final font = FontLoader('Roboto');
  // Widget tests default unqualified RichText runs to Ahem. Android uses Roboto;
  // remap only that test fallback so the production spans remain unmodified.
  final androidFallback = FontLoader('Ahem');
  for (final weight in ['regular', 'bold']) {
    final bytes = await File('$sdk/bin/cache/artifacts/material_fonts/roboto-$weight.ttf').readAsBytes();
    font.addFont(Future.value(ByteData.sublistView(bytes)));
    androidFallback.addFont(Future.value(ByteData.sublistView(bytes)));
  }
  await font.load();
  await androidFallback.load();
  final icons = await File('$sdk/bin/cache/artifacts/material_fonts/materialicons-regular.otf').readAsBytes();
  await (FontLoader('MaterialIcons')..addFont(Future.value(ByteData.sublistView(icons)))).load();
});

Future<void> _save(WidgetTester tester, GlobalKey key, String name) => tester.runAsync(() async {
  final boundary = key.currentContext!.findRenderObject()! as RenderRepaintBoundary;
  final image = await boundary.toImage(pixelRatio: 1);
  final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
  final directory = await Directory('tv-client/artifacts').create(recursive: true);
  await File('${directory.path}/android-reference-$name.png').writeAsBytes(bytes!.buffer.asUint8List());
  image.dispose();
});

Widget _app(GlobalKey key, Widget child, {AppState? state}) {
  final theme = AppTheme.dark;
  Widget app = MaterialApp(theme: theme.copyWith(textTheme: theme.textTheme.apply(fontFamily: 'Roboto'), appBarTheme: theme.appBarTheme.copyWith(titleTextStyle: theme.appBarTheme.titleTextStyle?.copyWith(fontFamily: 'Roboto'))), builder: (_, child) => RepaintBoundary(key: key, child: child!), home: child);
  if (state != null) app = ChangeNotifierProvider<AppState>.value(value: state, child: app);
  return app;
}

class _VisualPlayer implements PlayerManager {
  final positions = StreamController<Duration>.broadcast();
  final durations = StreamController<Duration>.broadcast();
  @override bool get hasMediaKitPlayer => false;
  @override PlaybackEngineState get engineState => const PlaybackEngineState(activeEngine: PlaybackEngineKind.nativeExo, preferredEngine: PlaybackEngineKind.nativeExo);
  @override Stream<PlaybackEngineState> get engineStateStream => const Stream.empty();
  @override Stream<bool> get playingStream => const Stream.empty();
  @override Stream<bool> get bufferingStream => const Stream.empty();
  @override Stream<String?> get errorStream => const Stream.empty();
  @override Stream<Duration> get positionStream => positions.stream;
  @override Stream<Duration> get durationStream => durations.stream;
  @override Stream<bool> get completedStream => const Stream.empty();
  @override Stream<String> get subtitleStream => const Stream.empty();
  @override Future<void> ensureInitialized({required bool isAndroidRuntime, required bool isFireOs, required bool isAndroidTvLike, required bool isLinuxRuntime, required bool isLive}) async {}
  @override Future<String> getDecoderMode() async => 'auto';
  @override Future<String> getLiveStreamFormat() async => 'auto';
  @override Future<void> setResizeMode(String mode) async {}
  @override Future<void> stop() async {}
  @override Future<void> play() async {}
  @override Future<void> pause() async {}
  @override Future<void> seek(Duration position) async {}
  @override dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues({});
    DeviceMode.setUiMode(DeviceUiMode.tv);
    final messenger = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(SystemChannels.platform_views, (_) async => null);
    messenger.setMockMessageHandler('dev.flutter.pigeon.wakelock_plus_platform_interface.WakelockPlusApi.toggle', (_) async => const StandardMessageCodec().encodeMessage([null]));
  });
  tearDown(() { DeviceMode.setUiMode(DeviceUiMode.auto); });

  testWidgets('Android TV reference login production widgets', (tester) async {
    await tester.binding.setSurfaceSize(const Size(1280, 720)); await _fonts(tester);
    final state = AppState(); final key = GlobalKey();
    await tester.pumpWidget(_app(key, const LoginScreen(), state: state)); await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    await _save(tester, key, 'login-chooser-1280');
    await tester.tap(find.text('Xtream Codes').first); await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    await _save(tester, key, 'login-xtream-1280');
    await tester.pumpWidget(const SizedBox()); state.dispose(); await tester.binding.setSurfaceSize(null);
  }, variant: TargetPlatformVariant.only(TargetPlatform.android));

  testWidgets('Android TV reference live catalog production shell', (tester) async {
    await tester.binding.setSurfaceSize(const Size(1280, 720)); await _fonts(tester);
    final state = AppState(); await tester.runAsync(() => state.addAccount(_account));
    for (final kind in ['live', 'vod', 'series']) {
      state.setAccountCache(_account, '${kind}_cats', [{'category_id': '1', 'category_name': 'Aventura'}, {'category_id': '2', 'category_name': 'Drama'}], scheduleSave: false);
      state.setAccountCache(_account, kind == 'series' ? 'series' : '${kind}_streams', [for (var i = 0; i < 36; i++) {'stream_id': '$i', 'series_id': '$i', 'name': 'Canal de ejemplo ${i + 1}', 'stream_icon': '', 'cover': '', 'category_id': i.isEven ? '1' : '2', 'num': '${i+1}'}], scheduleSave: false);
    }
    final key = GlobalKey();
    await tester.pumpWidget(_app(key, const HomeScreen(), state: state)); await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('tv-home-section-live'))); await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    await _save(tester, key, 'live-1280');
    await tester.pumpWidget(const SizedBox()); state.dispose(); await tester.binding.setSurfaceSize(null);
  }, variant: TargetPlatformVariant.only(TargetPlatform.android));

  testWidgets('Android TV reference series detail production widgets', (tester) async {
    await tester.binding.setSurfaceSize(const Size(1280, 720)); await _fonts(tester);
    final state = AppState(); await tester.runAsync(() => state.addAccount(_account));
    state.setAccountCache(_account, 'series_info_reference', [{
      'info': {'plot': 'Una historia de ejemplo para comprobar la presentación de la ficha, sus controles y sus episodios.', 'rating': '8.6', 'genre': 'Aventura, Ciencia ficción', 'releaseDate': '2026-01-01', 'director': 'Dirección de ejemplo', 'cast': 'Reparto de ejemplo'},
      'episodes': {'1': [for (var i=1;i<=4;i++) {'id': '$i', 'episode_num': i, 'title': 'Episodio de ejemplo $i', 'container_extension': 'mp4', 'info': {'plot': 'Sinopsis de ejemplo para el episodio $i.', 'duration': '00:42:00'}}], '2': []},
    }], scheduleSave: false);
    final key = GlobalKey();
    await tester.pumpWidget(_app(key, SeriesDetailScreen(api: ApiService(_account), appState: state, seriesId: 'reference', title: 'Un nuevo horizonte', coverUrl: '', onSearch: () {}), state: state)); await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    await _save(tester, key, 'series-detail-1280');
    await tester.pumpWidget(const SizedBox()); state.dispose(); await tester.binding.setSurfaceSize(null);
  }, variant: TargetPlatformVariant.only(TargetPlatform.android));

  testWidgets('Android TV reference profile editor production widgets', (tester) async {
    await tester.binding.setSurfaceSize(const Size(1280, 720)); await _fonts(tester);
    final state = AppState(); await tester.runAsync(() => state.addAccount(_account));
    for (final kind in ['live', 'vod', 'series']) {
      state.setAccountCache(_account, '${kind}_cats', [{'category_id': '1', 'category_name': 'Aventura'}], scheduleSave: false);
      state.setAccountCache(_account, kind == 'series' ? 'series' : '${kind}_streams', <Map<String, dynamic>>[], scheduleSave: false);
    }
    final key = GlobalKey();
    await tester.pumpWidget(_app(key, const HomeScreen(), state: state)); await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Editar perfil: Perfil de ejemplo')); await tester.pumpAndSettle();
    expect(find.text('Editar perfil'), findsOneWidget);
    expect(tester.takeException(), isNull);
    await _save(tester, key, 'profile-editor-1280');
    await tester.pumpWidget(const SizedBox()); state.dispose(); await tester.binding.setSurfaceSize(null);
  }, variant: TargetPlatformVariant.only(TargetPlatform.android));

  for (final type in [TvKeyboardType.url, TvKeyboardType.password, TvKeyboardType.search]) {
    testWidgets('Android TV reference keyboard ${type.name} production overlay', (tester) async {
      tester.view.devicePixelRatio = 1;
      tester.view.physicalSize = const Size(1280, 720);
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      await tester.binding.setSurfaceSize(const Size(1280, 720)); await _fonts(tester);
      final state = AppState(); final key = GlobalKey();
      await tester.pumpWidget(_app(key, const LoginScreen(), state: state)); await tester.pumpAndSettle();
      await tester.tap(find.text('Xtream Codes').first); await tester.pumpAndSettle();
      unawaited(showTvRemoteKeyboard(tester.element(find.byType(LoginScreen)),
          title: type == TvKeyboardType.url ? 'Servidor' : type == TvKeyboardType.password ? 'Contraseña' : 'Buscar películas',
          initialValue: type == TvKeyboardType.url ? 'http://192.0.2.10:8080' : type == TvKeyboardType.password ? 'ClaveDeEjemplo!' : 'horizonte',
          keyboardType: type, obscureText: type == TvKeyboardType.password, nextAction: false));
      await tester.pumpAndSettle(); expect(tester.takeException(), isNull);
      await _save(tester, key, 'keyboard-${type.name}-1280');
      await tester.pumpWidget(const SizedBox()); state.dispose(); await tester.binding.setSurfaceSize(null);
    }, variant: TargetPlatformVariant.only(TargetPlatform.android));
  }

  for (final live in [true, false]) {
    testWidgets('Android TV reference player ${live ? 'live' : 'vod'} real controls, simulated native surface', (tester) async {
      await tester.binding.setSurfaceSize(const Size(1280, 720)); await _fonts(tester);
      final manager = _VisualPlayer(); final key = GlobalKey();
      final playlist = [for (var i=0;i<3;i++) {'id': '$i', 'title': live ? 'Canal de ejemplo ${i+1}' : 'Un nuevo horizonte', 'url': 'https://synthetic.invalid/reference/$i.mp4', 'num': '${i+1}', 'imageUrl': ''}];
      await tester.pumpWidget(_app(key, PlayerScreenNative(title: playlist.first['title']!, primaryUrl: playlist.first['url']!, isLive: live, playlist: playlist, playerManager: manager, reachabilityProbe: () async => true, reuseCurrentPlayback: true)));
      for(var i=0;i<8;i++) { await tester.pump(const Duration(milliseconds: 30)); }
      expect(manager.positions.hasListener, isTrue, reason: 'The production player must finish initialization before taking a reference.');
      if (!live) { manager.durations.add(const Duration(minutes: 108)); manager.positions.add(const Duration(minutes: 34, seconds: 16)); await tester.pump(); }
      await tester.pump(const Duration(milliseconds: 100));
      expect(tester.takeException(), isNull);
      await _save(tester, key, 'player-${live ? 'live' : 'vod'}-1280');
      await tester.pumpWidget(const SizedBox()); await tester.pump(); await manager.positions.close(); await manager.durations.close(); await tester.binding.setSurfaceSize(null);
    }, variant: TargetPlatformVariant.only(TargetPlatform.android));
  }
}
