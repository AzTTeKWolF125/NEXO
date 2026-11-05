import 'dart:async';
import 'dart:developer' as developer;
import 'dart:ui';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import 'package:media_kit/media_kit.dart';
import 'config/device_mode.dart';
import 'config/platform_ui.dart';
import 'services/offline_download_service.dart';
import 'services/content_refresh_service.dart';
import 'services/image_cache_manager.dart';
import 'services/native_continue_watching_service.dart';
import 'services/play_update_service.dart';
import 'services/api_service.dart';
import 'services/android_tv_watch_next_service.dart';
import 'services/continue_watching_launcher.dart';
import 'state/app_state.dart';
import 'theme/app_theme.dart';
import 'screens/home_screen.dart';
import 'screens/login_screen.dart';
import 'screens/dashboard_screen.dart';
import 'screens/local_files_screen.dart';
import 'screens/account_selection_screen.dart';
import 'screens/channels_only_screen.dart';
import 'widgets/app_back_handler.dart';
import 'widgets/desktop_window_controls.dart';
import 'widgets/account_profile.dart';
import 'utils/logger.dart';

const _isIntegrationTest = bool.fromEnvironment('NEXO_INTEGRATION_TEST');

void _traceStartup(String stage) {
  if (kDebugMode) debugPrint('NEXO_STARTUP $stage');
}

Future<void> main() async {
  if (_isIntegrationTest) {
    await _bootstrapApp();
    return;
  }
  await runZonedGuarded(
    _bootstrapApp,
    (error, stack) {
      Logger.error('Uncaught zone error: $error\n$stack');
      developer.log(
        'Uncaught zone error',
        name: 'NexoCrashGuard',
        error: error,
        stackTrace: stack,
      );
    },
  );
}

Future<void> _bootstrapApp() async {
  WidgetsFlutterBinding.ensureInitialized();
  _traceStartup('binding_ready');
  final imageCache = PaintingBinding.instance.imageCache;
  if (!_isIntegrationTest) {
    FlutterError.onError = (details) {
      Logger.error(
        'Flutter framework error: ${details.exception}\n${details.stack}',
      );
      developer.log(
        'Flutter framework error',
        name: 'NexoCrashGuard',
        error: details.exception,
        stackTrace: details.stack,
      );
    };
    PlatformDispatcher.instance.onError = (error, stack) {
      Logger.error('Unhandled async error: $error\n$stack');
      developer.log(
        'Unhandled async error',
        name: 'NexoCrashGuard',
        error: error,
        stackTrace: stack,
      );
      return true;
    };
    ErrorWidget.builder = (details) => const ColoredBox(
          color: AppColors.bg,
          child: Center(
            child: Text(
              'No se pudo mostrar esta pantalla',
              style: TextStyle(color: AppColors.textSecondary),
            ),
          ),
        );
  }

  if (!kIsWeb && defaultTargetPlatform != TargetPlatform.android) {
    MediaKit.ensureInitialized();
  }
  final appState = AppState();
  // TV detection must finish before PlatformUi chooses orientations.
  // Running both concurrently can briefly classify a television as a
  // phone and lock the Flutter activity into portrait.
  await DeviceMode.initHardwareHints();
  _traceStartup('device_hints_ready');
  // The disk cache size depends on the detected hardware. Creating its
  // singleton before this point classified televisions as generic devices.
  unawaited(NexoImageCacheManager.cleanupLegacyCacheOnce());
  await Future.wait([
    PlatformUi.configureAppUi(),
    // Accounts and preferences are enough to draw the first screen. Large
    // catalogs are hydrated just after the first frame instead of keeping
    // Android/Google TV on a black startup window.
    appState.load(loadPersistentCache: false),
  ]);
  _traceStartup('preferences_ready');
  final resourceBudget = DeviceMode.resourceBudget;
  imageCache.maximumSize = resourceBudget.imageMemoryEntries;
  imageCache.maximumSizeBytes = resourceBudget.imageMemoryBytes;
  runApp(
    ChangeNotifierProvider.value(
      value: appState,
      child: NexoApp(appState: appState),
    ),
  );
  _traceStartup('run_app');
  WidgetsBinding.instance.addPostFrameCallback((_) {
    unawaited(
      Future.wait([
        appState.hydratePersistentCache(),
        if (DeviceMode.supportsOfflineDownloads)
          OfflineDownloadService.instance.load(),
      ]),
    );
  });
}

class NexoApp extends StatefulWidget {
  final AppState appState;

  const NexoApp({super.key, required this.appState});

  @override
  State<NexoApp> createState() => _NexoAppState();
}

class _NexoAppState extends State<NexoApp> with WidgetsBindingObserver {
  static const _sessionCheckInterval = Duration(hours: 1);
  final _navigatorKey = GlobalKey<NavigatorState>();
  Timer? _sessionTimer;
  Timer? _contentRefreshTimer;
  Duration? _scheduledContentRefreshInterval;
  bool _returningToRoot = false;
  bool _playUpdateCheckInFlight = false;
  bool _playUpdateChecked = false;
  DateTime? _playUpdateLastCheck;
  int? _playUpdateDismissedVersion;
  bool _playUpdateDialogVisible = false;
  Timer? _playUpdateRetryTimer;
  DateTime? _lastStartupMaintenanceAt;
  bool _watchNextLaunchInFlight = false;
  bool _watchNextLaunchQueued = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    widget.appState.addListener(_handleAppStateChange);
    _sessionTimer = Timer.periodic(_sessionCheckInterval, (_) {
      if (widget.appState.playbackActive) return;
      unawaited(widget.appState.validateActiveAccount());
    });
    _configureContentRefreshTimer();
    unawaited(_runStartupTasks());
    unawaited(_checkForPlayUpdate(const Duration(seconds: 8)));
    WidgetsBinding.instance.addPostFrameCallback((_) {
      unawaited(_consumeWatchNextLaunch(const Duration(milliseconds: 900)));
    });
  }

  @override
  void dispose() {
    widget.appState.removeListener(_handleAppStateChange);
    WidgetsBinding.instance.removeObserver(this);
    _sessionTimer?.cancel();
    _contentRefreshTimer?.cancel();
    _playUpdateRetryTimer?.cancel();
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      unawaited(_runResumeTasks());
      unawaited(_consumeWatchNextLaunch(const Duration(milliseconds: 350)));
      unawaited(_checkForPlayUpdate(const Duration(milliseconds: 1200)));
      _configureContentRefreshTimer();
    } else if (state == AppLifecycleState.paused ||
        state == AppLifecycleState.inactive) {
      if (widget.appState.playbackActive) {
        unawaited(widget.appState.flushPersistentCache());
        return;
      }
      PaintingBinding.instance.imageCache.clearLiveImages();
      unawaited(widget.appState.flushPersistentCache());
    } else if (state == AppLifecycleState.detached) {
      if (widget.appState.playbackActive) {
        unawaited(widget.appState.flushPersistentCache());
        return;
      }
      final imageCache = PaintingBinding.instance.imageCache;
      imageCache.clearLiveImages();
      imageCache.clear();
      unawaited(widget.appState.flushPersistentCache());
    }
  }

  Future<void> _consumeWatchNextLaunch(Duration delay) async {
    if (_watchNextLaunchInFlight) {
      _watchNextLaunchQueued = true;
      return;
    }
    _watchNextLaunchInFlight = true;
    try {
      await Future.delayed(delay);
      if (!mounted) return;
      final request = await AndroidTvWatchNextService.consumeLaunchRequest();
      if (request == null || request.isEmpty) return;

      final accountId = request['account'] ?? '';
      final accountIndex = widget.appState.accounts.indexWhere(
        (account) => account.launcherAccountId == accountId,
      );
      if (accountIndex < 0) return;
      if (accountIndex >= 0 &&
          widget.appState.activeAccount?.launcherAccountId != accountId) {
        await widget.appState.switchAccount(accountIndex);
      }

      final account = widget.appState.activeAccount;
      if (!mounted || account == null) return;
      final id = request['id'] ?? '';
      final type = request['type'] ?? '';
      final item = widget.appState.getContinueWatching(id, type);
      if (item == null) return;
      final navigator = _navigatorKey.currentState;
      if (navigator == null) return;
      final outgoing = <Future<void>>[];
      navigator.popUntil((route) {
        if (route.isFirst) return true;
        if (route is TransitionRoute) {
          outgoing.add(route.completed.then<void>((_) {}));
        }
        return false;
      });
      await Future.wait(outgoing);
      await WidgetsBinding.instance.endOfFrame;
      final context = _navigatorKey.currentContext;
      if (!mounted ||
          context == null ||
          !context.mounted ||
          widget.appState.activeAccount?.launcherAccountId != accountId) {
        return;
      }
      // Navigator.push resolves when the viewer leaves the movie, not when it
      // opens. Holding this flag for that entire time drops later TV launches.
      unawaited(ContinueWatchingLauncher.open(
          context, item: item, api: ApiService(account), appState: widget.appState));
    } finally {
      _watchNextLaunchInFlight = false;
      if (_watchNextLaunchQueued && mounted) {
        _watchNextLaunchQueued = false;
        unawaited(_consumeWatchNextLaunch(Duration.zero));
      }
    }
  }

  @override
  void didHaveMemoryPressure() {
    // The player is native and does not use Flutter's decoded image cache.
    // Releasing posters/logos here is especially important while a 1080p stream
    // is active on 1-2 GB televisions.
    final imageCache = PaintingBinding.instance.imageCache;
    imageCache.clearLiveImages();
    imageCache.clear();
  }

  Future<void> _runStartupTasks() async {
    // Let the first TV frames and focus tree settle before starting network
    // maintenance. Older/low-power TVs are noticeably smoother this way.
    await Future.delayed(const Duration(seconds: 6));
    if (!mounted) return;
    if (widget.appState.playbackActive) return;
    try {
      await widget.appState.validateActiveAccount();
    } catch (_) {
      // La UI y el cache local deben abrir aunque falle la validacion remota.
    }
    await Future.delayed(const Duration(seconds: 4));
    if (!mounted || widget.appState.playbackActive) return;
    await _runStartupMaintenance();
  }

  Future<void> _runResumeTasks() async {
    await NativeContinueWatchingService.syncToState(widget.appState);
    await Future.delayed(const Duration(milliseconds: 800));
    if (!mounted) return;
    if (widget.appState.playbackActive) return;
    try {
      await widget.appState.validateActiveAccount();
    } catch (_) {
      // Reanudar la app no debe cerrarla por un fallo temporal del servidor.
    }
    await _runStartupMaintenance();
  }

  Future<void> _checkForPlayUpdate(Duration delay) async {
    if (_playUpdateChecked || _playUpdateCheckInFlight) return;
    final lastCheck = _playUpdateLastCheck;
    if (lastCheck != null &&
        DateTime.now().difference(lastCheck) < const Duration(hours: 6)) {
      return;
    }
    _playUpdateCheckInFlight = true;
    try {
      if (delay > Duration.zero) await Future.delayed(delay);
      if (!mounted) return;
      if (widget.appState.playbackActive) {
        // No superponer el aviso al reproductor. Reintentar en segundo plano
        // permite que quien entro rapido a un canal reciba el aviso al volver
        // al catalogo, sin tener que cerrar y abrir nuevamente la app.
        _playUpdateRetryTimer?.cancel();
        _playUpdateRetryTimer = Timer(const Duration(seconds: 45), () {
          unawaited(_checkForPlayUpdate(Duration.zero));
        });
        return;
      }
      _playUpdateRetryTimer?.cancel();
      _playUpdateRetryTimer = null;

      final status = await PlayUpdateService.check();
      // Las instalaciones por ADB, APK e Inno no deben mostrar avisos de Play.
      if (!status.installedFromPlay || !status.supported) {
        _playUpdateChecked = true;
        return;
      }
      _playUpdateLastCheck = DateTime.now();
      if (!status.available || _playUpdateDialogVisible || !mounted) return;
      if (status.availableVersionCode != null &&
          status.availableVersionCode == _playUpdateDismissedVersion) {
        return;
      }

      final context = _navigatorKey.currentContext;
      if (context == null || !context.mounted) return;
      _playUpdateDialogVisible = true;
      _playUpdateDismissedVersion = status.availableVersionCode;
      await showDialog<void>(
        context: context,
        barrierDismissible: true,
        builder: (dialogContext) => AlertDialog(
          title: const Text('Actualización disponible'),
          content: const Text(
            'Hay una nueva versión de NEXO disponible en Google Play.',
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(dialogContext).pop(),
              child: const Text('Más tarde'),
            ),
            FilledButton(
              onPressed: () async {
                Navigator.of(dialogContext).pop();
                final started = await PlayUpdateService.startImmediateUpdate();
                if (!started) {
                  await PlayUpdateService.openPlayStore();
                }
              },
              child: const Text('Actualizar'),
            ),
          ],
        ),
      );
    } catch (error, stack) {
      developer.log(
        'No se pudo consultar la actualización de Google Play',
        name: 'NexoUpdate',
        error: error,
        stackTrace: stack,
      );
      _playUpdateRetryTimer?.cancel();
      _playUpdateRetryTimer = Timer(const Duration(minutes: 2), () {
        if (mounted) unawaited(_checkForPlayUpdate(Duration.zero));
      });
    } finally {
      _playUpdateDialogVisible = false;
      _playUpdateCheckInFlight = false;
    }
  }

  void _configureContentRefreshTimer() {
    final interval = widget.appState.autoRefreshInterval;
    if (_scheduledContentRefreshInterval == interval &&
        _contentRefreshTimer?.isActive == true) {
      return;
    }

    _contentRefreshTimer?.cancel();
    _scheduledContentRefreshInterval = interval;
    _contentRefreshTimer = Timer.periodic(interval, (_) {
      unawaited(_runAutoContentRefresh());
    });
  }

  Future<void> _runAutoContentRefresh() async {
    final account = widget.appState.activeAccount;
    if (account == null) return;
    if (widget.appState.playbackActive) return;
    if (!widget.appState.shouldRefreshContent(account)) return;

    try {
      await ContentRefreshService.refreshAll(
        account: account,
        state: widget.appState,
      );
    } catch (_) {
      // El refresco programado no debe interrumpir la reproduccion ni la UI.
    }
  }

  Future<void> _runStartupMaintenance() async {
    final account = widget.appState.activeAccount;
    if (account == null) return;

    try {
      await NativeContinueWatchingService.syncToState(widget.appState);

      final hasMemoryContent = widget.appState.getAccountCache(
                account,
                'live_streams',
                allowExpired: true,
              ) !=
              null ||
          widget.appState.getAccountCache(
                account,
                'vod_streams',
                allowExpired: true,
              ) !=
              null ||
          widget.appState.getAccountCache(
                account,
                'series',
                allowExpired: true,
              ) !=
              null;

      final now = DateTime.now();
      final ranRecently = _lastStartupMaintenanceAt != null &&
          now.difference(_lastStartupMaintenanceAt!) <
              const Duration(minutes: 10);
      if (!hasMemoryContent && !ranRecently) {
        _lastStartupMaintenanceAt = now;
        await ContentRefreshService.refreshAll(
          account: account,
          state: widget.appState,
        );
      }
    } catch (_) {
      // El mantenimiento automatico nunca debe bloquear el arranque.
    }
  }

  void _handleAppStateChange() {
    _configureContentRefreshTimer();

    if (_returningToRoot ||
        (widget.appState.activeAccount != null &&
            widget.appState.activeSessionAuthorized)) {
      return;
    }

    _returningToRoot = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      final nav = _navigatorKey.currentState;
      if (nav != null) {
        nav.popUntil((route) => route.isFirst);
      }
      _returningToRoot = false;
    });
  }

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      navigatorKey: _navigatorKey,
      title: 'NEXO',
      debugShowCheckedModeBanner: false,
      theme: AppTheme.dark,
      builder: (context, child) => DesktopWindowControls(
        child: AppBackHandler(
          navigatorKey: _navigatorKey,
          child: Consumer<AppState>(
              child: child,
              builder: (context, state, navigation) => AccountExpiryFrame(
                  account: state.activeAccount,
                  playbackActive: state.playbackActive,
                  child: navigation ?? const SizedBox.shrink())),
        ),
      ),
      home: Consumer<AppState>(
        builder: (context, state, __) {
          if (state.activeAccount == null || !state.activeSessionAuthorized) {
            if (state.accounts.isNotEmpty) {
              return const AccountSelectionScreen();
            }
            return const LoginScreen();
          }

          if (state.activeAccount!.isLocal) {
            return LocalFilesScreen(appState: state);
          }

          if (state.activeAccount!.channelsOnly) {
            return ChannelsOnlyScreen(
              account: state.activeAccount!,
              state: state,
            );
          }

          if (!PlatformUi.isDesktop && DeviceMode.isTv(context)) {
            return const HomeScreen();
          }

          return DashboardScreen(account: state.activeAccount!, state: state);
        },
      ),
    );
  }
}
