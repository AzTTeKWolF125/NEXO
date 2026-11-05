// QA ENTRYPOINT ONLY. Never pass this target to the production installer.
// ignore_for_file: invalid_use_of_visible_for_testing_member, depend_on_referenced_packages
import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:media_kit/media_kit.dart';
import 'package:path_provider_platform_interface/path_provider_platform_interface.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:nexo_player/config/device_mode.dart';
import 'package:nexo_player/models/models.dart';
import 'package:nexo_player/screens/dashboard_screen.dart';
import 'package:nexo_player/state/app_state.dart';
import 'package:nexo_player/theme/app_theme.dart';
import 'package:nexo_player/widgets/app_back_handler.dart';
import 'package:nexo_player/widgets/desktop_window_controls.dart';
import 'package:nexo_player/widgets/account_profile.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  if (!const bool.fromEnvironment('NEXO_DESKTOP_QA') ||
      !DeviceMode.isDesktopPlatform) {
    throw StateError('Dedicated desktop QA target only');
  }
  SharedPreferences.setMockInitialValues({});
  const fixtureDefine = String.fromEnvironment('NEXO_QA_FIXTURE_DIR');
  const videoDefine = String.fromEnvironment('NEXO_QA_VIDEO_PATH');
  final fixture = Directory(Platform.environment['NEXO_QA_FIXTURE_DIR'] ??
      (fixtureDefine.isEmpty
          ? '${Directory.current.path}/.tmp/desktop_qa'
          : fixtureDefine));
  final video = File(Platform.environment['NEXO_QA_VIDEO_PATH'] ??
      (videoDefine.isEmpty ? '${fixture.path}/synthetic.avi' : videoDefine));
  if (!await video.exists()) {
    throw StateError(
        'Generate the synthetic AVI with tooling/create_desktop_qa_video.py first');
  }
  // Even cache/download/settings paths are isolated from the normal app data.
  final sandbox = await Directory.systemTemp.createTemp('nexo_desktop_qa_');
  PathProviderPlatform.instance = _QaPaths(sandbox.path);
  HttpOverrides.global = _LoopbackOnlyOverrides();
  MediaKit.ensureInitialized();
  DeviceMode.setUiMode(DeviceUiMode.auto);
  final server = await _QaServer.start(fixture, video);
  final state = _QaState(server);
  final navigator = GlobalKey<NavigatorState>();
  runApp(ChangeNotifierProvider<AppState>.value(
      value: state,
      child: MaterialApp(
          navigatorKey: navigator,
          title: 'NEXO QA LOCAL · NO DISTRIBUIR',
          debugShowCheckedModeBanner: false,
          theme: AppTheme.dark,
          builder: (context, child) => DesktopWindowControls(
              child: AppBackHandler(
                  navigatorKey: navigator,
                  child: Column(children: [
                    const Material(
                        color: Color(0xFFFFB020),
                        child: SizedBox(
                            height: 36,
                            child: Center(
                                child: Text(
                                    'QA LOCAL · DATOS SINTÉTICOS · SIN CUENTAS REALES · NO DISTRIBUIR',
                                    style: TextStyle(
                                        color: Colors.black,
                                        fontSize: 12,
                                        fontWeight: FontWeight.w800))))),
                    Expanded(
                        child: Consumer<AppState>(
                            child: child,
                            builder: (context, current, navigation) =>
                                AccountExpiryFrame(
                                    account: current.activeAccount,
                                    playbackActive: current.playbackActive,
                                    child: navigation ?? const SizedBox()))),
                  ]))),
          home: DashboardScreen(account: state.account, state: state))));
}

class _QaState extends AppState {
  final _QaServer server;
  late Account account = Account(
      name: 'QA LOCAL · EJEMPLO',
      baseUrl: server.origin,
      username: 'fixture',
      password: 'fixture',
      expiresAtSeconds: _expiry());
  static int? _expiry() {
    final days =
        int.tryParse(Platform.environment['NEXO_QA_EXPIRY_DAYS'] ?? '') ??
            const int.fromEnvironment('NEXO_QA_EXPIRY_DAYS', defaultValue: 0);
    if (days == 0) return null;
    return DateTime.now().add(Duration(days: days)).millisecondsSinceEpoch ~/
        1000;
  }

  final Map<String, List> memory = {};
  _QaState(this.server) {
    memory.addAll(server.catalogs);
  }
  @override
  List<Account> get accounts => [account];
  @override
  Account get activeAccount => account;
  @override
  bool get activeSessionAuthorized => true;
  @override
  String? get activeSessionMessage => null;
  @override
  Future<bool> validateActiveAccount({bool force = false}) async => true;
  @override
  Future<void> load({bool loadPersistentCache = true}) async {}
  @override
  Future<void> hydratePersistentCache() async {}
  @override
  List? getAccountCache(Account account, String name,
          {bool allowExpired = false}) =>
      memory[name];
  @override
  bool isAccountCacheFresh(Account account, String name) =>
      memory.containsKey(name);
  @override
  void setAccountCache(Account account, String name, List data,
      {bool scheduleSave = true}) {
    memory[name] = data;
    notifyListeners();
  }

  @override
  Future<void> flushPersistentCache() async {}
  // The QA account never reaches SecureAccountStorage or a real account list.
  @override
  Future<void> addAccount(Account account) async {}
  @override
  Future<void> removeAccount(int index) async {}
  @override
  Future<void> switchAccount(int index) async {}
  @override
  Future<void> updateAccount(int index, Account account) async {
    this.account = account;
    notifyListeners();
  }
}

class _QaPaths extends PathProviderPlatform {
  _QaPaths(this.root);
  final String root;
  Future<String> folder(String name) async =>
      (await Directory('$root/$name').create(recursive: true)).path;
  @override
  Future<String?> getTemporaryPath() => folder('tmp');
  @override
  Future<String?> getApplicationSupportPath() => folder('support');
  @override
  Future<String?> getApplicationDocumentsPath() => folder('documents');
  @override
  Future<String?> getApplicationCachePath() => folder('cache');
  @override
  Future<String?> getDownloadsPath() => folder('downloads');
}

class _LoopbackOnlyOverrides extends HttpOverrides {
  @override
  HttpClient createHttpClient(SecurityContext? context) =>
      _LoopbackClient(super.createHttpClient(context));
}

class _LoopbackClient implements HttpClient {
  _LoopbackClient(this.inner);
  final HttpClient inner;
  @override
  Future<HttpClientRequest> openUrl(String method, Uri url) {
    if (!['127.0.0.1', '::1', 'localhost'].contains(url.host)) {
      throw const SocketException('QA fixture blocks all external HTTP');
    }
    return inner.openUrl(method, url);
  }

  @override
  void close({bool force = false}) => inner.close(force: force);
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _QaServer {
  _QaServer(this.http, this.directory, this.video) {
    http.listen(_handle);
  }
  final HttpServer http;
  final Directory directory;
  final File video;
  String get origin => 'http://127.0.0.1:${http.port}';
  static Future<_QaServer> start(Directory directory, File video) async =>
      _QaServer(await HttpServer.bind(InternetAddress.loopbackIPv4, 0),
          directory, video);
  List get categories => [
        {'category_id': '1', 'category_name': 'QA · Aventura'},
        {'category_id': '2', 'category_name': 'QA · Ciencia ficción'}
      ];
  Map<String, List> get catalogs => {
        for (final type in ['live', 'vod', 'series']) ...{
          '${type}_cats': categories,
          type == 'series' ? 'series' : '${type}_streams': [
            for (var index = 1; index <= 24; index++)
              {
                'stream_id': '$index',
                'series_id': '$index',
                'name':
                    '${type == 'series' ? 'Serie' : type == 'live' ? 'Canal' : 'Película'} QA $index · Ejemplo',
                'stream_icon': '$origin/art/poster.png',
                'cover': '$origin/art/poster.png',
                'category_id': index.isEven ? '1' : '2',
                'added': '${1000 - index}',
                'container_extension': 'avi',
                'rating': '8.4',
                'year': '2026',
              }
          ]
        }
      };
  Map get info => {
        'plot':
            'DATOS SINTÉTICOS DE QA LOCAL. Este contenido prueba navegación, foco, metadatos y reproducción sin consultar proveedores.',
        'cover': '$origin/art/poster.png',
        'movie_image': '$origin/art/poster.png',
        'backdrop_path': ['$origin/art/backdrop.png'],
        'genre': 'QA · Ejemplo',
        'rating': '8.4',
        'releasedate': '2026-01-01',
        'releaseDate': '2026-01-01',
        'director': 'Fixture local',
        'cast': 'Datos de ejemplo',
        'duration': '00:00:12'
      };
  Future<void> _handle(HttpRequest request) async {
    try {
      final path = request.uri.path;
      if (path == '/player_api.php') {
        final action = request.uri.queryParameters['action'] ?? 'user_info';
        final Object payload = switch (action) {
          'get_vod_info' => {
              'info': info,
              'movie_data': {'container_extension': 'avi'}
            },
          'get_series_info' => {
              'info': info,
              'episodes': {
                for (var season = 1; season <= 2; season++)
                  '$season': [
                    for (var episode = 1; episode <= 3; episode++)
                      {
                        'id': '${season}0$episode',
                        'title': 'QA · Episodio $episode',
                        'episode_num': episode,
                        'container_extension': 'avi',
                        'info': info,
                      }
                  ]
              }
            },
          'get_live_categories' ||
          'get_vod_categories' ||
          'get_series_categories' =>
            categories,
          'get_live_streams' => catalogs['live_streams']!,
          'get_vod_streams' => catalogs['vod_streams']!,
          'get_series' => catalogs['series']!,
          _ => {
              'user_info': {
                'auth': 1,
                'status': 'Active',
                'max_connections': '3'
              }
            },
        };
        request.response.headers.contentType = ContentType.json;
        request.response.write(jsonEncode(payload));
      } else if (path.startsWith('/art/')) {
        final file = File(
            '${directory.path}/${path.endsWith('backdrop.png') ? 'backdrop.png' : 'poster.png'}');
        request.response.headers.contentType = ContentType('image', 'png');
        await request.response.addStream(file.openRead());
      } else {
        final length = await video.length();
        final range = RegExp(r'bytes=(\d+)-(\d*)')
            .firstMatch(request.headers.value('range') ?? '');
        final start = range == null ? 0 : int.parse(range[1]!);
        final end = range == null || range[2]!.isEmpty
            ? length - 1
            : int.parse(range[2]!).clamp(0, length - 1);
        if (start >= length || start > end) {
          request.response.statusCode = HttpStatus.requestedRangeNotSatisfiable;
        } else {
          request.response.headers.set('accept-ranges', 'bytes');
          request.response.headers.contentType =
              ContentType('video', 'x-msvideo');
          request.response.contentLength = end - start + 1;
          if (range != null) {
            request.response.statusCode = HttpStatus.partialContent;
            request.response.headers
                .set('content-range', 'bytes $start-$end/$length');
          }
          await request.response.addStream(video.openRead(start, end + 1));
        }
      }
      await request.response.close();
    } catch (_) {
      try {
        await request.response.close();
      } catch (_) {/* Canceled media range. */}
    }
  }
}
