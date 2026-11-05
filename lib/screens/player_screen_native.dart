import 'dart:async';
import 'dart:io';
import 'dart:ui';

import 'package:device_info_plus/device_info_plus.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:media_kit_video/media_kit_video.dart';
// ignore: implementation_imports
import 'package:media_kit_video/src/video_controller/android_video_controller/real.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:wakelock_plus/wakelock_plus.dart';
import 'package:flutter/services.dart';

import '../config/device_mode.dart';
import '../config/platform_ui.dart';
import '../services/player_manager.dart';
import '../services/playback_intent_coordinator.dart';
import '../services/playback_failure_disposition.dart';
import '../services/desktop_window_service.dart';
import '../services/android_tv_watch_next_service.dart';
import '../services/picture_in_picture_service.dart';
import '../widgets/app_back_handler.dart';
import '../widgets/common.dart';
import '../widgets/native_player_view.dart';
import '../widgets/player_episode_shelf.dart';
import '../widgets/player_recommendations.dart';
import '../widgets/player_buffering_indicator.dart';
import '../widgets/player_track_sheet.dart';
import '../services/track_options.dart';
import '../services/vod_end_policy.dart';
import '../state/app_state.dart';
import '../models/models.dart';
import '../theme/app_theme.dart';
import '../utils/logger.dart';

class PlayerScreenNative extends StatefulWidget {
  final String title;
  final String primaryUrl;
  final String? fallbackUrl;
  final bool isLive;
  final String? itemId;
  final String? itemType;
  final AppState? appState;
  final List<Map<String, String>>? playlist;
  final int playlistIndex;
  final int resumePositionSeconds;
  final bool reuseCurrentPlayback;
  final bool stopOnDispose;
  @visibleForTesting
  final PlayerManager? playerManager;
  @visibleForTesting
  final Future<bool> Function()? reachabilityProbe;
  final Future<void> Function(Map<String, String> recommendation)?
      onEndRecommendationSelected;

  const PlayerScreenNative({
    super.key,
    required this.title,
    required this.primaryUrl,
    this.fallbackUrl,
    required this.isLive,
    this.itemId,
    this.itemType,
    this.appState,
    this.playlist,
    this.playlistIndex = 0,
    this.resumePositionSeconds = 0,
    this.reuseCurrentPlayback = false,
    this.stopOnDispose = true,
    this.playerManager,
    this.reachabilityProbe,
    this.onEndRecommendationSelected,
  });

  @override
  State<PlayerScreenNative> createState() => _PlayerScreenNativeState();
}

class _PlayerScreenNativeState extends State<PlayerScreenNative>
    with WidgetsBindingObserver {
  static final _playbackOwners = Expando<_PlayerScreenNativeState>();
  PlayerManager get _manager => widget.playerManager ?? PlayerManager.instance;
  bool get _ownsPlayback => identical(_playbackOwners[_manager], this);
  // UI / playback state
  bool _playerReady = false;
  bool _isPlaying = false;
  bool _isBuffering = true;
  bool _hasError = false;
  bool _automaticRecoveryBlocked = false;
  // Si el VOD queda en pausa mas de este tiempo, la conexion HTTP subyacente
  // suele quedar cortada por el servidor/router y con solo "play" el video
  // se traba en vez de reanudar. Se detecta y se recarga la fuente en la
  // misma posicion en lugar de reintentar sobre una conexion muerta.
  static const _stalePauseThreshold = Duration(minutes: 4);
  DateTime? _pausedAt;
  bool _controlsVisible = true;
  bool _waitingForNetworkRestore = false;
  bool _networkProbeInFlight = false;
  bool _transientPanelVisible = false;
  bool _isSeeking = false;
  bool _progressBarFocused = false;
  String? _lastError;
  bool _usesNativeEngine = false;
  String _videoQualityLabel = '';

  Duration _position = Duration.zero;
  Duration _lastKnownVodPosition = Duration.zero;
  int? _lastKnownVodPositionIndex;
  Duration? _terminalResumePosition;
  int? _terminalResumeIndex;
  Duration _duration = Duration.zero;
  bool _hasCurrentPlaybackDuration = false;
  Duration? _pendingResumePosition;
  bool _resumeSeekApplied = false;

  // playlist state
  late List<Map<String, String>> _playlist;
  late int _currentIndex;
  String? _currentPlaybackUrl;
  int _preferredCandidateIndex = 0;
  String _liveStreamFormat = 'auto';
  static final LiveCandidateMemory _liveCandidateMemory = LiveCandidateMemory();
  final PlaybackIntentCoordinator _intents = PlaybackIntentCoordinator();
  late final String _playbackAccountScope;

  String _liveCandidateScope(Map<String, String> item) {
    // Include the provider and URL identity when no AppState account is present.
    // The key stays in process memory; no credentials enter logs/preferences.
    final url = item['url'] ?? '';
    final uri = Uri.tryParse(url);
    final origin =
        uri != null && (uri.scheme == 'http' || uri.scheme == 'https')
            ? uri.origin
            : '';
    return '$_playbackAccountScope|$origin|${item['id'] ?? ''}|$url';
  }

  int _aspectMode = 0;
  bool _episodeShelfVisible = false;
  VideoController? _videoController;
  AndroidVideoController? _androidVideoController;
  VoidCallback? _androidSurfaceListener;
  bool _mediaKitSurfaceReadySeen = false;

  // device hints
  bool _isAndroidRuntime = false;
  bool _isFireOs = false;
  bool _isAndroidTvLike = false;
  bool _isLinuxRuntime = false;

  // subscriptions / timers
  StreamSubscription? _playingSub;
  StreamSubscription? _bufferingSub;
  StreamSubscription? _positionSub;
  StreamSubscription? _durationSub;
  StreamSubscription? _completedSub;
  StreamSubscription? _subtitleSub;
  StreamSubscription? _errorSub;
  StreamSubscription? _engineStateSub;
  Timer? _progressTimer;
  Timer? _channelBannerTimer;
  Timer? _liveWatchdogTimer;
  Timer? _controlsHideTimer;
  Timer? _nextEpisodeTimer;
  Timer? _channelBadgeTimer;
  Timer? _seekCommitTimer;
  Timer? _seekOverlayTimer;
  Duration? _queuedSeekTarget;
  int _queuedSeekSeconds = 0;
  String? _seekOverlayText;
  bool _channelBadgeVisible = false;
  bool _nextEpisodePromptVisible = false;
  String _subtitleText = '';
  double _subtitleScale = 1.0;
  int _nextEpisodeCountdown = 8;
  bool _completionHandled = false;
  bool _preEndRecommendationsShown = false;
  bool _preEndPromptActive = false;
  bool _inPictureInPicture = false;

  final FocusNode _playerFocus = FocusNode(debugLabel: 'player_root');
  final FocusNode _channelsFocus = FocusNode(debugLabel: 'player_channels');
  final FocusNode _episodesFocus = FocusNode(debugLabel: 'player_episodes');
  final FocusNode _subtitlesFocus = FocusNode(debugLabel: 'player_subtitles');
  final FocusNode _audioFocus = FocusNode(debugLabel: 'player_audio');
  final FocusNode _aspectFocus = FocusNode(debugLabel: 'player_aspect');
  final FocusNode _exitFocus = FocusNode(debugLabel: 'player_exit');
  final FocusNode _previousFocus = FocusNode(debugLabel: 'player_previous');
  final FocusNode _rewindFocus = FocusNode(debugLabel: 'player_rewind_10');
  final FocusNode _playPauseFocus = FocusNode(debugLabel: 'player_play_pause');
  final FocusNode _forwardFocus = FocusNode(debugLabel: 'player_forward_30');
  final FocusNode _nextFocus = FocusNode(debugLabel: 'player_next');
  final FocusNode _progressFocus = FocusNode(debugLabel: 'player_progress');
  final FocusNode _nextPromptFocus = FocusNode(
    debugLabel: 'player_next_recommendation',
  );

  // stall detection
  Duration _lastPositionCheck = Duration.zero;
  DateTime? _lastPositionAdvanceAt;
  DateTime? _lastPlaybackStartedAt;
  DateTime? _lastAutoReloadAt;
  DateTime? _lastPlayerBackAt;

  // open guard
  bool _opening = false;
  String? _queuedOpenReason;
  Future<bool>? _replacementClose;

  static const int _maxReconnects = 5;
  static const Duration _liveRetryDelay = Duration(seconds: 3);
  static const Duration _liveStallThreshold = Duration(seconds: 15);
  static const Duration _networkProbeTimeout = Duration(seconds: 2);
  static const Duration _controlsAutoHideDelay = Duration(milliseconds: 3500);
  // Los botones +/-30 actualizan la UI inmediatamente, pero el motor recibe
  // un solo seek cuando el usuario deja de pulsar. Asi no decodifica ni
  // muestra un cuadro intermedio por cada toque de una rafaga.
  static const Duration _buttonSeekCommitDelay = Duration(milliseconds: 650);
  // La barra usa pasos mas finos y acepta KeyRepeatEvent del control. Al
  // soltar se confirma de inmediato; este margen es el respaldo para mandos
  // que no entregan KeyUp de forma fiable.
  static const Duration _progressSeekCommitDelay = Duration(milliseconds: 420);
  static const Duration _progressScrubStep = Duration(seconds: 10);
  int _reconnectAttempts = 0;
  bool _suspendedByLifecycle = false;
  int _lifecycleEpoch = 0;
  int get _channelSwitchEpoch => _intents.epoch;
  static const List<String> _aspectModes = [
    'fit',
    '16_9',
    '4_3',
    'aspect_fill',
    'match_parent',
  ];
  static const List<String> _aspectLabels = [
    'Ajustar',
    '16:9',
    '4:3',
    'Aspect Fill',
    'Llenar',
  ];

  bool get _disableFlutterLiveRecovery => _isAndroidTvLike || _usesNativeEngine;

  VideoControllerConfiguration _videoControllerConfiguration() {
    if (_isAndroidTvLike) {
      return const VideoControllerConfiguration(
        vo: 'gpu',
        hwdec: 'auto-safe',
        enableHardwareAcceleration: true,
        androidAttachSurfaceAfterVideoParameters: true,
      );
    }
    return const VideoControllerConfiguration();
  }

  void _ensureVideoController() {
    if (_videoController != null) return;
    if (!_manager.hasMediaKitPlayer) return;
    final configuration = _videoControllerConfiguration();
    Logger.info(
      'Creating media_kit VideoController '
      'tvLike=$_isAndroidTvLike vo=${configuration.vo ?? "default"} '
      'hwdec=${configuration.hwdec ?? "default"} '
      'hwAccel=${configuration.enableHardwareAcceleration}',
    );
    _videoController = VideoController(
      _manager.player,
      configuration: configuration,
    );
    unawaited(_attachAndroidSurfaceWatchdog());
  }

  Future<void> _attachAndroidSurfaceWatchdog() async {
    if (!_isAndroidTvLike) return;
    final controller = _videoController;
    if (controller == null || _androidVideoController != null) return;

    try {
      final platform = await controller.platform.future;
      if (!mounted || !_ownsPlayback || controller != _videoController) return;
      if (platform is! AndroidVideoController) return;

      void handleWidChange() {
        final wid = platform.wid.value ?? 0;
        if (wid != 0) {
          _mediaKitSurfaceReadySeen = true;
          return;
        }
        if (!_mediaKitSurfaceReadySeen) return;

        final engineState = _manager.engineState;
        if (!widget.isLive ||
            _opening ||
            _usesNativeEngine ||
            engineState.activeEngine != PlaybackEngineKind.mediaKit ||
            engineState.switchInProgress) {
          return;
        }

        Logger.warn(
          'media_kit surface cleanup detectado -> recuperando video output',
        );
        unawaited(
          _manager.recoverMediaKitVideoOutput(
            reasonCode: 'surface_cleanup',
            message: 'Se perdio la superficie de video durante la reproduccion',
            preferHwdecMode: 'no',
            diagnostics: {'wid': wid, 'engine': engineState.activeEngine.id},
          ),
        );
      }

      _androidVideoController = platform;
      _androidSurfaceListener = handleWidChange;
      platform.wid.addListener(handleWidChange);
      handleWidChange();
    } catch (e) {
      Logger.warn('attachAndroidSurfaceWatchdog failed: $e');
    }
  }

  Map<String, String> get _playbackHeaders {
    if (widget.isLive) {
      return const <String, String>{};
    }

    final headers = <String, String>{
      'Accept': '*/*',
      'Connection': 'keep-alive',
      'User-Agent':
          _headerValue(const ['userAgent', 'user_agent', 'ua']) ?? 'NEXO',
    };

    final referer = _resolvePlaybackReferer();
    if (referer != null) {
      headers['Referer'] = referer;
      final origin = _originFromUrl(referer);
      if (origin != null) {
        headers['Origin'] = origin;
      }
    }

    return headers;
  }

  Map<String, String>? _headersForCandidates(List<String> candidates) {
    if (candidates.any(_isLocalMediaUri)) return null;
    return _playbackHeaders;
  }

  bool _isLocalMediaUri(String raw) {
    final scheme = Uri.tryParse(raw.trim())?.scheme.toLowerCase();
    return scheme == 'content' || scheme == 'file';
  }

  @override
  void initState() {
    super.initState();
    _playbackOwners[_manager]?._relinquishPlayback();
    _playbackOwners[_manager] = this;
    AppBackHandler.registerRouteInterceptor(this, _handleGlobalBack);
    WidgetsBinding.instance.addObserver(this);
    PictureInPictureService.attach(_handlePictureInPictureChanged);

    _currentIndex = widget.playlistIndex;
    _playlist = widget.playlist ??
        [
          {
            'id': widget.itemId ?? '',
            'title': widget.title,
            'url': widget.primaryUrl,
            'fallbackUrl': widget.fallbackUrl ?? '',
          },
        ];
    _playbackAccountScope = widget.appState?.activeContinueAccountKey ??
        'source:${widget.primaryUrl}';
    if (widget.isLive) {
      _preferredCandidateIndex = _liveCandidateMemory.preferredIndex(
        _liveCandidateScope(_currentMeta),
        _currentCandidates,
      );
    }
    unawaited(_loadSubtitlePreferences());
    if (!widget.isLive) {
      final resume = _optimisticResumeForCurrentItem();
      final saved = _savedCurrentItem();
      _position = resume;
      _duration = Duration(seconds: saved?.durationSeconds ?? 0);
      if (resume > Duration.zero) {
        _pendingResumePosition = resume;
      }
    }

    unawaited(WakelockPlus.enable());
    unawaited(_init());

    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || !_ownsPlayback) return;
      _playerFocus.requestFocus();
      _showControls(focusFirst: !widget.isLive);
    });
  }

  Future<void> _init() async {
    try {
      await _initializePlayer();
    } catch (error, stack) {
      Logger.error('Player initialization failed: $error\n$stack');
      if (!mounted || !_ownsPlayback) return;
      setState(() {
        _hasError = true;
        _isBuffering = false;
        _lastError = 'No se pudo iniciar el reproductor. Intenta recargar.';
      });
    }
  }

  Future<void> _initializePlayer() async {
    try {
      await PlatformUi.enterVideoUi();
    } catch (_) {}
    if (!mounted || !_ownsPlayback) return;
    widget.appState?.setPlaybackActive(true);
    unawaited(PictureInPictureService.setPlaybackActive(true));

    _isAndroidRuntime = !kIsWeb && Platform.isAndroid;
    _isLinuxRuntime = !kIsWeb && Platform.isLinux;

    if (_isAndroidRuntime) {
      try {
        final info = await DeviceInfoPlugin().androidInfo;
        if (!mounted || !_ownsPlayback) return;
        final manufacturer = info.manufacturer.toLowerCase();
        final model = info.model.toLowerCase();
        final features =
            info.systemFeatures.map((f) => f.toLowerCase()).toSet();

        _isFireOs = manufacturer.contains('amazon');
        _isAndroidTvLike = _isFireOs ||
            features.contains('android.software.leanback') ||
            features.contains('android.hardware.type.television') ||
            model.startsWith('aft') ||
            (manufacturer.contains('amazon') && model.contains('fire'));
      } catch (_) {
        _isFireOs = false;
        _isAndroidTvLike = false;
      }
    }

    if (_isAndroidTvLike || DeviceMode.isLowResourceDevice) {
      // The catalog remains on the navigation stack while the player is open.
      // Release only live references. Clearing the whole decoded LRU here made
      // every poster/logo decode again when leaving the player, which is the
      // visible delay that did not occur in the native reference apps. Android
      // still invokes didHaveMemoryPressure if the decoder really needs RAM.
      PaintingBinding.instance.imageCache.clearLiveImages();
    }

    await _manager.ensureInitialized(
      isAndroidRuntime: _isAndroidRuntime,
      isFireOs: _isFireOs,
      isAndroidTvLike: _isAndroidTvLike,
      isLinuxRuntime: _isLinuxRuntime,
      isLive: widget.isLive,
    );
    if (!mounted || !_ownsPlayback) return;
    final initialEngineState = _manager.engineState;
    _usesNativeEngine =
        initialEngineState.activeEngine == PlaybackEngineKind.nativeExo ||
            initialEngineState.preferredEngine == PlaybackEngineKind.nativeExo;
    _ensureVideoController();
    await _manager.getDecoderMode();
    if (!mounted || !_ownsPlayback) return;
    _liveStreamFormat = await _manager.getLiveStreamFormat();
    if (!mounted || !_ownsPlayback) return;
    if (widget.isLive) {
      _preferredCandidateIndex = _liveCandidateMemory.preferredIndex(
        _liveCandidateScope(_currentMeta),
        _currentCandidates,
      );
    }
    await _manager.setResizeMode(_aspectModes[_aspectMode]);
    if (!mounted || !_ownsPlayback) return;

    setState(() => _playerReady = true);

    _setupListeners();
    // PlatformView/SurfaceView is asynchronous. Let Flutter submit the frame
    // that contains NativePlayerView before requesting the stream. Android's
    // engine still guards surfaceCreated, so this removes startup latency
    // without relying on an arbitrary retry.
    await WidgetsBinding.instance.endOfFrame;
    if (!mounted || !_ownsPlayback) return;
    if (widget.reuseCurrentPlayback) {
      _adoptCurrentPlayback();
    } else {
      _requestOpenCurrentItem(reason: 'init');
    }
  }

  void _adoptCurrentPlayback() {
    final now = DateTime.now();
    _lastPositionAdvanceAt = now;
    _lastPlaybackStartedAt = now;
    final candidates = _currentCandidates;
    _currentPlaybackUrl =
        candidates.isNotEmpty ? candidates.first : widget.primaryUrl;
    setState(() {
      _hasError = false;
      _isBuffering = false;
      _isPlaying = true;
      _lastError = null;
    });

    if (widget.appState != null && widget.isLive && _currentItemId.isNotEmpty) {
      unawaited(
        widget.appState!.addToHistory(
          WatchedItem(
            id: _currentItemId,
            title: _currentMeta['title'] ?? widget.title,
            imageUrl: _currentMeta['imageUrl'] ?? '',
            streamUrl: _currentPlaybackUrl ?? widget.primaryUrl,
            type: 'live',
            watchedAt: DateTime.now(),
          ),
        ),
      );
    }
  }

  void _setupListeners() {
    _playingSub?.cancel();
    _bufferingSub?.cancel();
    _positionSub?.cancel();
    _durationSub?.cancel();
    _completedSub?.cancel();
    _subtitleSub?.cancel();
    _errorSub?.cancel();
    _engineStateSub?.cancel();

    _engineStateSub = _manager.engineStateStream.listen((state) {
      if (!mounted || !_ownsPlayback) return;
      _ensureVideoController();
      if (state.switchInProgress ||
          state.activeEngine != PlaybackEngineKind.mediaKit) {
        _mediaKitSurfaceReadySeen = false;
      }
      final visibleReason = _visibleEngineReason(state);
      final diagnostics = state.diagnostics;
      final width = (diagnostics?['videoWidth'] as num?)?.toInt() ?? 0;
      final height = (diagnostics?['videoHeight'] as num?)?.toInt() ?? 0;
      final decoder = diagnostics?['decoder']?.toString() ?? '';
      setState(() {
        _usesNativeEngine =
            state.activeEngine == PlaybackEngineKind.nativeExo ||
                (state.activeEngine == PlaybackEngineKind.none &&
                    state.preferredEngine == PlaybackEngineKind.nativeExo);
        if (state.switchInProgress) {
          _lastError = visibleReason;
        } else if (!state.switchInProgress && !_isBuffering && !_hasError) {
          _lastError = null;
        }
        if (width > 0 && height > 0) {
          final decoderLabel = switch (decoder) {
            'software' => 'SW',
            'mediacodec' || 'mediacodec_media3' => 'HW',
            _ => '',
          };
          final qualityLabel = _qualityLabelForResolution(width, height);
          _videoQualityLabel =
              '$qualityLabel${decoderLabel.isEmpty ? '' : ' · $decoderLabel'}';
        }
      });
    });

    _playingSub = _manager.playingStream.listen((v) {
      if (!mounted || !_ownsPlayback || _automaticRecoveryBlocked) return;
      setState(() {
        _isPlaying = v;
        if (v && widget.isLive) {
          _waitingForNetworkRestore = false;
          _hasError = false;
          _lastError = null;
        }
      });
      if (v && widget.isLive) {
        _lastPlaybackStartedAt = DateTime.now();
        _intents.cancelRetry();
      }
    });

    _bufferingSub = _manager.bufferingStream.listen((v) {
      if (!mounted || !_ownsPlayback || _automaticRecoveryBlocked) return;
      // OJO: aqui NO se resetea _reconnectAttempts. Cada stop/teardown del
      // propio ciclo de reintento emite buffering=false, y resetear el
      // contador con ese evento volvia el reintento INFINITO. Tampoco una
      // apertura que reproduce unos cuadros repone el cupo: solo una nueva
      // intención del usuario (canal o Recargar) reinicia sus reintentos.
      setState(() {
        _isBuffering = v;
        if (!v && widget.isLive && _isPlaying) {
          _waitingForNetworkRestore = false;
          _hasError = false;
          _lastError = null;
        }
      });
    });

    _positionSub = _manager.positionStream.listen((v) {
      if (!mounted || !_ownsPlayback) return;
      if (!widget.isLive && _automaticRecoveryBlocked) return;
      if (!widget.isLive && _opening) return;
      if (!widget.isLive && v > Duration.zero) {
        _lastKnownVodPosition = v;
        _lastKnownVodPositionIndex = _currentIndex;
      }
      final pendingResume = _pendingResumePosition;
      if (!widget.isLive &&
          pendingResume != null &&
          !_resumeSeekApplied &&
          v + const Duration(seconds: 3) < pendingResume) {
        return;
      }
      if (!widget.isLive && pendingResume != null && !_resumeSeekApplied) {
        _resumeSeekApplied = true;
        _pendingResumePosition = null;
      }
      final now = DateTime.now();

      if (v > _lastPositionCheck) {
        _lastPositionAdvanceAt = now;
      }

      final lastAdvanceAt = _lastPositionAdvanceAt ?? now;
      final stalledFor = now.difference(lastAdvanceAt);
      final playbackAge = _lastPlaybackStartedAt == null
          ? Duration.zero
          : now.difference(_lastPlaybackStartedAt!);
      final reloadCooldown = _lastAutoReloadAt == null
          ? const Duration(days: 1)
          : now.difference(_lastAutoReloadAt!);

      if (widget.isLive &&
          !_disableFlutterLiveRecovery &&
          _isBuffering &&
          !_isPlaying &&
          !_opening &&
          !_hasError &&
          stalledFor >= _liveStallThreshold &&
          playbackAge >= const Duration(seconds: 8) &&
          reloadCooldown >= _liveRetryDelay) {
        Logger.warn(
          'STALL detectado -> reiniciando stream '
          '(stalled=${stalledFor.inSeconds}s playbackAge=${playbackAge.inSeconds}s '
          'preferred=$_preferredCandidateIndex)',
        );
        _lastAutoReloadAt = now;
        _scheduleLiveRetry('live_stall');
        return;
      }

      _lastPositionCheck = v;
      _detectVodCompletion(v);
      if (!_isSeeking) {
        // Keep resume/history current without rebuilding the native video
        // surface and hidden controls twice per second during long playback.
        if (!widget.isLive && (_controlsVisible || _nextEpisodePromptVisible)) {
          setState(() => _position = v);
        } else {
          _position = v;
        }
      }
    });

    _durationSub = _manager.durationStream.listen((v) {
      if (!mounted || !_ownsPlayback) return;
      _hasCurrentPlaybackDuration = v > Duration.zero;
      if (v == _duration) return;
      if (_controlsVisible || _nextEpisodePromptVisible) {
        setState(() => _duration = v);
      } else {
        _duration = v;
      }
    });

    _completedSub = _manager.completedStream.listen((completed) {
      if (!mounted || !_ownsPlayback || !completed || _opening) return;
      if (widget.isLive) {
        if (_intents.pendingIndex == null && !_suspendedByLifecycle) {
          _markTerminalPlaybackFailure('live_stream_ended');
          unawaited(_stopBeforeRetry(_channelSwitchEpoch));
        }
        return;
      }
      unawaited(_handlePlaybackCompleted());
    });

    _subtitleSub = _manager.subtitleStream.listen((text) {
      if (!mounted || !_ownsPlayback || text == _subtitleText) return;
      setState(() => _subtitleText = text);
    });

    _errorSub = _manager.errorStream.listen((e) {
      if (!mounted || !_ownsPlayback) return;
      Logger.error('native player error -> $e');
      if (!_opening &&
          _intents.pendingIndex == null &&
          !_suspendedByLifecycle &&
          PlaybackFailureDisposition.requiresManualRetry(
              _manager.engineState.reasonCode)) {
        _markTerminalPlaybackFailure(_manager.engineState.reasonCode);
        return;
      }
      if (widget.isLive) {
        // _openItem owns its own failure. Events from a replaced source must
        // not attach a retry to the channel the user is still choosing.
        if (_opening ||
            _intents.pendingIndex != null ||
            _suspendedByLifecycle) {
          return;
        }
        // El motor nativo ya agoto su recuperacion acotada. Antes Flutter
        // reabria el mismo candidato otra vez (hasta cinco ciclos completos),
        // multiplicando sesiones HLS. Probar una sola vez el formato alterno:
        // HLS -> TS o TS -> HLS. Si tampoco sirve, queda el error/reintento
        // manual en vez de martillar el panel indefinidamente.
        if (_disableFlutterLiveRecovery && _reconnectAttempts >= 1) {
          Logger.warn(
            'Native recovery and alternate live candidate exhausted; '
            'waiting for manual retry',
          );
          _markReconnectFailed();
          return;
        }
        if (_disableFlutterLiveRecovery && _currentCandidates.length > 1) {
          _preferredCandidateIndex =
              (_preferredCandidateIndex + 1) % _currentCandidates.length;
          Logger.warn(
            'Native recovery exhausted; rotating live candidate to '
            '$_preferredCandidateIndex',
          );
        }
        _scheduleLiveRetry('live_error', force: true);
        return;
      }
      setState(() {
        _hasError = true;
        _lastError = e?.toString();
        _isBuffering = false;
      });
    });

    _progressTimer?.cancel();
    _progressTimer = Timer.periodic(const Duration(seconds: 10), (_) {
      if (!mounted || !_ownsPlayback) return;
      _saveCurrentProgress();
    });

    _liveWatchdogTimer?.cancel();
    if (widget.isLive && !_disableFlutterLiveRecovery) {
      _liveWatchdogTimer = Timer.periodic(_liveRetryDelay, (_) {
        if (mounted && _ownsPlayback) unawaited(_checkLiveWatchdog());
      });
    }
  }

  Future<void> _saveCurrentProgress() async {
    if (widget.appState == null || widget.isLive) return;
    final progressSeconds = _position.inSeconds;
    if (progressSeconds <= 10) return;

    final effectiveDuration =
        _duration.inSeconds >= 60 ? _duration.inSeconds : 0;

    await widget.appState!.updateProgress(
      _currentItemId,
      _currentItemType,
      progressSeconds,
      effectiveDuration,
      streamUrl:
          _currentPlaybackUrl ?? _currentMeta['url'] ?? widget.primaryUrl,
      title: _currentMeta['title'] ?? widget.title,
      imageUrl: _currentMeta['imageUrl'] ?? '',
      parentId: _currentMeta['parentId'],
      parentTitle: _currentMeta['parentTitle'],
    );

    final account = widget.appState!.activeAccount;
    if (account != null) {
      unawaited(
        AndroidTvWatchNextService.upsertContinue(
          account: account,
          id: _currentItemId,
          type: _currentItemType,
          title: _currentMeta['title'] ?? widget.title,
          imageUrl: _currentMeta['imageUrl'] ?? '',
          progressSeconds: progressSeconds,
          durationSeconds: effectiveDuration,
          parentId: _currentMeta['parentId'],
          parentTitle: _currentMeta['parentTitle'],
        ),
      );
    }
  }

  Future<void> _markCurrentCompleted() async {
    if (widget.appState == null || widget.isLive) return;
    final durationSeconds = _duration.inSeconds;
    final progressSeconds = durationSeconds > 0
        ? durationSeconds
        : (_position.inSeconds > 0 ? _position.inSeconds : 1);

    await widget.appState!.updateProgress(
      _currentItemId,
      _currentItemType,
      progressSeconds,
      durationSeconds,
      streamUrl:
          _currentPlaybackUrl ?? _currentMeta['url'] ?? widget.primaryUrl,
      title: _currentMeta['title'] ?? widget.title,
      imageUrl: _currentMeta['imageUrl'] ?? '',
      parentId: _currentMeta['parentId'],
      parentTitle: _currentMeta['parentTitle'],
    );

    final account = widget.appState!.activeAccount;
    if (account != null) {
      unawaited(
        AndroidTvWatchNextService.remove(
          account: account,
          id: _currentItemId,
          type: _currentItemType,
        ),
      );
    }
  }

  void _handlePictureInPictureChanged(bool active) {
    if (!mounted || !_ownsPlayback || _inPictureInPicture == active) return;
    setState(() {
      _inPictureInPicture = active;
      if (active) {
        _controlsVisible = false;
        _episodeShelfVisible = false;
      }
    });
  }

  Future<void> _handlePlaybackCompleted() async {
    if (_completionHandled) return;
    _completionHandled = true;
    await _markCurrentCompleted();
    if (!mounted || !_ownsPlayback) return;
    if (_canOfferNextItem) {
      _startNextEpisodeCountdown();
    } else {
      setState(() => _isPlaying = false);
    }
  }

  void _detectVodCompletion(Duration position) {
    if (widget.isLive || _opening || _completionHandled) return;
    // A time estimate must never skip the ending (98.5% used to cut several
    // minutes off long movies). Automatic next waits for the decoder's EOF.
    if (_currentItemType == 'vod' &&
        !_preEndRecommendationsShown &&
        _canOfferNextItem &&
        VodEndPolicy.shouldOfferRecommendations(
          position: position,
          duration: _duration,
          timelineReady: _hasCurrentPlaybackDuration &&
              !_isSeeking &&
              !_isBuffering &&
              _pendingResumePosition == null,
        )) {
      _showPreEndRecommendations();
    }
  }

  bool get _canOfferNextItem =>
      (_currentItemType == 'series' || _currentItemType == 'vod') &&
      _currentIndex < _playlist.length - 1;

  void _showPreEndRecommendations() {
    if (_preEndRecommendationsShown || !_canOfferNextItem) return;
    _nextEpisodeTimer?.cancel();
    _nextEpisodeTimer = null;
    setState(() {
      _preEndRecommendationsShown = true;
      _preEndPromptActive = true;
      _nextEpisodeCountdown = 0;
      _nextEpisodePromptVisible = true;
      _controlsVisible = false;
    });
    Logger.info(
        'movie_watch_next_shown remaining=${(_duration - _position).inSeconds}s');
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted &&
          _ownsPlayback &&
          _nextEpisodePromptVisible &&
          ModalRoute.of(context)?.isCurrent == true) {
        _nextPromptFocus.requestFocus();
      }
    });
  }

  void _startNextEpisodeCountdown() {
    _nextEpisodeTimer?.cancel();
    setState(() {
      _preEndPromptActive = false;
      _isPlaying = false;
      _nextEpisodeCountdown = 8;
      _nextEpisodePromptVisible = true;
      _controlsVisible = false;
    });
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted &&
          _ownsPlayback &&
          _nextEpisodePromptVisible &&
          ModalRoute.of(context)?.isCurrent == true) {
        _nextPromptFocus.requestFocus();
      }
    });
    _nextEpisodeTimer = Timer.periodic(const Duration(seconds: 1), (timer) {
      if (!mounted || !_ownsPlayback) {
        timer.cancel();
        return;
      }
      if (_nextEpisodeCountdown <= 1) {
        timer.cancel();
        _nextEpisodeTimer = null;
        _continueNextEpisode(reason: 'auto_next_episode');
        return;
      }
      setState(() => _nextEpisodeCountdown--);
    });
  }

  void _cancelNextEpisodePrompt() {
    final wasPreEndOffer = _preEndPromptActive;
    _nextEpisodeTimer?.cancel();
    _nextEpisodeTimer = null;
    if (!mounted || !_ownsPlayback) return;
    setState(() {
      _preEndPromptActive = false;
      _nextEpisodePromptVisible = false;
      _nextEpisodeCountdown = 8;
    });
    _showPlayerHint(
      wasPreEndOffer
          ? 'La pelicula continua'
          : 'Reproduccion automatica cancelada',
    );
  }

  void _pauseNextAutoAdvance() {
    if (_nextEpisodeTimer == null) return;
    _nextEpisodeTimer?.cancel();
    _nextEpisodeTimer = null;
    if (mounted && _ownsPlayback) setState(() => _nextEpisodeCountdown = 0);
  }

  void _continueNextEpisode({required String reason}) {
    _nextEpisodeTimer?.cancel();
    _nextEpisodeTimer = null;
    _preEndPromptActive = false;
    if (_currentIndex >= _playlist.length - 1) {
      if (mounted && _ownsPlayback) {
        setState(() {
          _nextEpisodePromptVisible = false;
          _nextEpisodeCountdown = 8;
        });
      }
      return;
    }
    _activatePlaylistIndex(
      _currentIndex + 1,
      reason: reason,
      saveProgress: false,
    );
  }

  String get _currentItemId =>
      _playlist[_currentIndex]['id'] ?? widget.itemId ?? '';
  String get _currentItemType =>
      _currentMeta['itemType'] ?? widget.itemType ?? 'vod';
  Map<String, String> get _currentMeta => _playlist[_currentIndex];

  WatchedItem? _savedCurrentItem() {
    final state = widget.appState;
    if (state == null || _currentItemId.isEmpty) return null;
    return state.getContinueWatching(_currentItemId, _currentItemType) ??
        state.getContinueWatchingByUrl(
          _currentMeta['url'] ?? '',
          _currentItemType,
        );
  }

  Duration _optimisticResumeForCurrentItem() {
    if (widget.isLive) return Duration.zero;
    final savedSeconds = _savedCurrentItem()?.progressSeconds ?? 0;
    final metaSeconds = int.tryParse(_currentMeta['resumeSeconds'] ?? '') ?? 0;
    final initialSeconds = _currentIndex == widget.playlistIndex
        ? widget.resumePositionSeconds
        : 0;
    final seconds = [
      savedSeconds,
      metaSeconds,
      initialSeconds,
    ].reduce((a, b) => a > b ? a : b);
    return Duration(seconds: seconds);
  }

  bool get _canShowSeriesEpisodes =>
      _currentItemType == 'series' &&
      _playlist.where((item) => item['recommendationRoot'] != 'true').length >
          1;

  bool get _canShowLiveChannels => widget.isLive && _playlist.length > 1;

  List<String> get _currentCandidates {
    final currentUrl = (_currentMeta['url'] ?? '').trim();
    final currentFallback = (_currentMeta['fallbackUrl'] ?? '').trim();
    final secondFallback = (_currentMeta['fallbackUrl2'] ?? '').trim();
    final initialFallback = _currentIndex == widget.playlistIndex
        ? (widget.fallbackUrl ?? '').trim()
        : '';

    final candidates = <String>[];
    final seen = <String>{};

    void addCandidate(String value) {
      if (value.isEmpty || !seen.add(value)) return;
      candidates.add(value);
    }

    if (widget.isLive) {
      for (final value in [
        currentUrl,
        currentFallback,
        secondFallback,
        initialFallback,
      ]) {
        for (final candidate in _liveLatencyCandidates(value)) {
          addCandidate(candidate);
        }
      }
    } else {
      addCandidate(currentUrl);
      addCandidate(currentFallback);
      addCandidate(secondFallback);
      addCandidate(initialFallback);
    }

    return candidates;
  }

  List<String> _liveLatencyCandidates(String raw) {
    final clean = raw.trim();
    if (clean.isEmpty) return const [];
    // Probe only the TS/HLS candidates supported by this provider flow.
    // Automatic mode starts with TS unless this account/channel recently
    // succeeded with HLS; actual latency still depends on the source/server.
    final ts = _forceLiveTsUrl(clean);
    final hls = _forceLiveHlsUrl(clean);
    final ordered = switch (_liveStreamFormat) {
      'ts' => [ts],
      'hls' => [hls],
      _ => [ts, hls],
    };
    return ordered
        .where((value) => value.trim().isNotEmpty)
        .toList(growable: false);
  }

  String _forceLiveTsUrl(String raw) {
    final clean = raw.trim();
    if (clean.isEmpty) return '';
    final uri = Uri.tryParse(clean);
    if (uri != null && uri.hasScheme) {
      final path = uri.path;
      final lower = path.toLowerCase();
      if (lower.endsWith('.ts')) return clean;
      final dot = path.lastIndexOf('.');
      final nextPath = lower.endsWith('.m3u8') && dot >= 0
          ? '${path.substring(0, dot)}.ts'
          : '$path.ts';
      return uri.replace(path: nextPath).toString();
    }
    final queryIndex = clean.indexOf('?');
    final fragmentIndex = clean.indexOf('#');
    final cuts = [
      if (queryIndex >= 0) queryIndex,
      if (fragmentIndex >= 0) fragmentIndex,
    ];
    final cut =
        cuts.isEmpty ? clean.length : cuts.reduce((a, b) => a < b ? a : b);
    final base = clean.substring(0, cut);
    final suffix = clean.substring(cut);
    if (base.toLowerCase().endsWith('.ts')) return clean;
    if (base.toLowerCase().endsWith('.m3u8')) {
      return '${base.substring(0, base.length - 5)}.ts$suffix';
    }
    return '$base.ts$suffix';
  }

  String _forceLiveHlsUrl(String raw) {
    final clean = raw.trim();
    if (clean.isEmpty) return '';
    final uri = Uri.tryParse(clean);
    if (uri != null && uri.hasScheme) {
      final path = uri.path;
      final lower = path.toLowerCase();
      if (lower.endsWith('.m3u8')) return clean;
      final dot = path.lastIndexOf('.');
      final nextPath = lower.endsWith('.ts') && dot >= 0
          ? '${path.substring(0, dot)}.m3u8'
          : '$path.m3u8';
      return uri.replace(path: nextPath).toString();
    }
    final queryIndex = clean.indexOf('?');
    final fragmentIndex = clean.indexOf('#');
    final cuts = [
      if (queryIndex >= 0) queryIndex,
      if (fragmentIndex >= 0) fragmentIndex,
    ];
    final cut =
        cuts.isEmpty ? clean.length : cuts.reduce((a, b) => a < b ? a : b);
    final base = clean.substring(0, cut);
    final suffix = clean.substring(cut);
    if (base.toLowerCase().endsWith('.m3u8')) return clean;
    if (base.toLowerCase().endsWith('.ts')) {
      return '${base.substring(0, base.length - 3)}.m3u8$suffix';
    }
    return '$base.m3u8$suffix';
  }

  String _playbackMemoryKey(List<String> candidates) {
    final stableId = _currentItemId.trim().isNotEmpty
        ? _currentItemId.trim()
        : _normalizePlaybackUrl(candidates.isNotEmpty ? candidates.first : '');
    return 'nexo.player.candidate.$_currentItemType.$stableId';
  }

  String _normalizePlaybackUrl(String raw) {
    final value = raw.trim();
    final uri = Uri.tryParse(value);
    if (uri == null || uri.host.isEmpty) return value;
    return '${uri.origin}${uri.path}';
  }

  Future<void> _applyRememberedCandidate(List<String> candidates) async {
    if (widget.isLive) return;
    if (candidates.length < 2) return;
    try {
      final prefs = await SharedPreferences.getInstance();
      final remembered = prefs.getString(_playbackMemoryKey(candidates));
      if (remembered == null || remembered.isEmpty) return;

      final normalizedRemembered = _normalizePlaybackUrl(remembered);
      final index = candidates.indexWhere(
        (candidate) => _normalizePlaybackUrl(candidate) == normalizedRemembered,
      );
      if (index >= 0) {
        _preferredCandidateIndex = index;
      }
    } catch (e) {
      Logger.warn('applyRememberedCandidate failed: $e');
    }
  }

  Future<void> _rememberOpenedCandidate(
    List<String> candidates,
    String opened,
  ) async {
    if (widget.isLive) return;
    if (candidates.length < 2 || opened.trim().isEmpty) return;
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(
        _playbackMemoryKey(candidates),
        _normalizePlaybackUrl(opened),
      );
    } catch (e) {
      Logger.warn('rememberOpenedCandidate failed: $e');
    }
  }

  Future<void> _loadSubtitlePreferences() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final value = prefs.getDouble('playerSubtitleScale') ?? 1.0;
      final normalized = value.clamp(0.8, 1.5).toDouble();
      if (mounted && _ownsPlayback) {
        setState(() => _subtitleScale = normalized);
      } else {
        _subtitleScale = normalized;
      }
    } catch (_) {}
  }

  Future<void> _setSubtitleScale(double value) async {
    final next = value.clamp(0.8, 1.5).toDouble();
    if (mounted && _ownsPlayback) setState(() => _subtitleScale = next);
    final prefs = await SharedPreferences.getInstance();
    await prefs.setDouble('playerSubtitleScale', next);
  }

  String? _headerValue(List<String> keys) {
    for (final key in keys) {
      final value = (_currentMeta[key] ?? '').trim();
      if (value.isNotEmpty) {
        return value;
      }
    }
    return null;
  }

  String? _resolvePlaybackReferer() {
    final explicit = _headerValue(const [
      'referer',
      'referrer',
      'httpReferer',
      'refererUrl',
    ]);
    if (explicit != null) {
      return explicit;
    }

    for (final candidate in _currentCandidates) {
      final origin = _originFromUrl(candidate);
      if (origin != null) {
        return '$origin/';
      }
    }

    return null;
  }

  String? _originFromUrl(String raw) {
    final uri = Uri.tryParse(raw.trim());
    if (uri == null || uri.host.isEmpty) {
      return null;
    }
    if (uri.scheme != 'http' && uri.scheme != 'https') {
      return null;
    }

    final defaultPort = uri.scheme == 'https' ? 443 : 80;
    final hasCustomPort = uri.hasPort && uri.port != defaultPort;
    if (hasCustomPort) {
      return '${uri.scheme}://${uri.host}:${uri.port}';
    }
    return '${uri.scheme}://${uri.host}';
  }

  void _requestOpenCurrentItem({
    Duration delay = Duration.zero,
    String reason = 'unspecified',
  }) {
    Logger.info(
      'requestOpenCurrentItem reason=$reason delayMs=${delay.inMilliseconds} '
      'preferred=$_preferredCandidateIndex title=${_currentMeta['title'] ?? widget.title}',
    );
    if (!mounted ||
        !_ownsPlayback ||
        _suspendedByLifecycle ||
        _automaticRecoveryBlocked) return;
    if (delay == Duration.zero) {
      if (_opening) {
        _queuedOpenReason = reason;
        // Cancel the old request immediately instead of waiting for its
        // timeout while another IPTV connection is being requested.
        unawaited(_cancelPendingOpenForReplacement(_channelSwitchEpoch));
        return;
      }
      _openItem();
      return;
    }
    _channelBannerTimer?.cancel();
    final epoch = _channelSwitchEpoch;
    _channelBannerTimer = Timer(delay, () {
      if (_intents.isCurrent(epoch)) unawaited(_openItem());
    });
  }

  Future<void> _openItem({bool previousPlaybackAlreadyStopped = false}) async {
    if (!mounted ||
        !_ownsPlayback ||
        !_playerReady ||
        _suspendedByLifecycle ||
        _automaticRecoveryBlocked) {
      return;
    }

    if (_opening) {
      _queuedOpenReason = 'queued_open';
      // Un cambio nuevo no debe esperar el timeout del canal anterior. stop()
      // completa la apertura nativa pendiente como cancelada y cierra su
      // DataSource; el finally consume enseguida la solicitud en cola.
      if (widget.isLive) {
        unawaited(_cancelPendingOpenForReplacement(_channelSwitchEpoch));
      }
      return;
    }
    _opening = true;
    final requestedIndex = _currentIndex;
    final requestedSwitchEpoch = _channelSwitchEpoch;
    final optimisticResume = widget.isLive
        ? Duration.zero
        : (_terminalResumeIndex == requestedIndex
                ? _terminalResumePosition
                : null) ??
            _optimisticResumeForCurrentItem();
    if (!widget.isLive) {
      _lastKnownVodPosition = optimisticResume;
      _lastKnownVodPositionIndex = requestedIndex;
    }
    final optimisticSaved = widget.isLive ? null : _savedCurrentItem();
    _pendingResumePosition =
        optimisticResume > Duration.zero ? optimisticResume : null;
    _resumeSeekApplied = optimisticResume <= Duration.zero;
    try {
      _mediaKitSurfaceReadySeen = false;
      _hasCurrentPlaybackDuration = false;
      setState(() {
        _isBuffering = true;
        _hasError = false;
        _lastError = null;
        _subtitleText = '';
        _position = optimisticResume;
        _duration = widget.isLive
            ? Duration.zero
            : Duration(seconds: optimisticSaved?.durationSeconds ?? 0);
      });
      _lastPositionCheck = Duration.zero;
      _lastPositionAdvanceAt = DateTime.now();
      _lastPlaybackStartedAt = null;

      // A live D-pad zap already closes the old session exactly once while the
      // key burst is being debounced. Other opens still stop explicitly here.
      final replacementClose = _replacementClose;
      if (replacementClose != null) {
        final closed = await replacementClose;
        if (identical(_replacementClose, replacementClose)) {
          _replacementClose = null;
        }
        if (!closed) {
          _showReleaseFailure(requestedSwitchEpoch);
          return;
        }
      } else if (!previousPlaybackAlreadyStopped) {
        await _cancelInFlightOpen();
      }
      if (!mounted ||
          !_ownsPlayback ||
          requestedSwitchEpoch != _channelSwitchEpoch) return;
      if (mounted && _ownsPlayback) {
        setState(() {
          _isBuffering = true;
          if (widget.isLive) {
            _lastError = _reconnectAttempts > 0
                ? _liveRetryMessage(_reconnectAttempts)
                : null;
          }
        });
      }

      final candidates = _currentCandidates;
      if (candidates.isEmpty) {
        setState(() {
          _hasError = true;
          _isBuffering = false;
          _lastError = 'No hay una URL valida';
        });
        return;
      }
      await _applyRememberedCandidate(candidates);
      if (!mounted ||
          !_ownsPlayback ||
          requestedSwitchEpoch != _channelSwitchEpoch) return;

      await _manager.setResizeMode(_aspectModes[_aspectMode]);
      if (!mounted ||
          !_ownsPlayback ||
          requestedSwitchEpoch != _channelSwitchEpoch) return;

      final openFuture = _manager.openCandidates(
        candidates,
        httpHeaders: _headersForCandidates(candidates),
        isLive: widget.isLive,
        preferredCandidateIndex: _preferredCandidateIndex,
        contentType: _currentItemType,
        startPosition: optimisticResume,
      );
      // NEXOVIDEO ya serializa TS/HLS y dispone de timeouts por candidato y
      // uno nativo de seguridad. Otro timeout de 18 s aquí dejaba el open
      // nativo vivo y lanzaba un segundo intento sobre la misma cuenta.
      final opened = _usesNativeEngine
          ? await openFuture
          : await openFuture.timeout(
              Duration(seconds: widget.isLive ? 24 : 30),
              onTimeout: () async {
                if (mounted &&
                    _ownsPlayback &&
                    requestedSwitchEpoch == _channelSwitchEpoch) {
                  await _manager.stop();
                }
                throw Exception('Timeout de reproducción');
              },
            );

      if (!mounted ||
          !_ownsPlayback ||
          requestedIndex != _currentIndex ||
          requestedSwitchEpoch != _channelSwitchEpoch) {
        return;
      }

      if (opened == null) {
        if (PlaybackFailureDisposition.requiresManualRetry(
            _manager.engineState.reasonCode)) {
          _markTerminalPlaybackFailure(_manager.engineState.reasonCode);
          return;
        }
        if (widget.isLive) {
          // Una sola conexión: no programar otro intento hasta que la fuente
          // anterior haya terminado de cerrar.
          if (!await _stopBeforeRetry(requestedSwitchEpoch)) return;
          if (!mounted ||
              !_ownsPlayback ||
              requestedIndex != _currentIndex ||
              requestedSwitchEpoch != _channelSwitchEpoch) {
            return;
          }
          _scheduleLiveRetry('open_failed', force: true);
          return;
        }
        setState(() {
          _hasError = true;
          _isBuffering = false;
        });
        return;
      }

      _currentPlaybackUrl = opened;
      final openedIndex = candidates.indexOf(opened);
      if (openedIndex >= 0) {
        _preferredCandidateIndex = openedIndex;
        if (widget.isLive) {
          _liveCandidateMemory.remember(
            _liveCandidateScope(_currentMeta),
            opened,
          );
        }
      }
      unawaited(_rememberOpenedCandidate(candidates, opened));

      // Add to history / continuar viendo
      Duration? resumePosition;
      if (widget.appState != null && _currentItemId.isNotEmpty) {
        if (widget.isLive) {
          await widget.appState!.addToHistory(
            WatchedItem(
              id: _currentItemId,
              title: _currentMeta['title'] ?? widget.title,
              imageUrl: _currentMeta['imageUrl'] ?? '',
              streamUrl: opened,
              type: 'live',
              watchedAt: DateTime.now(),
            ),
          );
        } else {
          final previous = widget.appState!.getContinueWatching(
                _currentItemId,
                _currentItemType,
              ) ??
              widget.appState!.getContinueWatchingByUrl(
                opened,
                _currentItemType,
              );
          final itemResumeSeconds =
              int.tryParse(_currentMeta['resumeSeconds'] ?? '') ?? 0;
          final initialResumeApplies = requestedIndex == widget.playlistIndex &&
              (widget.itemId == null ||
                  widget.itemId!.isEmpty ||
                  widget.itemId == _currentItemId);
          final metaResumeApplies =
              (_currentMeta['id'] ?? _currentItemId) == _currentItemId;

          await widget.appState!.addToHistory(
            WatchedItem(
              id: _currentItemId,
              title: _currentMeta['title'] ?? widget.title,
              imageUrl: _currentMeta['imageUrl'] ?? '',
              streamUrl: opened,
              type: _currentItemType,
              watchedAt: DateTime.now(),
              progressSeconds: previous?.progressSeconds ?? 0,
              durationSeconds: previous?.durationSeconds ?? 0,
              parentId: _currentMeta['parentId'],
              parentTitle: _currentMeta['parentTitle'],
              completed: previous?.completed ?? false,
            ),
          );

          final resolvedResumeSeconds = [
            previous?.progressSeconds ?? 0,
            metaResumeApplies ? itemResumeSeconds : 0,
            initialResumeApplies ? widget.resumePositionSeconds : 0,
          ].reduce((a, b) => a > b ? a : b);
          if (resolvedResumeSeconds > 0) {
            resumePosition = Duration(seconds: resolvedResumeSeconds);
            _pendingResumePosition = resumePosition;
            _resumeSeekApplied = false;
          }
        }
      }

      if (!mounted ||
          !_ownsPlayback ||
          requestedSwitchEpoch != _channelSwitchEpoch) return;
      _terminalResumePosition = null;
      _terminalResumeIndex = null;
      setState(() {
        _hasError = false;
        _isBuffering = false;
        if (widget.isLive) {
          _waitingForNetworkRestore = false;
          _lastError = null;
        }
      });

      if (resumePosition != null && resumePosition != optimisticResume) {
        unawaited(_seekToSavedProgress(resumePosition));
      } else if (resumePosition == null) {
        _pendingResumePosition = null;
        _resumeSeekApplied = true;
      }
    } catch (e) {
      if (!mounted ||
          !_ownsPlayback ||
          requestedSwitchEpoch != _channelSwitchEpoch) return;
      Logger.warn('openItem failed: $e');
      if (e is PlatformException &&
          PlaybackFailureDisposition.requiresManualRetry(e.code)) {
        _markTerminalPlaybackFailure(e.code);
        return;
      }
      if (e is PlatformException &&
          (e.code == 'native_release_failed' ||
              e.code == 'native_release_pending')) {
        _showReleaseFailure(requestedSwitchEpoch);
        return;
      }
      if (widget.isLive) {
        if (!await _stopBeforeRetry(requestedSwitchEpoch)) return;
        if (!mounted ||
            !_ownsPlayback ||
            requestedSwitchEpoch != _channelSwitchEpoch) return;
        _scheduleLiveRetry('open_exception', force: true);
        return;
      }
      setState(() {
        _hasError = true;
        _lastError = e.toString();
        _isBuffering = false;
      });
    } finally {
      _opening = false;
      final queuedReason = _queuedOpenReason;
      if (mounted && _ownsPlayback && queuedReason != null) {
        _queuedOpenReason = null;
        _requestOpenCurrentItem(reason: 'queued_$queuedReason');
      }
    }
  }

  Future<void> _cancelInFlightOpen() async {
    await _manager.stop();
    if (!mounted || !_ownsPlayback) return;
    setState(() {
      _isPlaying = false;
      _isBuffering = false;
      _hasError = false;
      _lastError = null;
    });
  }

  Future<bool> _cancelPendingOpenForReplacement(int epoch) {
    return _replacementClose ??= _stopBeforeRetry(epoch);
  }

  Future<bool> _stopBeforeRetry(int epoch) async {
    final code = _manager.engineState.reasonCode;
    if (code == 'native_release_failed' || code == 'native_release_pending') {
      _showReleaseFailure(epoch);
      return false;
    }
    try {
      await _manager.stop();
      return true;
    } catch (_) {
      _showReleaseFailure(epoch);
      return false;
    }
  }

  void _showReleaseFailure(int epoch) {
    if (!mounted || !_ownsPlayback || !_intents.isCurrent(epoch)) return;
    _intents.cancelRetry();
    _queuedOpenReason = null;
    setState(() {
      _hasError = true;
      _isPlaying = false;
      _isBuffering = false;
      _lastError = 'No se pudo cerrar la reproducción anterior. '
          'Vuelve a intentarlo antes de abrir otro canal.';
    });
  }

  void _markTerminalPlaybackFailure(String? code) {
    if (!mounted || !_ownsPlayback) return;
    if (!widget.isLive) {
      final lastKnown = _lastKnownVodPositionIndex == _currentIndex
          ? _lastKnownVodPosition
          : Duration.zero;
      _terminalResumePosition =
          _position > Duration.zero ? _position : lastKnown;
      _terminalResumeIndex = _currentIndex;
      _position = _terminalResumePosition!;
    }
    _intents.invalidate();
    _queuedOpenReason = null;
    setState(() {
      _automaticRecoveryBlocked = true;
      _hasError = true;
      _isPlaying = false;
      _isBuffering = false;
      _lastError = PlaybackFailureDisposition.message(code);
    });
  }

  Future<void> _checkLiveWatchdog() async {
    if (!widget.isLive ||
        _opening ||
        _suspendedByLifecycle ||
        _automaticRecoveryBlocked) {
      return;
    }
    if (_intents.retryPending) return;
    if (_disableFlutterLiveRecovery) return;
    final epoch = _channelSwitchEpoch;

    if (_waitingForNetworkRestore) {
      final online = await _canReachCurrentStreamHost();
      if (!mounted || !_ownsPlayback || !_intents.isCurrent(epoch)) return;
      if (online) {
        Logger.info('Network restored -> reopening live stream');
        _reconnectAttempts = 0;
        setState(() {
          _waitingForNetworkRestore = false;
          _hasError = false;
          _isBuffering = true;
          _lastError = 'Internet detectado. Recargando...';
        });
        _requestOpenCurrentItem(reason: 'network_restored');
      } else {
        setState(() {
          _lastError =
              'Sin internet. Esperando conexion para recargar automaticamente.';
        });
      }
      return;
    }

    final online = await _canReachCurrentStreamHost();
    if (!mounted || !_ownsPlayback || !_intents.isCurrent(epoch)) return;
    if (!online) {
      _scheduleLiveRetry('network_lost', force: true);
      return;
    }

    if (_hasError) return;
    if (_isPlaying && !_isBuffering) return;
    if (_lastPlaybackStartedAt == null) return;

    final now = DateTime.now();
    final lastAdvanceAt = _lastPositionAdvanceAt ?? _lastPlaybackStartedAt!;
    final stalledFor = now.difference(lastAdvanceAt);
    if (stalledFor >= _liveStallThreshold) {
      _lastAutoReloadAt = now;
      _scheduleLiveRetry('live_watchdog');
    }
  }

  void _scheduleLiveRetry(String reason, {bool force = false}) {
    if (!widget.isLive ||
        !mounted ||
        _suspendedByLifecycle ||
        _automaticRecoveryBlocked) {
      return;
    }
    if (_isPlaying && !_isBuffering) return;
    if (_disableFlutterLiveRecovery && !force) {
      Logger.info(
        'Skipping Flutter live retry while native engine handles recovery '
        'reason=$reason',
      );
      return;
    }
    if (!force && _isPlaying && !_isBuffering) return;
    if (_intents.retryPending) return;

    final limit = _disableFlutterLiveRecovery ? 1 : _maxReconnects;
    if (_reconnectAttempts >= limit) {
      if (!_disableFlutterLiveRecovery && reason.startsWith('network')) {
        _markWaitingForNetworkRestore();
      } else {
        _markReconnectFailed();
      }
      return;
    }

    _reconnectAttempts++;
    final attempt = _reconnectAttempts;
    setState(() {
      _hasError = false;
      _isBuffering = true;
      _lastError = _liveRetryMessage(attempt);
    });

    _intents.scheduleRetry(_liveRetryDelay, (epoch) {
      return _runLiveRetry(reason, attempt, epoch: epoch, force: force);
    });
  }

  Future<void> _runLiveRetry(
    String reason,
    int attempt, {
    required int epoch,
    required bool force,
  }) async {
    if (!mounted ||
        !_ownsPlayback ||
        !_intents.isCurrent(epoch) ||
        _suspendedByLifecycle ||
        _automaticRecoveryBlocked) {
      return;
    }
    if (!force && _isPlaying && !_isBuffering) return;

    final online = await _canReachCurrentStreamHost();
    if (!mounted ||
        !_ownsPlayback ||
        !_intents.isCurrent(epoch) ||
        _suspendedByLifecycle ||
        _automaticRecoveryBlocked) {
      return;
    }

    if (!online) {
      Logger.warn('Live retry $attempt/$_maxReconnects blocked: offline');
      if (attempt >= _maxReconnects) {
        _markWaitingForNetworkRestore();
      } else {
        _scheduleLiveRetry('network_still_offline', force: true);
      }
      return;
    }

    Logger.warn('Live retry $attempt/$_maxReconnects reason=$reason');
    _requestOpenCurrentItem(reason: '${reason}_retry_$attempt');
  }

  void _markWaitingForNetworkRestore() {
    if (!mounted || !_ownsPlayback) return;
    setState(() {
      _waitingForNetworkRestore = true;
      _hasError = true;
      _isBuffering = false;
      _lastError =
          'No hay conexion a internet. Revisaremos de nuevo automaticamente y recargaremos el canal cuando vuelva la conexion.';
    });
  }

  void _markReconnectFailed() {
    if (!mounted || !_ownsPlayback) return;
    setState(() {
      _waitingForNetworkRestore = false;
      _hasError = true;
      _isBuffering = false;
      _lastError = _liveChannelUnavailableMessage;
    });
  }

  String _liveRetryMessage(int attempt) =>
      'Este canal esta presentando afectaciones. Recargando señal $attempt/$_maxReconnects...';

  String get _liveChannelUnavailableMessage =>
      'Este canal esta presentando afectaciones climatologicas. '
      'Intenta recargar el canal en 5 minutos o contacta a soporte tecnico.';

  Future<bool> _canReachCurrentStreamHost() async {
    final probe = widget.reachabilityProbe;
    if (probe != null) return probe();
    final uri = _currentProbeUri();
    if (uri == null) return true;
    if (_networkProbeInFlight) return true;

    _networkProbeInFlight = true;
    try {
      final socket = await Socket.connect(
        uri.host,
        _portForUri(uri),
        timeout: _networkProbeTimeout,
      ).timeout(_networkProbeTimeout);
      socket.destroy();
      return true;
    } catch (e) {
      Logger.warn('Network probe failed for ${uri.host}: $e');
      return false;
    } finally {
      _networkProbeInFlight = false;
    }
  }

  Uri? _currentProbeUri() {
    final values = [_currentPlaybackUrl, ..._currentCandidates];

    for (final raw in values) {
      final value = raw?.trim() ?? '';
      if (value.isEmpty) continue;
      final uri = Uri.tryParse(value);
      if (uri == null || uri.host.isEmpty) continue;
      if (uri.scheme != 'http' && uri.scheme != 'https') continue;
      return uri;
    }

    return null;
  }

  int _portForUri(Uri uri) {
    if (uri.hasPort) return uri.port;
    return uri.scheme == 'https' ? 443 : 80;
  }

  Future<void> _activatePlaylistIndex(
    int index, {
    required String reason,
    bool saveProgress = true,
  }) async {
    if (index < 0 || index >= _playlist.length) return;
    final item = _playlist[index];
    if (item['recommendationRoot'] != 'true') {
      await _openPlaylistIndex(
        index,
        reason: reason,
        saveProgress: saveProgress,
      );
      return;
    }

    final callback = widget.onEndRecommendationSelected;
    if (callback == null) {
      _showPlayerHint('Esta recomendacion no esta disponible');
      return;
    }
    _nextEpisodeTimer?.cancel();
    _nextEpisodeTimer = null;
    if (mounted && _ownsPlayback) {
      setState(() {
        _preEndPromptActive = false;
        _nextEpisodePromptVisible = false;
        _nextEpisodeCountdown = 8;
      });
    }
    try {
      await callback(item);
    } catch (error) {
      Logger.warn('No se pudo abrir la recomendacion: $error');
      if (mounted && _ownsPlayback)
        _showPlayerHint('No se pudo abrir la recomendacion');
    }
  }

  Future<void> _openPlaylistIndex(
    int index, {
    required String reason,
    bool saveProgress = true,
    bool previousPlaybackAlreadyStopped = false,
    PlaybackIntent? intent,
  }) async {
    if (index < 0 || index >= _playlist.length) return;
    final requestedIntent = intent ?? _intents.begin(index);
    final switchEpoch = requestedIntent.epoch;
    if (!_intents.isCurrent(switchEpoch) || _suspendedByLifecycle) return;
    if (intent == null) _resetChannelRetry();
    _nextEpisodeTimer?.cancel();
    _nextEpisodeTimer = null;
    if (saveProgress) {
      await _saveCurrentProgress();
    }
    if (!mounted || !_ownsPlayback || !_intents.isCurrent(switchEpoch)) return;

    _queuedOpenReason = null;
    _channelBannerTimer?.cancel();
    if (!previousPlaybackAlreadyStopped) {
      if (!await _stopBeforeRetry(switchEpoch)) return;
    }

    if (!mounted || !_ownsPlayback || switchEpoch != _channelSwitchEpoch)
      return;
    setState(() {
      _currentIndex = index;
      _preferredCandidateIndex = widget.isLive
          ? _liveCandidateMemory.preferredIndex(
              _liveCandidateScope(_currentMeta),
              _currentCandidates,
            )
          : 0;
      _currentPlaybackUrl = null;
      _isBuffering = true;
      _hasError = false;
      _lastError = null;
      _nextEpisodePromptVisible = false;
      _nextEpisodeCountdown = 8;
      _completionHandled = false;
      _preEndRecommendationsShown = false;
      _preEndPromptActive = false;
    });
    _intents.markApplied(requestedIntent);
    _flashChannelBadge();
    // The stop above (or the native serialized zap) already owns the close.
    await _openItem(previousPlaybackAlreadyStopped: true);
  }

  void _goNext() {
    if (widget.isLive) {
      _queueLiveChannelChange(1);
    } else if (_currentIndex < _playlist.length - 1) {
      unawaited(
        _activatePlaylistIndex(_currentIndex + 1, reason: 'next_content'),
      );
    } else {
      _showPlayerHint('No hay siguiente');
    }
  }

  void _goPrev() {
    if (widget.isLive) {
      _queueLiveChannelChange(-1);
    } else if (_currentIndex > 0) {
      unawaited(_openPlaylistIndex(_currentIndex - 1, reason: 'prev_channel'));
    } else {
      _showPlayerHint('No hay anterior');
    }
  }

  void _queueLiveChannelChange(int delta) {
    if (_playlist.isEmpty) return;
    final intent = _intents.queueRelative(
      delta: delta,
      currentIndex: _currentIndex,
      length: _playlist.length,
      onCommit: (intent) => _openPlaylistIndex(
        intent.index,
        reason: 'live_channel_zap',
        previousPlaybackAlreadyStopped: true,
        intent: intent,
      ),
    );
    if (intent == null) {
      _showPlayerHint(delta > 0 ? 'No hay siguiente' : 'No hay anterior');
      return;
    }
    _resetChannelRetry();
    _queuedOpenReason = null;
    _channelBannerTimer?.cancel();
    Logger.info(
      'zap intent delta=$delta target=${intent.index} current=$_currentIndex',
    );
    // The engine owns close-before-open. The intent token changes immediately,
    // so earlier opens/probes cannot consume the final choice in a key burst.
    if (mounted && _ownsPlayback) {
      setState(() {
        _isPlaying = false;
        _isBuffering = true;
        _hasError = false;
        _lastError = null;
      });
    }
  }

  void _resetChannelRetry() {
    _intents.cancelRetry();
    _reconnectAttempts = 0;
    _waitingForNetworkRestore = false;
    _lastAutoReloadAt = null;
    _automaticRecoveryBlocked = false;
  }

  void _showPlayerHint(String message) {
    if (!mounted || !_ownsPlayback) return;
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(
        SnackBar(
          content: Text(message),
          duration: const Duration(milliseconds: 900),
        ),
      );
  }

  void _relinquishPlayback() {
    // pushReplacement builds the incoming route before disposing the outgoing
    // one. Freeze its checkpoint/listeners now, before the shared manager starts
    // emitting the replacement's position, errors and completion events.
    unawaited(_saveCurrentProgress());
    _suspendedByLifecycle = true;
    _automaticRecoveryBlocked = true;
    ++_lifecycleEpoch;
    _queuedOpenReason = null;
    _cancelPlaybackSubscriptionsAndTimers();
  }

  void _cancelPlaybackSubscriptionsAndTimers() {
    final surfaceListener = _androidSurfaceListener;
    final androidVideoController = _androidVideoController;
    if (surfaceListener != null && androidVideoController != null) {
      androidVideoController.wid.removeListener(surfaceListener);
    }
    _androidSurfaceListener = null;
    _androidVideoController = null;
    _playingSub?.cancel();
    _bufferingSub?.cancel();
    _positionSub?.cancel();
    _durationSub?.cancel();
    _completedSub?.cancel();
    _subtitleSub?.cancel();
    _errorSub?.cancel();
    _engineStateSub?.cancel();
    _progressTimer?.cancel();
    _channelBannerTimer?.cancel();
    _intents.dispose();
    _liveWatchdogTimer?.cancel();
    _controlsHideTimer?.cancel();
    _nextEpisodeTimer?.cancel();
    _channelBadgeTimer?.cancel();
    _seekCommitTimer?.cancel();
    _seekOverlayTimer?.cancel();
  }

  @override
  void dispose() {
    final manager = _manager;
    final ownedPlayback = _ownsPlayback;
    AppBackHandler.unregisterRouteInterceptor(this);
    WidgetsBinding.instance.removeObserver(this);
    _cancelPlaybackSubscriptionsAndTimers();
    _playerFocus.dispose();
    _episodesFocus.dispose();
    _subtitlesFocus.dispose();
    _audioFocus.dispose();
    _aspectFocus.dispose();
    _exitFocus.dispose();
    _previousFocus.dispose();
    _rewindFocus.dispose();
    _playPauseFocus.dispose();
    _forwardFocus.dispose();
    _nextFocus.dispose();
    _progressFocus.dispose();
    _nextPromptFocus.dispose();
    _channelsFocus.dispose();
    if (ownedPlayback) {
      _playbackOwners[manager] = null;
      unawaited(PlatformUi.exitVideoUi());
      PictureInPictureService.detach();
      unawaited(PictureInPictureService.setPlaybackActive(false));
      unawaited(_saveCurrentProgress());
      final appState = widget.appState;
      void markInactiveIfUnowned() {
        if (_playbackOwners[manager] == null) {
          appState?.setPlaybackActive(false);
        }
      }

      if (widget.stopOnDispose) {
        unawaited(
          manager.stop().then<void>(
            (_) => markInactiveIfUnowned(),
            onError: (Object _, StackTrace __) {
              markInactiveIfUnowned();
              Logger.warn('Native close failed while leaving the player');
            },
          ),
        );
      } else {
        markInactiveIfUnowned();
      }
      unawaited(WakelockPlus.disable());
    }
    super.dispose();
  }

  Future<bool> _handleGlobalBack() async {
    if (!mounted || !_ownsPlayback) return false;
    if (ModalRoute.of(context)?.isCurrent != true && !_transientPanelVisible) {
      return false;
    }
    final now = DateTime.now();
    if (_nextEpisodePromptVisible) {
      _cancelNextEpisodePrompt();
      _lastPlayerBackAt = now;
      return true;
    }
    if (_transientPanelVisible) {
      final navigator = Navigator.of(context);
      if (navigator.canPop()) navigator.pop();
      _lastPlayerBackAt = now;
      return true;
    }
    if (_hasError) return false;
    if (_controlsVisible || _episodeShelfVisible) {
      _hideControlsForBack();
      _lastPlayerBackAt = now;
      return true;
    }
    if (_lastPlayerBackAt != null &&
        now.difference(_lastPlayerBackAt!) < const Duration(seconds: 2)) {
      return false;
    }
    _lastPlayerBackAt = now;
    _showPlayerHint('Pulsa atras otra vez para salir');
    return true;
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.paused ||
        state == AppLifecycleState.hidden ||
        state == AppLifecycleState.detached) {
      unawaited(_handleLifecyclePause(++_lifecycleEpoch));
    } else if (state == AppLifecycleState.resumed) {
      // Invalidate a PiP query still awaiting Android, even when it has not
      // marked playback suspended yet. A late answer must not stop the video
      // after the user has already returned to the foreground.
      ++_lifecycleEpoch;
      if (_suspendedByLifecycle) {
        _suspendedByLifecycle = false;
        if (mounted && _ownsPlayback) {
          _requestOpenCurrentItem(reason: 'lifecycle_resume');
        }
      }
    }
  }

  Future<void> _handleLifecyclePause(int epoch) async {
    final inPictureInPicture =
        _inPictureInPicture || await PictureInPictureService.queryActive();
    if (!mounted ||
        !_ownsPlayback ||
        epoch != _lifecycleEpoch ||
        inPictureInPicture ||
        _suspendedByLifecycle) {
      return;
    }
    _suspendedByLifecycle = true;
    _intents.invalidate();
    _channelBannerTimer?.cancel();
    _queuedOpenReason = null;
    unawaited(_saveCurrentProgress());
    await _stopForLifecycle(epoch);
  }

  Future<void> _stopForLifecycle(int epoch) async {
    try {
      await _manager.stop();
    } catch (_) {
      if (mounted && _ownsPlayback && epoch == _lifecycleEpoch) {
        _showReleaseFailure(_channelSwitchEpoch);
      }
      return;
    }
    if (!mounted || !_ownsPlayback || epoch != _lifecycleEpoch) return;
    setState(() {
      _isPlaying = false;
      _isBuffering = false;
    });
  }

  bool _isTvUi(BuildContext context) {
    final mode = widget.appState?.uiMode;
    return mode == 'tv' || (mode != 'mobile' && DeviceMode.isTv(context));
  }

  String? _visibleEngineReason(PlaybackEngineState state) {
    final message = state.reasonMessage?.trim();
    if (message == null || message.isEmpty) return null;

    final reasonCode = state.reasonCode ?? '';
    final lower = message.toLowerCase();
    if (reasonCode == 'unsupported_audio_tracks' ||
        reasonCode == 'audio_codec_failure' ||
        reasonCode == 'audio_decoder_init_failed' ||
        lower.contains('incompatible') ||
        lower.contains('sin soporte')) {
      return null;
    }
    return message;
  }

  bool _isTvOkKey(LogicalKeyboardKey key) {
    return key == LogicalKeyboardKey.enter ||
        key == LogicalKeyboardKey.numpadEnter ||
        key == LogicalKeyboardKey.select ||
        key == LogicalKeyboardKey.space;
  }

  bool _isChannelNextKey(LogicalKeyboardKey key) {
    return key == LogicalKeyboardKey.channelUp ||
        key == LogicalKeyboardKey.mediaTrackNext ||
        key == LogicalKeyboardKey.mediaSkipForward;
  }

  bool _isChannelPrevKey(LogicalKeyboardKey key) {
    return key == LogicalKeyboardKey.channelDown ||
        key == LogicalKeyboardKey.mediaTrackPrevious ||
        key == LogicalKeyboardKey.mediaSkipBackward;
  }

  // Insignia discreta con el canal actual: aparece al cambiar de canal y al
  // ocultarse los controles, para no perder de vista en que canal se esta
  // cuando la UI del player desaparece. Se autoculta sola y no bloquea nada.
  void _flashChannelBadge() {
    if (!widget.isLive || !mounted) return;
    _channelBadgeTimer?.cancel();
    setState(() => _channelBadgeVisible = true);
    _channelBadgeTimer = Timer(const Duration(seconds: 4), () {
      if (mounted && _ownsPlayback)
        setState(() => _channelBadgeVisible = false);
    });
  }

  void _showControls({bool focusFirst = false}) {
    if (!mounted || !_ownsPlayback || _nextEpisodePromptVisible) return;
    if (!_controlsVisible) {
      setState(() => _controlsVisible = true);
    }
    _restartControlsHideTimer();

    if (focusFirst) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted ||
            !_ownsPlayback ||
            !_controlsVisible ||
            _transientPanelVisible) return;
        _preferredBottomFocus.requestFocus();
      });
    }
  }

  void _restartControlsHideTimer() {
    _controlsHideTimer?.cancel();
    if (_transientPanelVisible) return;
    _controlsHideTimer = Timer(_controlsAutoHideDelay, _hideControls);
  }

  void _hideControls() {
    if (!mounted || !_ownsPlayback) return;
    if (_hasError ||
        _isBuffering ||
        _nextEpisodePromptVisible ||
        _episodeShelfVisible) {
      _restartControlsHideTimer();
      return;
    }
    if (_transientPanelVisible) return;
    setState(() => _controlsVisible = false);
    _playerFocus.requestFocus();
    _flashChannelBadge();
  }

  void _hideControlsForBack() {
    _controlsHideTimer?.cancel();
    if (_episodeShelfVisible) {
      setState(() => _episodeShelfVisible = false);
      _episodesFocus.requestFocus();
      _restartControlsHideTimer();
      return;
    }
    if (_controlsVisible) {
      setState(() => _controlsVisible = false);
      _playerFocus.requestFocus();
      _flashChannelBadge();
    }
  }

  KeyEventResult _handlePlayerKey(
    BuildContext context,
    FocusNode _,
    KeyEvent event,
  ) {
    if (event is! KeyDownEvent) return KeyEventResult.ignored;

    final key = event.logicalKey;
    final isTvUi = _isTvUi(context);

    if (_nextEpisodePromptVisible) {
      if (key == LogicalKeyboardKey.escape ||
          key == LogicalKeyboardKey.goBack ||
          key == LogicalKeyboardKey.browserBack) {
        _cancelNextEpisodePrompt();
        return KeyEventResult.handled;
      }
      if (key == LogicalKeyboardKey.arrowUp ||
          key == LogicalKeyboardKey.arrowDown ||
          key == LogicalKeyboardKey.arrowLeft ||
          key == LogicalKeyboardKey.arrowRight) {
        _pauseNextAutoAdvance();
      }
      return KeyEventResult.ignored;
    }

    if (key == LogicalKeyboardKey.escape ||
        key == LogicalKeyboardKey.goBack ||
        key == LogicalKeyboardKey.browserBack) {
      if (_hasError) return KeyEventResult.ignored;
      if (_controlsVisible || _episodeShelfVisible) {
        _hideControlsForBack();
        _lastPlayerBackAt = DateTime.now();
        return KeyEventResult.handled;
      }
      final now = DateTime.now();
      if (_lastPlayerBackAt != null &&
          now.difference(_lastPlayerBackAt!) < const Duration(seconds: 2)) {
        return KeyEventResult.ignored;
      }
      _lastPlayerBackAt = now;
      _showPlayerHint('Pulsa atras otra vez para salir');
      return KeyEventResult.handled;
    }

    if (isTvUi && _handleControlNavigation(key)) {
      return KeyEventResult.handled;
    }

    if (widget.isLive && !_controlsVisible) {
      // Zapping con la UI oculta: el cambio de canal NUNCA asoma la UI del
      // player; solo se muestra la insignia discreta del canal (la UI
      // completa se abre unicamente con OK). Aplica a flechas y a las
      // teclas dedicadas CH+/CH- del control.
      if (key == LogicalKeyboardKey.arrowUp || _isChannelNextKey(key)) {
        _goNext();
        return KeyEventResult.handled;
      }
      if (key == LogicalKeyboardKey.arrowDown || _isChannelPrevKey(key)) {
        _goPrev();
        return KeyEventResult.handled;
      }
    }

    if (widget.isLive && _isChannelNextKey(key)) {
      _showControls();
      _goNext();
      return KeyEventResult.handled;
    }

    if (widget.isLive && _isChannelPrevKey(key)) {
      _showControls();
      _goPrev();
      return KeyEventResult.handled;
    }

    if (!widget.isLive &&
        isTvUi &&
        _isTvOkKey(key) &&
        (!_controlsVisible || _playerFocus.hasPrimaryFocus)) {
      _showControls(focusFirst: true);
      return KeyEventResult.handled;
    }

    if (!widget.isLive && _playlist.length > 1 && _isChannelNextKey(key)) {
      _showControls();
      _goNext();
      return KeyEventResult.handled;
    }

    if (!widget.isLive && _playlist.length > 1 && _isChannelPrevKey(key)) {
      _showControls();
      _goPrev();
      return KeyEventResult.handled;
    }

    if (!_controlsVisible) {
      if (widget.isLive) {
        // TV en vivo: la UI solo se abre con OK. Las flechas
        // izquierda/derecha se consumen sin revelar nada (arriba/abajo ya
        // se usaron antes para zapping con la insignia del canal).
        if (_isTvOkKey(key)) {
          _showControls(focusFirst: isTvUi);
          return KeyEventResult.handled;
        }
        if (key == LogicalKeyboardKey.arrowLeft) {
          unawaited(_showLiveChannels(alignment: Alignment.centerLeft));
          return KeyEventResult.handled;
        }
        if (key == LogicalKeyboardKey.arrowRight) {
          _flashChannelBadge();
          return KeyEventResult.handled;
        }
      } else if (_isTvOkKey(key) ||
          key == LogicalKeyboardKey.arrowUp ||
          key == LogicalKeyboardKey.arrowDown ||
          key == LogicalKeyboardKey.arrowLeft ||
          key == LogicalKeyboardKey.arrowRight) {
        // VOD/series: cualquier tecla direccional (no solo OK/arriba) revela
        // los controles YA con un boton enfocado; antes izquierda/derecha/
        // abajo solo mostraban la UI sin marcar nada seleccionado, dejando
        // al usuario sin saber donde estaba parado.
        _showControls(focusFirst: isTvUi);
        return KeyEventResult.handled;
      }
    }

    if (_controlsVisible &&
        isTvUi &&
        _isTvOkKey(key) &&
        _playerFocus.hasPrimaryFocus) {
      _showControls(focusFirst: true);
      return KeyEventResult.handled;
    }

    _showControls();

    if (!widget.isLive && key == LogicalKeyboardKey.mediaPlayPause) {
      _togglePlayback();
      return KeyEventResult.handled;
    }
    if (!widget.isLive && key == LogicalKeyboardKey.mediaPlay) {
      if (!_isPlaying) _togglePlayback();
      return KeyEventResult.handled;
    }
    if (!widget.isLive && key == LogicalKeyboardKey.mediaPause) {
      if (_isPlaying) _togglePlayback();
      return KeyEventResult.handled;
    }

    if (!widget.isLive && key == LogicalKeyboardKey.mediaFastForward) {
      _seekForward30();
      return KeyEventResult.handled;
    }

    if (!widget.isLive && key == LogicalKeyboardKey.mediaRewind) {
      _seekBackward30();
      return KeyEventResult.handled;
    }

    return KeyEventResult.ignored;
  }

  List<FocusNode> get _topControlNodes => [_exitFocus];

  List<FocusNode> get _bottomControlNodes => [
        _previousFocus,
        if (!widget.isLive) _rewindFocus,
        if (!widget.isLive) _playPauseFocus,
        if (!widget.isLive) _forwardFocus,
        _nextFocus,
        if (_canShowLiveChannels) _channelsFocus,
        if (_canShowSeriesEpisodes) _episodesFocus,
        _subtitlesFocus,
        _audioFocus,
        _aspectFocus,
      ];

  FocusNode get _preferredTopFocus => _exitFocus;

  FocusNode get _preferredBottomFocus =>
      widget.isLive ? _nextFocus : _playPauseFocus;

  FocusNode? _focusedControlNode() {
    for (final node in [
      ..._topControlNodes,
      ..._bottomControlNodes,
      _progressFocus,
    ]) {
      if (node.hasFocus || node.hasPrimaryFocus) return node;
    }
    return null;
  }

  void _focusControl(FocusNode node) {
    _showControls();
    node.requestFocus();
    Logger.info('player_focus=${node.debugLabel ?? 'control'}');
  }

  bool _moveWithinRow(List<FocusNode> row, FocusNode current, int delta) {
    final index = row.indexOf(current);
    if (index < 0) return false;
    final nextIndex = (index + delta).clamp(0, row.length - 1).toInt();
    _focusControl(row[nextIndex]);
    return true;
  }

  bool _handleControlNavigation(LogicalKeyboardKey key) {
    if (!_controlsVisible) return false;
    if (key != LogicalKeyboardKey.arrowUp &&
        key != LogicalKeyboardKey.arrowDown &&
        key != LogicalKeyboardKey.arrowLeft &&
        key != LogicalKeyboardKey.arrowRight) {
      return false;
    }

    final current = _focusedControlNode();
    if (current == null) {
      // Visible VOD controls must respond immediately even while the native
      // platform view is mounting, before the user ever presses OK.
      if (!_episodeShelfVisible && !widget.isLive) {
        _focusControl(_preferredBottomFocus);
        return true;
      }
      return false;
    }
    if (current == _progressFocus) return false;

    final topIndex = _topControlNodes.indexOf(current);
    if (topIndex >= 0) {
      // El orden visual es: fila superior -> barra de progreso -> fila
      // inferior. Bajar desde arriba debe ir a la barra de progreso primero
      // (si existe) en vez de saltarsela e ir directo a la fila inferior.
      if (key == LogicalKeyboardKey.arrowDown) {
        _focusControl(!widget.isLive ? _progressFocus : _preferredBottomFocus);
        return true;
      }
      if (key == LogicalKeyboardKey.arrowLeft ||
          key == LogicalKeyboardKey.arrowRight ||
          key == LogicalKeyboardKey.arrowUp) {
        return true;
      }
      return true;
    }

    final bottomIndex = _bottomControlNodes.indexOf(current);
    if (bottomIndex >= 0) {
      if (key == LogicalKeyboardKey.arrowLeft) {
        return _moveWithinRow(_bottomControlNodes, current, -1);
      }
      if (key == LogicalKeyboardKey.arrowRight) {
        return _moveWithinRow(_bottomControlNodes, current, 1);
      }
      // Subir desde la fila inferior va a la barra de progreso, que esta
      // visualmente arriba de estos botones (antes iba directo al boton de
      // salir arriba de todo, saltandosela, lo que se sentia "al reves").
      if (key == LogicalKeyboardKey.arrowUp) {
        _focusControl(!widget.isLive ? _progressFocus : _preferredTopFocus);
        return true;
      }
      if (key == LogicalKeyboardKey.arrowDown) {
        if (!widget.isLive && _canShowSeriesEpisodes) {
          _openEpisodeShelf();
        }
        // No hay nada mas abajo de esta fila: se consume la tecla sin mover
        // el foco, en vez de reaparecer en la barra de progreso (eso ahora
        // solo se alcanza subiendo, no bajando).
        return true;
      }
      return true;
    }

    return false;
  }

  void _togglePlayback() {
    if (widget.isLive) return;
    if (_automaticRecoveryBlocked) {
      _manualRetry();
      return;
    }
    if (_isPlaying) {
      _pausedAt = DateTime.now();
      _manager.pause();
      return;
    }

    final pausedAt = _pausedAt;
    _pausedAt = null;
    // Native owns the exact paused clock and Surface/decoder lifetime. Reopening
    // here used the largest historical bookmark and could race progress saving.
    if (_usesNativeEngine) {
      _manager.play();
      return;
    }
    if (pausedAt != null &&
        DateTime.now().difference(pausedAt) >= _stalePauseThreshold) {
      Logger.info(
        'resume after long pause (${DateTime.now().difference(pausedAt).inMinutes}min) '
        '-> reloading source instead of trusting the stale connection',
      );
      unawaited(_saveCurrentProgress());
      _requestOpenCurrentItem(reason: 'stale_pause_resume');
      return;
    }
    _manager.play();
  }

  Future<void> _seekToPosition(Duration target) async {
    if (widget.isLive || _duration <= Duration.zero) return;
    _seekCommitTimer?.cancel();
    _queuedSeekTarget = null;
    _queuedSeekSeconds = 0;
    final clamped = Duration(
      milliseconds:
          target.inMilliseconds.clamp(0, _duration.inMilliseconds).toInt(),
    );
    _lastKnownVodPosition = clamped;
    _lastKnownVodPositionIndex = _currentIndex;
    if (mounted && _ownsPlayback) {
      setState(() {
        _isSeeking = true;
        _position = clamped;
      });
    }
    try {
      await _manager.seek(clamped);
      await _saveCurrentProgress();
    } finally {
      if (mounted && _ownsPlayback) setState(() => _isSeeking = false);
    }
  }

  Future<void> _commitQueuedSeek() async {
    _seekCommitTimer?.cancel();
    _seekCommitTimer = null;
    final pending = _queuedSeekTarget;
    _queuedSeekTarget = null;
    _queuedSeekSeconds = 0;
    if (pending == null) return;
    try {
      await _manager.seek(pending);
      await _saveCurrentProgress();
    } finally {
      if (mounted && _ownsPlayback && _queuedSeekTarget == null) {
        setState(() => _isSeeking = false);
      }
    }
  }

  void _queueRelativeSeek(
    Duration delta, {
    bool showOverlay = true,
    Duration commitDelay = _buttonSeekCommitDelay,
  }) {
    if (widget.isLive) return;
    _showControls();
    final base = _queuedSeekTarget ?? _position;
    final maxMs = _duration.inMilliseconds;
    final rawMs = base.inMilliseconds + delta.inMilliseconds;
    final targetMs = maxMs > 0
        ? rawMs.clamp(0, maxMs).toInt()
        : rawMs.clamp(0, 1 << 62).toInt();
    final target = Duration(milliseconds: targetMs);
    final appliedSeconds = (target - base).inSeconds;
    if (appliedSeconds == 0) return;

    _queuedSeekTarget = target;
    _queuedSeekSeconds += appliedSeconds;
    final prefix = _queuedSeekSeconds > 0 ? '+' : '';
    if (!showOverlay) {
      _seekOverlayTimer?.cancel();
    }
    if (mounted && _ownsPlayback) {
      setState(() {
        _position = target;
        _isSeeking = true;
        _seekOverlayText = showOverlay ? '$prefix$_queuedSeekSeconds s' : null;
      });
    }

    if (showOverlay) {
      _seekOverlayTimer?.cancel();
      _seekOverlayTimer = Timer(const Duration(milliseconds: 900), () {
        if (mounted && _ownsPlayback) setState(() => _seekOverlayText = null);
      });
    }
    _seekCommitTimer?.cancel();
    _seekCommitTimer = Timer(
      commitDelay,
      () => unawaited(_commitQueuedSeek()),
    );
  }

  void _seekForward30() => _queueRelativeSeek(const Duration(seconds: 30));

  void _seekBackward30() => _queueRelativeSeek(const Duration(seconds: -30));

  KeyEventResult _handleProgressKey(KeyEvent event) {
    if (widget.isLive) return KeyEventResult.ignored;

    final key = event.logicalKey;
    final isLeft = key == LogicalKeyboardKey.arrowLeft;
    final isRight = key == LogicalKeyboardKey.arrowRight;
    if (event is KeyUpEvent && (isLeft || isRight)) {
      unawaited(_commitQueuedSeek());
      _restartControlsHideTimer();
      return KeyEventResult.handled;
    }
    if (event is! KeyDownEvent && event is! KeyRepeatEvent) {
      return KeyEventResult.ignored;
    }
    if (isLeft) {
      _queueRelativeSeek(
        const Duration(seconds: -10),
        showOverlay: false,
        commitDelay: _progressSeekCommitDelay,
      );
      return KeyEventResult.handled;
    }
    if (isRight) {
      _queueRelativeSeek(
        _progressScrubStep,
        showOverlay: false,
        commitDelay: _progressSeekCommitDelay,
      );
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.mediaRewind) {
      _seekBackward30();
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.mediaFastForward) {
      _seekForward30();
      return KeyEventResult.handled;
    }
    // La barra de progreso esta entre la fila superior (salir) y la
    // inferior (play/pausa, etc). Subir sigue subiendo hacia la fila
    // superior; bajar regresa a la fila inferior de donde se vino.
    if (key == LogicalKeyboardKey.arrowUp) {
      _focusControl(_preferredTopFocus);
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.arrowDown) {
      _focusControl(_preferredBottomFocus);
      return KeyEventResult.handled;
    }
    return KeyEventResult.ignored;
  }

  void _manualRetry() {
    final intent = _intents.begin(_currentIndex);
    _intents.markApplied(intent);
    _resetChannelRetry();
    _requestOpenCurrentItem(reason: 'manual_retry');
  }

  Future<void> _cycleAspectMode() async {
    final next = (_aspectMode + 1) % _aspectModes.length;
    setState(() => _aspectMode = next);
    try {
      await _manager.setResizeMode(_aspectModes[next]);
      Logger.info('aspectMode=${_aspectModes[next]}');
    } catch (e) {
      Logger.warn('setResizeMode failed: $e');
    }
  }

  BoxFit get _videoFit {
    switch (_aspectModes[_aspectMode]) {
      case 'aspect_fill':
        return BoxFit.cover;
      case 'match_parent':
        return BoxFit.fill;
      case '16_9':
      case '4_3':
        return BoxFit.fill;
      default:
        return BoxFit.contain;
    }
  }

  Future<void> _showAudioTracks() => _showTrackPanel(subtitles: false);

  Future<void> _showSubtitleTracks() => _showTrackPanel(subtitles: true);

  Future<void> _showTrackPanel({required bool subtitles}) async {
    if (_transientPanelVisible) return;
    _transientPanelVisible = true;
    _controlsHideTimer?.cancel();
    final epoch = _channelSwitchEpoch;
    final manager = _manager;
    try {
      final tracks = prepareTrackOptions(
        subtitles
            ? await manager.getSubtitleTracks()
            : await manager.getAudioTracks(),
        fallbackPrefix: subtitles ? 'Subtítulo' : 'Audio',
      );
      if (!mounted || !_ownsPlayback || epoch != _channelSwitchEpoch) return;
      if (!subtitles && tracks.isEmpty) {
        _showPlayerHint('El contenido no reporta pistas de audio');
        return;
      }
      await showModalBottomSheet<void>(
        context: context,
        isScrollControlled: true,
        backgroundColor: const Color(0xFF111111),
        builder: (_) => PlayerTrackSheet(
          title: subtitles ? 'Subtítulos' : 'Pistas de audio',
          tracks: tracks,
          subtitles: subtitles,
          subtitleScale: _subtitleScale,
          onSubtitleScaleChanged: (scale) async {
            if (mounted && _ownsPlayback && epoch == _channelSwitchEpoch) {
              await _setSubtitleScale(scale);
            }
          },
          onTrackSelected: (id) async {
            // A queued selection belongs only to this playback, even if the
            // sheet closes while the native operation is still completing.
            if (!mounted || !_ownsPlayback || epoch != _channelSwitchEpoch)
              return;
            if (subtitles) {
              await manager.selectSubtitleTrack(id);
            } else if (id != null) {
              await manager.selectAudioTrack(id);
            }
          },
        ),
      );
    } catch (error) {
      Logger.warn('Track panel failed: $error');
      if (mounted && _ownsPlayback)
        _showPlayerHint('No se pudieron consultar las pistas');
    } finally {
      _transientPanelVisible = false;
      if (mounted && _ownsPlayback) {
        _showControls();
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (!mounted || !_ownsPlayback || _transientPanelVisible) return;
          (subtitles ? _subtitlesFocus : _audioFocus).requestFocus();
        });
      }
    }
  }

  Future<void> _showLiveChannels({
    Alignment alignment = Alignment.center,
  }) async {
    if (!_canShowLiveChannels) return;
    _showControls();
    _transientPanelVisible = true;

    final pickedIndex = await showGeneralDialog<int>(
      context: context,
      barrierDismissible: true,
      barrierLabel: 'Cerrar canales',
      barrierColor: Colors.black.withValues(alpha: 0.20),
      transitionDuration: const Duration(milliseconds: 210),
      pageBuilder: (dialogContext, _, __) {
        final width = MediaQuery.sizeOf(dialogContext).width;
        final height = MediaQuery.sizeOf(dialogContext).height;
        final isTvPanel = _isTvUi(dialogContext);
        final panelWidth = isTvPanel
            ? (width * 0.38).clamp(420.0, 560.0).toDouble()
            : width < 520
                ? width * 0.86
                : 460.0;
        final panelHeight = isTvPanel
            ? (height * 0.72).clamp(360.0, 620.0).toDouble()
            : (height * 0.70).clamp(320.0, 560.0).toDouble();
        final rowHeight = isTvPanel ? 46.0 : 50.0;
        final initialOffset = (_currentIndex * rowHeight - 160).clamp(
          0.0,
          double.infinity,
        );
        final scrollController = ScrollController(
          initialScrollOffset: initialOffset,
        );

        return BackdropFilter(
          filter: ImageFilter.blur(sigmaX: 16, sigmaY: 16),
          child: Align(
            alignment: alignment,
            child: SafeArea(
              child: Padding(
                padding: EdgeInsets.all(isTvPanel ? 14 : 8),
                child: Material(
                  color: Colors.transparent,
                  child: Container(
                    width: panelWidth,
                    height: panelHeight,
                    clipBehavior: Clip.antiAlias,
                    decoration: BoxDecoration(
                      color: const Color(0xA814171C),
                      borderRadius: BorderRadius.circular(18),
                      border: Border.all(
                        color: AppColors.accent.withValues(alpha: 0.24),
                      ),
                      boxShadow: [
                        BoxShadow(
                          color: Colors.black.withValues(alpha: 0.34),
                          blurRadius: 32,
                          offset: const Offset(0, 12),
                        ),
                      ],
                    ),
                    child: ListView.builder(
                      controller: scrollController,
                      padding: const EdgeInsets.fromLTRB(10, 12, 10, 56),
                      itemCount: _playlist.length + 1,
                      itemBuilder: (_, index) {
                        if (index >= _playlist.length) {
                          return const _PlayerListEndMarker();
                        }
                        final item = _playlist[index];
                        final selected = index == _currentIndex;
                        return Padding(
                          padding: const EdgeInsets.only(bottom: 6),
                          child: Material(
                            color: Colors.transparent,
                            child: ListTile(
                              autofocus: selected,
                              dense: true,
                              visualDensity: VisualDensity.compact,
                              shape: RoundedRectangleBorder(
                                borderRadius: BorderRadius.circular(12),
                                side: BorderSide(
                                  color: selected
                                      ? AppColors.accent.withValues(alpha: 0.58)
                                      : Colors.white.withValues(
                                          alpha: 0.08,
                                        ),
                                ),
                              ),
                              tileColor: Colors.white.withValues(
                                alpha: 0.04,
                              ),
                              selectedTileColor:
                                  AppColors.accent.withValues(alpha: 0.14),
                              leading: Container(
                                width: 42,
                                height: 30,
                                alignment: Alignment.center,
                                decoration: BoxDecoration(
                                  color: selected
                                      ? AppColors.accent
                                      : Colors.white.withValues(
                                          alpha: 0.08,
                                        ),
                                  borderRadius: BorderRadius.circular(9),
                                ),
                                child: Text(
                                  '${index + 1}',
                                  maxLines: 1,
                                  style: TextStyle(
                                    color: selected
                                        ? Colors.black
                                        : Colors.white70,
                                    fontSize: 12,
                                    fontWeight: FontWeight.w900,
                                  ),
                                ),
                              ),
                              title: Text(
                                item['title'] ?? 'Canal',
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(
                                  color: Colors.white,
                                  fontSize: isTvPanel ? 13.5 : 14,
                                  fontWeight: selected
                                      ? FontWeight.w900
                                      : FontWeight.w600,
                                ),
                              ),
                              trailing: AnimatedContainer(
                                duration: const Duration(milliseconds: 140),
                                width: 30,
                                height: 30,
                                decoration: BoxDecoration(
                                  shape: BoxShape.circle,
                                  color: selected
                                      ? AppColors.accent
                                      : Colors.white.withValues(
                                          alpha: 0.06,
                                        ),
                                  border: Border.all(
                                    color: selected
                                        ? Colors.white.withValues(
                                            alpha: 0.74,
                                          )
                                        : Colors.white.withValues(
                                            alpha: 0.16,
                                          ),
                                  ),
                                ),
                                child: Icon(
                                  Icons.play_arrow_rounded,
                                  color:
                                      selected ? Colors.black : Colors.white38,
                                  size: 20,
                                ),
                              ),
                              selected: selected,
                              onTap: () =>
                                  Navigator.of(dialogContext).pop(index),
                            ),
                          ),
                        );
                      },
                    ),
                  ),
                ),
              ),
            ),
          ),
        );
      },
      transitionBuilder: (_, animation, __, child) {
        final curved = CurvedAnimation(
          parent: animation,
          curve: Curves.easeOutCubic,
          reverseCurve: Curves.easeInCubic,
        );
        return FadeTransition(
          opacity: curved,
          child: ScaleTransition(
            scale: Tween<double>(begin: 0.94, end: 1).animate(curved),
            child: child,
          ),
        );
      },
    ).whenComplete(() {
      _transientPanelVisible = false;
      if (mounted && _ownsPlayback) _restartControlsHideTimer();
    });

    if (!mounted ||
        !_ownsPlayback ||
        pickedIndex == null ||
        pickedIndex == _currentIndex) {
      return;
    }
    _openPlaylistIndex(pickedIndex, reason: 'live_channel_picker');
  }

  void _openEpisodeShelf() {
    if (!_canShowSeriesEpisodes) return;
    setState(() {
      _controlsVisible = true;
      _episodeShelfVisible = true;
    });
    _controlsHideTimer?.cancel();
  }

  void _closeEpisodeShelf() {
    if (!mounted || !_ownsPlayback) return;
    setState(() => _episodeShelfVisible = false);
    _episodesFocus.requestFocus();
    _restartControlsHideTimer();
  }

  void _toggleEpisodeShelf() {
    if (!_canShowSeriesEpisodes) return;
    if (_episodeShelfVisible) {
      _closeEpisodeShelf();
    } else {
      _openEpisodeShelf();
    }
  }

  Widget _buildEpisodeShelf(bool tvUi) => PlayerEpisodeShelf(
        playlist: _playlist,
        currentIndex: _currentIndex,
        tvUi: tvUi,
        onInteraction: () => _controlsHideTimer?.cancel(),
        onExit: _closeEpisodeShelf,
        onSelected: (index) {
          _closeEpisodeShelf();
          if (index != _currentIndex) {
            unawaited(_openPlaylistIndex(index, reason: 'episode_shelf'));
          }
        },
      );

  Future<bool> _waitUntilPlaying({
    Duration timeout = const Duration(seconds: 8),
  }) async {
    if (_isPlaying) return true;
    try {
      final ready = await _manager.playingStream
          .firstWhere((p) => p == true)
          .timeout(timeout);
      return ready;
    } catch (_) {
      return false;
    }
  }

  Future<void> _seekToSavedProgress(Duration position) async {
    await _waitUntilPlaying(timeout: const Duration(seconds: 4));
    if (!mounted || !_ownsPlayback) return;
    await Future.delayed(const Duration(milliseconds: 100));
    if (!mounted || !_ownsPlayback) return;
    try {
      await _manager.seek(position);
    } finally {
      _resumeSeekApplied = true;
      _pendingResumePosition = null;
      if (mounted && _ownsPlayback) setState(() => _position = position);
    }
  }

  Widget _buildChannelBadge(bool tvUi) {
    final title = (_currentMeta['title'] ?? widget.title).trim();
    final imageUrl = _currentMeta['imageUrl'] ?? '';
    final channelNumber = (_currentMeta['num'] ?? '').trim();
    return Positioned(
      left: tvUi ? 44 : 18,
      top: tvUi ? 28 : 18,
      child: IgnorePointer(
        child: AnimatedOpacity(
          opacity: _channelBadgeVisible ? 1 : 0,
          duration: const Duration(milliseconds: 220),
          curve: Curves.easeOut,
          child: AnimatedSlide(
            offset: _channelBadgeVisible ? Offset.zero : const Offset(-0.04, 0),
            duration: const Duration(milliseconds: 220),
            curve: Curves.easeOut,
            child: ConstrainedBox(
              constraints: BoxConstraints(maxWidth: tvUi ? 380 : 320),
              child: Container(
                padding: const EdgeInsets.fromLTRB(10, 10, 18, 10),
                decoration: BoxDecoration(
                  color: const Color(0xCC0A0A0A),
                  borderRadius: BorderRadius.circular(13),
                  border: Border.all(
                    color: Colors.white.withValues(alpha: 0.12),
                    width: 1,
                  ),
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    // Numero de canal reportado por el servidor, bien
                    // legible como en los reproductores clasicos de TV.
                    if (channelNumber.isNotEmpty) ...[
                      Text(
                        channelNumber,
                        style: const TextStyle(
                          color: AppColors.accent,
                          fontSize: 20,
                          fontWeight: FontWeight.w900,
                          letterSpacing: 0.5,
                        ),
                      ),
                      const SizedBox(width: 10),
                    ],
                    if (imageUrl.isNotEmpty) ...[
                      ClipRRect(
                        borderRadius: BorderRadius.circular(8),
                        child: SizedBox(
                          width: 38,
                          height: 38,
                          child: CachedImage(
                            url: imageUrl,
                            fit: BoxFit.contain,
                            liveLogo: true,
                          ),
                        ),
                      ),
                      const SizedBox(width: 10),
                    ],
                    Flexible(
                      child: Text(
                        title,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          color: Colors.white,
                          fontSize: 16,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildEndRecommendations(bool tvUi) => Positioned(
        left: 10,
        right: 10,
        bottom: 10,
        height: PlayerRecommendations.panelHeight(MediaQuery.sizeOf(context)),
        child: PlayerRecommendations(
          playlist: _playlist,
          currentIndex: _currentIndex,
          tvUi: tvUi,
          isSeries: _currentItemType == 'series',
          preEnd: _preEndPromptActive,
          countdown: _nextEpisodeCountdown,
          focusNode: _nextPromptFocus,
          onInteraction: _pauseNextAutoAdvance,
          onCancel: _cancelNextEpisodePrompt,
          onSelected: (index) {
            _nextEpisodeTimer?.cancel();
            _nextEpisodeTimer = null;
            unawaited(_activatePlaylistIndex(index,
                reason: 'end_recommendation_selected', saveProgress: false));
          },
        ),
      );

  @override
  Widget build(BuildContext context) {
    final tvUi = _isTvUi(context);
    final viewport = MediaQuery.sizeOf(context);
    final showEndPanel = _nextEpisodePromptVisible && !_inPictureInPicture;
    final endPanelHeight = PlayerRecommendations.panelHeight(viewport);
    final horizontalPadding = tvUi ? 44.0 : 18.0;

    Widget controlsOverlay(Widget child) {
      return IgnorePointer(
        ignoring: !_controlsVisible || showEndPanel || _hasError,
        child: ExcludeFocus(
          excluding: !_controlsVisible || showEndPanel || _hasError,
          child: AnimatedOpacity(
            opacity: _controlsVisible && !showEndPanel && !_hasError ? 1 : 0,
            duration: const Duration(milliseconds: 180),
            child: child,
          ),
        ),
      );
    }

    Widget ordered(double order, Widget child) {
      return FocusTraversalOrder(order: NumericFocusOrder(order), child: child);
    }

    return PopScope(
      canPop: !_transientPanelVisible &&
          !_nextEpisodePromptVisible &&
          (_hasError || (!_controlsVisible && !_episodeShelfVisible)),
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) {
          if (_nextEpisodePromptVisible) {
            _cancelNextEpisodePrompt();
          } else {
            _hideControlsForBack();
          }
        }
      },
      child: Scaffold(
        backgroundColor: Colors.black,
        body: Focus(
          focusNode: _playerFocus,
          autofocus: true,
          onKeyEvent: (node, event) => _handlePlayerKey(context, node, event),
          child: MouseRegion(
            onHover: (_) => _showControls(),
            child: GestureDetector(
              behavior: HitTestBehavior.translucent,
              onTap: () => _showControls(focusFirst: _isTvUi(context)),
              child: FocusTraversalGroup(
                policy: OrderedTraversalPolicy(),
                child: Stack(
                  fit: StackFit.expand,
                  children: [
                    AnimatedAlign(
                      duration: _usesNativeEngine
                          ? Duration.zero
                          : const Duration(milliseconds: 260),
                      curve: Curves.easeOutCubic,
                      alignment:
                          showEndPanel ? Alignment.topCenter : Alignment.center,
                      child: AnimatedContainer(
                        // A native SurfaceView resize on every animation frame
                        // repeatedly reconfigures the hardware output surface.
                        duration: _usesNativeEngine
                            ? Duration.zero
                            : const Duration(milliseconds: 260),
                        curve: Curves.easeOutCubic,
                        width: viewport.width,
                        height: showEndPanel
                            ? viewport.height - endPanelHeight - 26
                            : viewport.height,
                        margin: showEndPanel
                            ? const EdgeInsets.all(16)
                            : EdgeInsets.zero,
                        clipBehavior: Clip.antiAlias,
                        decoration: BoxDecoration(
                          color: Colors.black,
                          borderRadius: BorderRadius.circular(
                            showEndPanel ? 16 : 0,
                          ),
                          border: showEndPanel
                              ? Border.all(color: Colors.white24)
                              : null,
                        ),
                        child: _usesNativeEngine
                            ? NativePlayerView(
                                resizeMode: _aspectModes[_aspectMode],
                              )
                            : (_videoController == null
                                ? const ColoredBox(color: Colors.black)
                                : Video(
                                    controller: _videoController!,
                                    controls: NoVideoControls,
                                    fit: _videoFit,
                                    subtitleViewConfiguration:
                                        SubtitleViewConfiguration(
                                      style: TextStyle(
                                        height: 1.4,
                                        fontSize: 32 * _subtitleScale,
                                        color: Colors.white,
                                        backgroundColor:
                                            const Color(0xAA000000),
                                      ),
                                    ),
                                  )),
                      ),
                    ),
                    if (_seekOverlayText != null && !_inPictureInPicture)
                      Center(
                        child: IgnorePointer(
                          child: AnimatedContainer(
                            duration: const Duration(milliseconds: 120),
                            padding: const EdgeInsets.symmetric(
                              horizontal: 22,
                              vertical: 12,
                            ),
                            decoration: BoxDecoration(
                              color: const Color(0xD9101115),
                              borderRadius: BorderRadius.circular(18),
                              border: Border.all(color: Colors.white24),
                            ),
                            child: Text(
                              _seekOverlayText!,
                              style: TextStyle(
                                color: Colors.white,
                                fontSize: tvUi ? 24 : 19,
                                fontWeight: FontWeight.w900,
                              ),
                            ),
                          ),
                        ),
                      ),
                    if (_isBuffering && !_hasError) ...[
                      Container(color: Colors.black38),
                      Center(
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            PlayerBufferingIndicator(
                              reducedMotion: tvUi ||
                                  DeviceMode.isLowResourceDevice ||
                                  MediaQuery.disableAnimationsOf(context),
                            ),
                            if (_lastError != null) ...[
                              const SizedBox(height: 14),
                              Padding(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 24,
                                ),
                                child: Text(
                                  _lastError!,
                                  textAlign: TextAlign.center,
                                  style: const TextStyle(
                                    color: Colors.white,
                                    fontSize: 15,
                                    fontWeight: FontWeight.w600,
                                  ),
                                ),
                              ),
                            ],
                          ],
                        ),
                      ),
                    ],
                    if (_hasError) ...[
                      Container(color: Colors.black54),
                      Center(
                        child: Padding(
                          padding: const EdgeInsets.symmetric(horizontal: 24),
                          child: ConstrainedBox(
                            constraints: const BoxConstraints(maxWidth: 520),
                            child: DecoratedBox(
                              decoration: BoxDecoration(
                                color: const Color(0xE6101420),
                                borderRadius: BorderRadius.circular(22),
                                border: Border.all(
                                  color: Colors.white.withValues(alpha: 0.14),
                                ),
                                boxShadow: [
                                  BoxShadow(
                                    color: Colors.black.withValues(alpha: 0.35),
                                    blurRadius: 24,
                                    offset: const Offset(0, 12),
                                  ),
                                ],
                              ),
                              child: Padding(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 24,
                                  vertical: 22,
                                ),
                                child: Column(
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    Icon(
                                      widget.isLive
                                          ? Icons.cloud_off_rounded
                                          : Icons.error_outline_rounded,
                                      color: AppColors.accent,
                                      size: 34,
                                    ),
                                    const SizedBox(height: 12),
                                    Text(
                                      _lastError ?? 'Error desconocido',
                                      textAlign: TextAlign.center,
                                      style: const TextStyle(
                                        color: Colors.white,
                                        fontSize: 15,
                                        height: 1.35,
                                        fontWeight: FontWeight.w600,
                                      ),
                                    ),
                                    const SizedBox(height: 16),
                                    ElevatedButton.icon(
                                      autofocus: true,
                                      onPressed: _manualRetry,
                                      icon: const Icon(Icons.refresh_rounded),
                                      label: Text(
                                        widget.isLive
                                            ? 'Recargar canal'
                                            : 'Reintentar',
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                            ),
                          ),
                        ),
                      ),
                    ],
                    if (showEndPanel) _buildEndRecommendations(tvUi),
                    if (widget.isLive && !_inPictureInPicture)
                      _buildChannelBadge(tvUi),
                    if (_subtitleText.trim().isNotEmpty)
                      Positioned(
                        left: 80,
                        right: 80,
                        bottom: showEndPanel
                            ? endPanelHeight + 28
                            : _controlsVisible
                                ? (tvUi ? 150 : 112)
                                : 50,
                        child: IgnorePointer(
                          child: Center(
                            child: DecoratedBox(
                              decoration: BoxDecoration(
                                color: Colors.black.withValues(alpha: 0.78),
                                borderRadius: BorderRadius.circular(6),
                              ),
                              child: Padding(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 12,
                                  vertical: 6,
                                ),
                                child: Text(
                                  _subtitleText,
                                  textAlign: TextAlign.center,
                                  style: TextStyle(
                                    color: Colors.white,
                                    fontSize: (tvUi ? 22 : 17) * _subtitleScale,
                                    fontWeight: FontWeight.w700,
                                    height: 1.2,
                                  ),
                                ),
                              ),
                            ),
                          ),
                        ),
                      ),
                    controlsOverlay(
                      Container(
                        decoration: const BoxDecoration(
                          gradient: LinearGradient(
                            begin: Alignment.topCenter,
                            end: Alignment.bottomCenter,
                            stops: [0, 0.34, 0.62, 1],
                            colors: [
                              Color(0x8A000000),
                              Color(0x00000000),
                              Color(0x30000000),
                              Color(0xE9000000),
                            ],
                          ),
                        ),
                        child: SafeArea(
                          child: Padding(
                            padding: EdgeInsets.fromLTRB(
                              horizontalPadding,
                              tvUi ? 22 : 12,
                              horizontalPadding,
                              tvUi ? 30 : 18,
                            ),
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.stretch,
                              children: [
                                Row(
                                  children: [
                                    ordered(
                                      1,
                                      _youtubeControlButton(
                                        focusNode: _exitFocus,
                                        icon: Icons.arrow_back_rounded,
                                        tooltip: 'Salir',
                                        onPressed: () =>
                                            Navigator.of(context).pop(),
                                        transparent: true,
                                      ),
                                    ),
                                    const SizedBox(width: 14),
                                    Expanded(
                                      child: Text(
                                        _currentMeta['title'] ?? widget.title,
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                        style: TextStyle(
                                          color: Colors.white,
                                          fontSize: tvUi ? 22 : 17,
                                          fontWeight: FontWeight.w700,
                                          shadows: const [
                                            Shadow(
                                              color: Colors.black,
                                              blurRadius: 8,
                                            ),
                                          ],
                                        ),
                                      ),
                                    ),
                                  ],
                                ),
                                const Spacer(),
                                if (!widget.isLive)
                                  ordered(
                                    30,
                                    Focus(
                                      focusNode: _progressFocus,
                                      onFocusChange: (hasFocus) {
                                        if (mounted && _ownsPlayback) {
                                          setState(
                                            () =>
                                                _progressBarFocused = hasFocus,
                                          );
                                        }
                                        if (!hasFocus &&
                                            _queuedSeekTarget != null) {
                                          unawaited(_commitQueuedSeek());
                                        }
                                      },
                                      onKeyEvent: (_, event) =>
                                          _handleProgressKey(event),
                                      child: SliderTheme(
                                        data: SliderTheme.of(context).copyWith(
                                          activeTrackColor: AppColors.accent,
                                          inactiveTrackColor: Colors.white54,
                                          thumbColor: _progressBarFocused
                                              ? Colors.white
                                              : AppColors.accent,
                                          overlayColor: _progressBarFocused
                                              ? Colors.white.withValues(
                                                  alpha: 0.28,
                                                )
                                              : AppColors.accentGlow,
                                          trackHeight: tvUi ? 4 : 3,
                                          thumbShape: RoundSliderThumbShape(
                                            enabledThumbRadius:
                                                _progressBarFocused
                                                    ? (tvUi ? 11 : 9)
                                                    : (tvUi ? 7 : 6),
                                            elevation:
                                                _progressBarFocused ? 6 : 1,
                                          ),
                                        ),
                                        child: Slider(
                                          value: _duration.inMilliseconds > 0
                                              ? (_position.inMilliseconds /
                                                      _duration.inMilliseconds)
                                                  .clamp(0.0, 1.0)
                                              : 0.0,
                                          onChangeStart: (_) {
                                            _showControls();
                                            setState(() => _isSeeking = true);
                                          },
                                          onChanged:
                                              _duration.inMilliseconds <= 0
                                                  ? null
                                                  : (value) {
                                                      _showControls();
                                                      setState(() {
                                                        _position = Duration(
                                                          milliseconds: (value *
                                                                  _duration
                                                                      .inMilliseconds)
                                                              .round(),
                                                        );
                                                      });
                                                    },
                                          onChangeEnd: _duration
                                                      .inMilliseconds <=
                                                  0
                                              ? null
                                              : (value) {
                                                  final position = Duration(
                                                    milliseconds: (value *
                                                            _duration
                                                                .inMilliseconds)
                                                        .round(),
                                                  );
                                                  unawaited(
                                                    _seekToPosition(position),
                                                  );
                                                },
                                        ),
                                      ),
                                    ),
                                  ),
                                if (!widget.isLive)
                                  Padding(
                                    padding: const EdgeInsets.symmetric(
                                      horizontal: 4,
                                    ),
                                    child: Row(
                                      children: [
                                        Text(
                                          _formatDuration(_position),
                                          style: const TextStyle(
                                            color: Colors.white,
                                            fontWeight: FontWeight.w700,
                                          ),
                                        ),
                                        const Text(
                                          '  /  ',
                                          style: TextStyle(
                                            color: Colors.white60,
                                          ),
                                        ),
                                        Text(
                                          _formatDuration(_duration),
                                          style: const TextStyle(
                                            color: Colors.white70,
                                          ),
                                        ),
                                      ],
                                    ),
                                  ),
                                SizedBox(height: tvUi ? 18 : 12),
                                Row(
                                  children: [
                                    Expanded(
                                      flex: 4,
                                      child: _youtubeChannelInfo(tvUi),
                                    ),
                                    Expanded(
                                      flex: 3,
                                      child: FittedBox(
                                        fit: BoxFit.scaleDown,
                                        child: Row(
                                          mainAxisAlignment:
                                              MainAxisAlignment.center,
                                          children: [
                                            ordered(
                                              20,
                                              _youtubeControlButton(
                                                focusNode: _previousFocus,
                                                icon:
                                                    Icons.skip_previous_rounded,
                                                tooltip: 'Anterior',
                                                onPressed: _goPrev,
                                                transparent: true,
                                              ),
                                            ),
                                            if (!widget.isLive)
                                              ordered(
                                                21,
                                                _youtubeControlButton(
                                                  focusNode: _rewindFocus,
                                                  icon: Icons.replay_30_rounded,
                                                  tooltip:
                                                      'Regresar 30 segundos',
                                                  onPressed: _seekBackward30,
                                                  transparent: true,
                                                ),
                                              ),
                                            if (!widget.isLive)
                                              ordered(
                                                22,
                                                _youtubePrimaryButton(
                                                  focusNode: _playPauseFocus,
                                                  icon: _isPlaying
                                                      ? Icons.pause_rounded
                                                      : Icons
                                                          .play_arrow_rounded,
                                                  tooltip: _isPlaying
                                                      ? 'Pausar'
                                                      : 'Reproducir',
                                                  onPressed: _togglePlayback,
                                                ),
                                              ),
                                            if (!widget.isLive)
                                              ordered(
                                                23,
                                                _youtubeControlButton(
                                                  focusNode: _forwardFocus,
                                                  icon:
                                                      Icons.forward_30_rounded,
                                                  tooltip:
                                                      'Adelantar 30 segundos',
                                                  onPressed: _seekForward30,
                                                  transparent: true,
                                                ),
                                              ),
                                            ordered(
                                              24,
                                              _youtubeControlButton(
                                                focusNode: _nextFocus,
                                                icon: Icons.skip_next_rounded,
                                                tooltip: 'Siguiente',
                                                onPressed: _goNext,
                                                transparent: true,
                                              ),
                                            ),
                                          ],
                                        ),
                                      ),
                                    ),
                                    Expanded(
                                      flex: 4,
                                      child: Align(
                                        alignment: Alignment.centerRight,
                                        child: FittedBox(
                                          fit: BoxFit.scaleDown,
                                          alignment: Alignment.centerRight,
                                          child: Container(
                                            padding: const EdgeInsets.symmetric(
                                              horizontal: 5,
                                              vertical: 4,
                                            ),
                                            decoration: BoxDecoration(
                                              color: Colors.white.withValues(
                                                alpha: 0.16,
                                              ),
                                              borderRadius:
                                                  BorderRadius.circular(99),
                                              border: Border.all(
                                                color: Colors.white24,
                                              ),
                                            ),
                                            child: Row(
                                              mainAxisSize: MainAxisSize.min,
                                              children: [
                                                if (_canShowLiveChannels)
                                                  ordered(
                                                    9,
                                                    _youtubeControlButton(
                                                      focusNode: _channelsFocus,
                                                      icon: Icons
                                                          .playlist_play_rounded,
                                                      tooltip: 'Canales',
                                                      onPressed:
                                                          _showLiveChannels,
                                                    ),
                                                  ),
                                                if (_canShowSeriesEpisodes)
                                                  ordered(
                                                    10,
                                                    _youtubeControlButton(
                                                      focusNode: _episodesFocus,
                                                      icon: Icons
                                                          .video_library_rounded,
                                                      tooltip: 'Episodios',
                                                      onPressed:
                                                          _toggleEpisodeShelf,
                                                    ),
                                                  ),
                                                ordered(
                                                  11,
                                                  _youtubeControlButton(
                                                    focusNode: _subtitlesFocus,
                                                    icon: Icons
                                                        .closed_caption_rounded,
                                                    tooltip: 'Subtitulos',
                                                    onPressed:
                                                        _showSubtitleTracks,
                                                  ),
                                                ),
                                                ordered(
                                                  12,
                                                  _youtubeControlButton(
                                                    focusNode: _audioFocus,
                                                    icon: Icons
                                                        .audiotrack_rounded,
                                                    tooltip: 'Audio',
                                                    onPressed: _showAudioTracks,
                                                  ),
                                                ),
                                                ordered(
                                                  13,
                                                  _youtubeControlButton(
                                                    focusNode: _aspectFocus,
                                                    icon: Icons
                                                        .aspect_ratio_rounded,
                                                    tooltip: _aspectLabels[
                                                        _aspectMode],
                                                    onPressed: () => unawaited(
                                                      _cycleAspectMode(),
                                                    ),
                                                  ),
                                                ),
                                                if (DesktopWindowService
                                                    .supported)
                                                  ordered(
                                                    14,
                                                    ValueListenableBuilder<
                                                        bool>(
                                                      valueListenable:
                                                          DesktopWindowService
                                                              .fullscreen,
                                                      builder:
                                                          (context, full, _) =>
                                                              IconButton(
                                                        tooltip: full
                                                            ? 'Salir de pantalla completa (Esc)'
                                                            : 'Pantalla completa (F11)',
                                                        icon: Icon(full
                                                            ? Icons
                                                                .fullscreen_exit_rounded
                                                            : Icons
                                                                .fullscreen_rounded),
                                                        color: Colors.white,
                                                        onPressed: () => unawaited(
                                                            DesktopWindowService
                                                                .toggle()),
                                                      ),
                                                    ),
                                                  ),
                                              ],
                                            ),
                                          ),
                                        ),
                                      ),
                                    ),
                                  ],
                                ),
                                if (_canShowSeriesEpisodes &&
                                    _episodeShelfVisible) ...[
                                  SizedBox(height: tvUi ? 10 : 7),
                                  SizedBox(
                                    height: tvUi ? 132 : 110,
                                    child: _buildEpisodeShelf(tvUi),
                                  ),
                                ],
                              ],
                            ),
                          ),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _youtubeChannelInfo(bool tvUi) {
    final channelNumber = (_currentMeta['num'] ?? '').trim();
    return Row(
      children: [
        // Numero de canal del servidor, visible tambien en la UI del player.
        if (widget.isLive && channelNumber.isNotEmpty) ...[
          Text(
            channelNumber,
            style: TextStyle(
              color: AppColors.accent,
              fontSize: tvUi ? 24 : 19,
              fontWeight: FontWeight.w900,
              letterSpacing: 0.5,
            ),
          ),
          const SizedBox(width: 10),
        ],
        Container(
          width: tvUi ? 52 : 42,
          height: tvUi ? 52 : 42,
          padding: const EdgeInsets.all(5),
          decoration: BoxDecoration(
            color: Colors.black54,
            shape: BoxShape.circle,
            border: Border.all(color: Colors.white38),
          ),
          child: ClipOval(child: _currentChannelLogo()),
        ),
        const SizedBox(width: 12),
        Expanded(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                _currentMeta['title'] ?? widget.title,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  color: Colors.white,
                  fontSize: tvUi ? 16 : 14,
                  fontWeight: FontWeight.w800,
                ),
              ),
              const SizedBox(height: 3),
              Text(
                widget.isLive
                    ? (channelNumber.isNotEmpty
                        ? 'NEXO  •  Canal $channelNumber  •  En vivo'
                        : 'NEXO  •  En vivo')
                    : (_currentItemType == 'series'
                        ? 'NEXO  •  Episodio ${_currentIndex + 1}'
                        : 'NEXO  •  Pelicula'),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(
                  color: Colors.white70,
                  fontSize: 12,
                  fontWeight: FontWeight.w600,
                ),
              ),
              if (_videoQualityLabel.isNotEmpty)
                Text(
                  _videoQualityLabel,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    color: Color(0xFF8FEAF3),
                    fontSize: 11,
                    fontWeight: FontWeight.w700,
                  ),
                ),
            ],
          ),
        ),
      ],
    );
  }

  Widget _currentChannelLogo() {
    final imageUrl = (_currentMeta['imageUrl'] ?? '').trim();
    if (imageUrl.isEmpty) {
      return const ColoredBox(
        color: AppColors.accentBg,
        child: Icon(Icons.live_tv_rounded, color: AppColors.accent),
      );
    }
    return Image.network(
      imageUrl,
      fit: BoxFit.cover,
      cacheWidth: 128,
      cacheHeight: 128,
      errorBuilder: (_, __, ___) => const ColoredBox(
        color: AppColors.accentBg,
        child: Icon(Icons.live_tv_rounded, color: AppColors.accent),
      ),
    );
  }

  Widget _youtubePrimaryButton({
    required IconData icon,
    required String tooltip,
    required VoidCallback onPressed,
    required FocusNode focusNode,
  }) {
    final tvUi = _isTvUi(context);
    final size = tvUi ? 62.0 : 52.0;
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 6),
      child: Tooltip(
        message: tooltip,
        child: IconButton(
          focusNode: focusNode,
          onPressed: () {
            _showControls();
            onPressed();
          },
          style: ButtonStyle(
            fixedSize: WidgetStatePropertyAll(Size.square(size)),
            backgroundColor: WidgetStateProperty.resolveWith(
              (states) => states.contains(WidgetState.focused)
                  ? AppColors.accent
                  : Colors.white,
            ),
            foregroundColor: const WidgetStatePropertyAll(Colors.black),
            shape: const WidgetStatePropertyAll(CircleBorder()),
            side: WidgetStateProperty.resolveWith(
              (states) => states.contains(WidgetState.focused)
                  ? const BorderSide(color: Colors.white, width: 3)
                  : BorderSide.none,
            ),
          ),
          icon: Icon(icon, size: tvUi ? 34 : 29),
        ),
      ),
    );
  }

  Widget _youtubeControlButton({
    required IconData icon,
    required String tooltip,
    required VoidCallback onPressed,
    FocusNode? focusNode,
    bool transparent = false,
  }) {
    final tvUi = _isTvUi(context);
    final size = tvUi ? 48.0 : 42.0;

    return Padding(
      padding: EdgeInsets.symmetric(horizontal: tvUi ? 2 : 1),
      child: Tooltip(
        message: tooltip,
        child: IconButton(
          focusNode: focusNode,
          onPressed: () {
            _showControls();
            onPressed();
          },
          style: ButtonStyle(
            fixedSize: WidgetStatePropertyAll(Size.square(size)),
            foregroundColor: WidgetStateProperty.resolveWith((states) {
              if (states.contains(WidgetState.focused)) {
                return Colors.black;
              }
              return Colors.white;
            }),
            backgroundColor: WidgetStateProperty.resolveWith((states) {
              if (states.contains(WidgetState.focused)) {
                return Colors.white;
              }
              return transparent ? Colors.transparent : Colors.white10;
            }),
            shape: const WidgetStatePropertyAll(CircleBorder()),
          ),
          icon: Icon(icon, size: tvUi ? 25 : 22),
        ),
      ),
    );
  }

  String _formatDuration(Duration d) {
    final mm = d.inMinutes.remainder(60).toString().padLeft(2, '0');
    final ss = d.inSeconds.remainder(60).toString().padLeft(2, '0');
    final hh = d.inHours;
    return hh > 0 ? '${hh.toString()}:$mm:$ss' : '$mm:$ss';
  }

  String _qualityLabelForResolution(int width, int height) {
    final shortSide = width < height ? width : height;
    final longSide = width > height ? width : height;
    if (shortSide >= 2160 || longSide >= 3840) return '4K UHD';
    if (shortSide >= 1440 || longSide >= 2560) return 'QHD';
    if (shortSide >= 1080 || longSide >= 1920) return 'FHD';
    if (shortSide >= 720 || longSide >= 1280) return 'HD';
    return 'SD';
  }
}

class _PlayerListEndMarker extends StatelessWidget {
  const _PlayerListEndMarker();

  @override
  Widget build(BuildContext context) {
    return const Padding(
      padding: EdgeInsets.fromLTRB(16, 18, 16, 30),
      child: Center(
        child: Text(
          'FIN',
          style: TextStyle(
            color: Colors.white38,
            fontSize: 12,
            fontWeight: FontWeight.w900,
            letterSpacing: 0,
          ),
        ),
      ),
    );
  }
}
