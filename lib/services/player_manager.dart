import 'dart:async';

import 'package:flutter/services.dart';
import 'package:media_kit/media_kit.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../utils/logger.dart';
import 'track_options.dart';
import 'playback_failure_disposition.dart';
import 'media_kit_http_failure.dart';
import '../video_engine/android_video_engine.dart';
import '../video_engine/video_engine.dart';

enum PlaybackEngineKind { none, nativeExo, mediaKit }

extension PlaybackEngineKindName on PlaybackEngineKind {
  String get id {
    switch (this) {
      case PlaybackEngineKind.nativeExo:
        return 'ijk';
      case PlaybackEngineKind.mediaKit:
        return 'mpv';
      case PlaybackEngineKind.none:
        return 'none';
    }
  }
}

class PlaybackEngineState {
  final PlaybackEngineKind activeEngine;
  final PlaybackEngineKind preferredEngine;
  final bool fallbackActive;
  final bool switchInProgress;
  final String resizeMode;
  final String? reasonCode;
  final String? reasonMessage;
  final Map<String, dynamic>? diagnostics;

  const PlaybackEngineState({
    this.activeEngine = PlaybackEngineKind.none,
    this.preferredEngine = PlaybackEngineKind.mediaKit,
    this.fallbackActive = false,
    this.switchInProgress = false,
    this.resizeMode = 'match_parent',
    this.reasonCode,
    this.reasonMessage,
    this.diagnostics,
  });

  PlaybackEngineState copyWith({
    PlaybackEngineKind? activeEngine,
    PlaybackEngineKind? preferredEngine,
    bool? fallbackActive,
    bool? switchInProgress,
    String? resizeMode,
    String? reasonCode,
    String? reasonMessage,
    Map<String, dynamic>? diagnostics,
    bool clearReason = false,
    bool clearDiagnostics = false,
  }) {
    return PlaybackEngineState(
      activeEngine: activeEngine ?? this.activeEngine,
      preferredEngine: preferredEngine ?? this.preferredEngine,
      fallbackActive: fallbackActive ?? this.fallbackActive,
      switchInProgress: switchInProgress ?? this.switchInProgress,
      resizeMode: resizeMode ?? this.resizeMode,
      reasonCode: clearReason ? null : (reasonCode ?? this.reasonCode),
      reasonMessage: clearReason ? null : (reasonMessage ?? this.reasonMessage),
      diagnostics: clearDiagnostics ? null : (diagnostics ?? this.diagnostics),
    );
  }
}

class _PlaybackOpenContext {
  final String sessionKey;
  final List<String> candidates;
  final Map<String, String>? headers;
  final bool isLive;
  final String contentType;
  final int preferredIndex;
  final Duration startPosition;
  final String? openedUrl;

  const _PlaybackOpenContext({
    required this.sessionKey,
    required this.candidates,
    required this.headers,
    required this.isLive,
    required this.contentType,
    required this.preferredIndex,
    this.startPosition = Duration.zero,
    this.openedUrl,
  });

  _PlaybackOpenContext copyWith({
    int? preferredIndex,
    String? openedUrl,
  }) {
    return _PlaybackOpenContext(
      sessionKey: sessionKey,
      candidates: candidates,
      headers: headers,
      isLive: isLive,
      contentType: contentType,
      preferredIndex: preferredIndex ?? this.preferredIndex,
      startPosition: startPosition,
      openedUrl: openedUrl ?? this.openedUrl,
    );
  }
}

class _EngineAttemptFailure {
  final String code;
  final String message;
  final bool fallbackRecommended;
  final Map<String, dynamic> diagnostics;

  const _EngineAttemptFailure({
    required this.code,
    required this.message,
    this.fallbackRecommended = false,
    this.diagnostics = const {},
  });
}

class _EngineAttemptResult {
  final String? openedUrl;
  final int? openedIndex;
  final _EngineAttemptFailure? failure;
  final bool canContinue;

  const _EngineAttemptResult.success({
    required this.openedUrl,
    required this.openedIndex,
  })  : failure = null,
        canContinue = false;

  const _EngineAttemptResult.failure({
    required this.failure,
    this.canContinue = true,
  })  : openedUrl = null,
        openedIndex = null;
}

/// PlayerManager: IJK on Android, media_kit on desktop platforms.
class PlayerManager {
  PlayerManager._();

  /// Exercises the actual manager with a controlled player transport in tests.
  PlayerManager.withPlayerForTesting(Player player) {
    _player = player;
    _mediaPlayerCreated = true;
    _initialized = true;
    _attachMediaKitBridge();
  }
  static final PlayerManager instance = PlayerManager._();
  static const bool _nativeFallbackEnabled = false;

  late Player _player;
  bool _initialized = false;
  bool _mediaPlayerCreated = false;
  bool _nativeEngineAvailable = false;

  bool _isAndroidRuntime = false;
  bool _isFireOs = false;
  bool _isAndroidTvLike = false;
  bool _isLinuxRuntime = false;

  int _openRequestId = 0;
  final _subtitlePreference = SubtitlePreference();
  int _subtitleSelectionSerial = 0;
  Future<void> _subtitleSelectionTail = Future<void>.value();
  bool _pendingOpen = false;
  bool _opening = false;
  bool _runtimeFallbackInProgress = false;
  List<String> _queuedCandidates = [];
  Map<String, String>? _queuedHeaders;
  int _preferredCandidateIndex = 0;
  bool _queuedIsLive = false;
  String _queuedContentType = 'vod';
  Duration _queuedStartPosition = Duration.zero;

  final Map<int, Completer<String?>> _completers = {};
  Timer? _debounceTimer;

  final StreamController<bool> _playingController =
      StreamController<bool>.broadcast();
  final StreamController<bool> _bufferingController =
      StreamController<bool>.broadcast();
  final StreamController<Duration> _positionController =
      StreamController<Duration>.broadcast();
  final StreamController<Duration> _durationController =
      StreamController<Duration>.broadcast();
  final StreamController<bool> _completedController =
      StreamController<bool>.broadcast();
  final StreamController<String> _subtitleController =
      StreamController<String>.broadcast();
  final StreamController<String?> _errorController =
      StreamController<String?>.broadcast();
  final StreamController<PlaybackEngineState> _engineStateController =
      StreamController<PlaybackEngineState>.broadcast();

  StreamSubscription? _engineSub;
  final List<StreamSubscription<dynamic>> _mediaKitSubs = [];
  final List<StreamSubscription<dynamic>> _mediaKitAttemptSubs = [];
  MediaKitHttpAttempt? _mediaKitAttempt;
  String? _mediaKitTerminalCode;
  Future<void>? _mediaKitTerminalClose;

  PlaybackEngineState _engineState = const PlaybackEngineState();
  PlaybackEngineKind _preferredEngine = PlaybackEngineKind.mediaKit;
  _PlaybackOpenContext? _currentContext;
  final Map<String, PlaybackEngineKind> _streamEngineHints = {};
  final Map<String, String> _streamMediaKitHwdecHints = {};
  bool _persistentPlaybackHintsLoaded = false;
  Map<String, dynamic>? _lastMediaKitDiagnostics;
  Map<String, dynamic>? _pendingMediaKitFallbackDiagnostics;
  String _mediaKitHwdecMode = 'no';
  String? _forcedMediaKitHwdecMode;
  String _requestedResizeMode = 'match_parent';
  String _decoderMode = 'auto';
  String _liveBufferMode = 'low_latency';
  String _liveStreamFormat = 'auto';
  DateTime? _lastMediaKitRecoveryAt;
  Duration _latestPosition = Duration.zero;
  Duration _latestDuration = Duration.zero;

  static const int _debounceMs =
      300; // Reduced from 600 for faster playback start
  static const int _liveDebounceMs =
      50; // Keep live zapping responsive without stacking requests.
  static const Duration _stopPause = Duration(milliseconds: 35);
  static const double _defaultAudioVolume = 100;
  static const double _spanishAudioVolume = 118;
  static const List<String> _spanishAudioHints = [
    'es',
    'es-es',
    'es-mx',
    'es-419',
    'spa',
    'esp',
    'spanish',
    'espanol',
    'español',
    'castellano',
    'latino',
    'latam',
    'latin',
  ];

  Player get player {
    if (!_initialized || !_mediaPlayerCreated) {
      throw StateError(
        'PlayerManager media_kit player not initialized; call ensureInitialized() first',
      );
    }
    return _player;
  }

  bool get usesNativeEngine =>
      _engineState.activeEngine == PlaybackEngineKind.nativeExo;

  bool get hasMediaKitPlayer => _mediaPlayerCreated;

  PlaybackEngineState get engineState => _engineState;

  Stream<PlaybackEngineState> get engineStateStream =>
      _engineStateController.stream;

  Stream<bool> get playingStream => _playingController.stream;
  Stream<bool> get bufferingStream => _bufferingController.stream;
  Stream<Duration> get positionStream => _positionController.stream;
  Stream<Duration> get durationStream => _durationController.stream;
  Duration get currentPosition => _latestPosition;
  Duration get currentDuration => _latestDuration;
  Stream<bool> get completedStream => _completedController.stream;
  Stream<String> get subtitleStream => _subtitleController.stream;
  Stream<String?> get errorStream => _errorController.stream;

  Future<void> ensureInitialized({
    required bool isAndroidRuntime,
    required bool isFireOs,
    required bool isAndroidTvLike,
    required bool isLinuxRuntime,
    required bool isLive,
  }) async {
    _isAndroidRuntime = isAndroidRuntime;
    _isFireOs = isFireOs;
    _isAndroidTvLike = isAndroidTvLike;
    _isLinuxRuntime = isLinuxRuntime;
    await _loadPersistentPlaybackHints();

    const forceNativeExoPlayer =
        bool.fromEnvironment('NEXO_USE_NATIVE_EXOPLAYER');
    const disableNativeExoPlayer =
        bool.fromEnvironment('NEXO_DISABLE_NATIVE_EXOPLAYER');

    final wantsNative = isAndroidRuntime &&
        !disableNativeExoPlayer &&
        (_isAndroidTvLike || forceNativeExoPlayer || !_nativeFallbackEnabled);

    if (wantsNative) {
      await _ensureNativeEngine();
      await AndroidVideoEngine.instance.setDecoderMode(_decoderMode);
      await AndroidVideoEngine.instance.setLiveBufferMode(_liveBufferMode);
    }
    final needsMediaKit = !wantsNative ||
        (wantsNative && !_nativeEngineAvailable && _nativeFallbackEnabled) ||
        (wantsNative && _nativeEngineAvailable && _nativeFallbackEnabled);
    if (needsMediaKit) {
      await _ensureMediaKitPlayer(isLive);
    }

    _preferredEngine = wantsNative && _nativeEngineAvailable
        ? PlaybackEngineKind.nativeExo
        : PlaybackEngineKind.mediaKit;
    _initialized = true;

    _emitEngineState(
      _engineState.copyWith(
        preferredEngine: _preferredEngine,
        resizeMode: _requestedResizeMode,
      ),
    );

    Logger.info(
      'PlayerManager initialized preferred=${_preferredEngine.id} '
      'nativeAvailable=$_nativeEngineAvailable mediaKitReady=$_mediaPlayerCreated',
    );
  }

  Future<void> _ensureNativeEngine() async {
    if (_nativeEngineAvailable) return;
    await AndroidVideoEngine.instance.init();
    _engineSub = AndroidVideoEngine.instance.events.listen(_handleNativeEvent);
    _nativeEngineAvailable = true;
  }

  Future<void> _ensureMediaKitPlayer(bool isLive) async {
    if (_mediaPlayerCreated) return;

    final bufferSize = isLive
        ? (_isAndroidTvLike ? 6 * 1024 * 1024 : 8 * 1024 * 1024)
        : (_isFireOs ? 12 * 1024 * 1024 : 16 * 1024 * 1024);

    _player = Player(
      configuration: PlayerConfiguration(
        bufferSize: bufferSize,
        // FFmpeg reports HTTP status at warn; never persist these raw logs.
        logLevel: MPVLogLevel.warn,
        ready: () async {
          try {
            await _applyPlatformPlayback(_currentContext?.isLive ?? isLive);
          } catch (e) {
            Logger.warn('applyPlatformPlayback failed: $e');
          }
        },
      ),
    );
    _mediaPlayerCreated = true;
    _attachMediaKitBridge();
  }

  void _attachMediaKitBridge() {
    _mediaKitSubs.add(_player.stream.tracks.listen((_) {
      if (_engineState.activeEngine == PlaybackEngineKind.mediaKit) {
        unawaited(_syncMediaKitSubtitles().catchError((Object error) {
          Logger.warn('Subtitle preference failed: $error');
        }));
      }
    }));
    _mediaKitSubs.add(_player.stream.playing.listen((playing) {
      if (_engineState.activeEngine != PlaybackEngineKind.mediaKit) return;
      _playingController.add(playing);
      if (playing) {
        _bufferingController.add(false);
      }
    }));

    _mediaKitSubs.add(_player.stream.buffering.listen((buffering) {
      if (_engineState.activeEngine != PlaybackEngineKind.mediaKit) return;
      _bufferingController.add(buffering);
    }));

    _mediaKitSubs.add(_player.stream.position.listen((position) {
      if (_engineState.activeEngine != PlaybackEngineKind.mediaKit) return;
      _latestPosition = position;
      _positionController.add(position);
    }));

    _mediaKitSubs.add(_player.stream.duration.listen((duration) {
      if (_engineState.activeEngine != PlaybackEngineKind.mediaKit) return;
      _latestDuration = duration;
      _durationController.add(duration);
    }));

    _mediaKitSubs.add(_player.stream.completed.listen((completed) {
      if (_engineState.activeEngine != PlaybackEngineKind.mediaKit) return;
      if (completed) {
        _completedController.add(true);
        _playingController.add(false);
      }
    }));

    _mediaKitSubs.add(_player.stream.log.listen((log) {
      if (_engineState.activeEngine != PlaybackEngineKind.mediaKit) return;
      if (log.level != 'warn' && log.level != 'error') return;

      final message = log.text.trim();
      if (message.isEmpty) return;

      final lower = '${log.prefix} ${log.level} $message'.toLowerCase();
      if (_isAndroidTvLike &&
          (lower.contains('vo/') ||
              lower.contains('surface') ||
              lower.contains('renderer') ||
              lower.contains('decoder'))) {
        Logger.warn('MPV ${log.prefix}/${log.level}: $message');
      }
    }));

    _mediaKitSubs.add(_player.stream.videoParams.listen((videoParams) {
      _publishMediaKitDiagnostics(videoParams: videoParams);
    }));

    _mediaKitSubs.add(_player.stream.width.listen((width) {
      _publishMediaKitDiagnostics(width: width);
    }));

    _mediaKitSubs.add(_player.stream.height.listen((height) {
      _publishMediaKitDiagnostics(height: height);
    }));
  }

  void _invalidateMediaKitAttempt() {
    _mediaKitAttempt = null;
    _mediaKitTerminalCode = null;
    for (final subscription in _mediaKitAttemptSubs) {
      unawaited(subscription.cancel());
    }
    _mediaKitAttemptSubs.clear();
  }

  bool _isCurrentMediaKitAttempt(MediaKitHttpAttempt attempt) =>
      identical(_mediaKitAttempt, attempt) &&
      attempt.requestId == _openRequestId &&
      _engineState.activeEngine == PlaybackEngineKind.mediaKit;

  void _beginMediaKitAttempt(int requestId, String url) {
    _invalidateMediaKitAttempt();
    final attempt = MediaKitHttpAttempt(requestId: requestId, url: url);
    _mediaKitAttempt = attempt;
    _mediaKitAttemptSubs.add(_player.stream.log.listen((log) {
      if (!_isCurrentMediaKitAttempt(attempt) ||
          _mediaKitTerminalCode != null) {
        return;
      }
      if (log.level == 'warn') attempt.noteWarning(log.text);
      if (log.level != 'error') return;
      final code = attempt.classifyError(log.text);
      if (code != null) _failMediaKitHttp(attempt, code);
    }));
    _mediaKitAttemptSubs.add(_player.stream.error.listen((error) {
      if (!_isCurrentMediaKitAttempt(attempt) ||
          _mediaKitTerminalCode != null) {
        return;
      }
      final code = attempt.classifyError(error);
      if (code != null) {
        _failMediaKitHttp(attempt, code);
        return;
      }
      Logger.warn('media_kit playback error: $error');
      _bufferingController.add(false);
      _playingController.add(false);
      _errorController.add(error);
    }));
  }

  void _failMediaKitHttp(MediaKitHttpAttempt attempt, String code) {
    if (!_isCurrentMediaKitAttempt(attempt) || _mediaKitTerminalCode != null) {
      return;
    }
    _mediaKitTerminalCode = code;
    final message = PlaybackFailureDisposition.message(code);
    // Screen must receive the terminal reason/checkpoint before stop emits zero.
    _emitEngineState(_engineState.copyWith(
      reasonCode: code,
      reasonMessage: message,
      switchInProgress: false,
    ));
    _errorController.add(message);
    _bufferingController.add(false);
    _playingController.add(false);
    _mediaKitTerminalClose = _player.stop().catchError((Object error) {
      Logger.warn('media_kit terminal close failed: $error');
    });
  }

  _EngineAttemptResult? _mediaKitTerminalFailure(int requestId) {
    final code = _mediaKitTerminalCode;
    if (requestId != _openRequestId || code == null) return null;
    return _EngineAttemptResult.failure(
      failure: _EngineAttemptFailure(
        code: code,
        message: PlaybackFailureDisposition.message(code),
      ),
      canContinue: false,
    );
  }

  void _publishMediaKitDiagnostics({
    VideoParams? videoParams,
    int? width,
    int? height,
  }) {
    final state = _player.state;
    final params = videoParams ?? state.videoParams;
    final resolvedWidth = width ?? state.width ?? params.w ?? params.dw;
    final resolvedHeight = height ?? state.height ?? params.h ?? params.dh;
    final aspect = params.aspect ??
        ((resolvedWidth != null && resolvedHeight != null && resolvedHeight > 0)
            ? resolvedWidth / resolvedHeight
            : null);

    _lastMediaKitDiagnostics = {
      'engine': PlaybackEngineKind.mediaKit.id,
      'videoWidth': resolvedWidth,
      'videoHeight': resolvedHeight,
      'displayWidth': params.dw,
      'displayHeight': params.dh,
      'aspect': aspect,
      'pixelAspectRatio': params.par,
      'rotation': params.rotate,
      'hwPixelFormat': params.hwPixelformat,
      'pixelFormat': params.pixelformat,
      'resizeMode': _requestedResizeMode,
    };

    if (_engineState.activeEngine == PlaybackEngineKind.mediaKit) {
      _emitEngineState(
        _engineState.copyWith(diagnostics: _lastMediaKitDiagnostics),
      );
    }
  }

  void _handleNativeEvent(dynamic raw) {
    final event =
        (raw is Map) ? Map<String, dynamic>.from(raw) : <String, dynamic>{};
    final name = event['event']?.toString() ?? '';

    switch (name) {
      case 'loading':
        if (_engineState.activeEngine == PlaybackEngineKind.nativeExo) {
          _bufferingController.add(true);
        }
        return;
      case 'buffering':
        if (_engineState.activeEngine == PlaybackEngineKind.nativeExo) {
          _bufferingController.add(event['buffering'] != false);
        }
        return;
      case 'ready':
        if (_engineState.activeEngine == PlaybackEngineKind.nativeExo) {
          _bufferingController.add(false);
        }
        return;
      case 'playing':
        if (_engineState.activeEngine == PlaybackEngineKind.nativeExo) {
          _bufferingController.add(false);
          _playingController.add(true);
        }
        return;
      case 'first_frame':
        if (_engineState.activeEngine == PlaybackEngineKind.nativeExo) {
          _bufferingController.add(false);
          final diagnostics = event['diagnostics'];
          _emitEngineState(
            _engineState.copyWith(
              diagnostics: diagnostics is Map
                  ? Map<String, dynamic>.from(diagnostics)
                  : event,
            ),
          );
        }
        return;
      case 'playing_state':
        if (_engineState.activeEngine == PlaybackEngineKind.nativeExo) {
          final playing = event['value'] == true;
          _playingController.add(playing);
          if (playing) {
            _bufferingController.add(false);
          }
        }
        return;
      case 'ended':
        if (_engineState.activeEngine == PlaybackEngineKind.nativeExo) {
          _completedController.add(true);
          _playingController.add(false);
        }
        return;
      case 'subtitle_text':
        if (_engineState.activeEngine == PlaybackEngineKind.nativeExo) {
          _subtitleController.add(event['text']?.toString() ?? '');
        }
        return;
      case 'position':
        if (_engineState.activeEngine == PlaybackEngineKind.nativeExo) {
          final pos = (event['position'] is num)
              ? (event['position'] as num).toInt()
              : 0;
          final dur = (event['duration'] is num)
              ? (event['duration'] as num).toInt()
              : 0;
          _latestPosition = Duration(milliseconds: pos);
          _latestDuration = Duration(milliseconds: dur);
          _durationController.add(_latestDuration);
          // Consumers evaluate end-of-movie UI from the position event. Give
          // them this sample's duration first, not the previous video's value.
          _positionController.add(_latestPosition);
        }
        return;
      case 'video_metrics':
      case 'video_size':
      case 'resize_mode':
      case 'tracks_changed':
      case 'diagnostic':
        _logNativeEvent(name, event);
        final diagnosticKind =
            name == 'diagnostic' ? event['kind']?.toString() : null;
        if (_engineState.activeEngine == PlaybackEngineKind.nativeExo) {
          _emitEngineState(
            _engineState.copyWith(diagnostics: event),
          );
          if (diagnosticKind == 'native_recovery_start') {
            _bufferingController.add(true);
          } else if (diagnosticKind == 'native_recovery_success') {
            _bufferingController.add(false);
            _playingController.add(true);
            _emitEngineState(
              _engineState.copyWith(
                switchInProgress: false,
                clearReason: true,
                diagnostics: event,
              ),
            );
            return;
          }
        }
        if (_nativeFallbackEnabled &&
            !(_isAndroidTvLike && _currentContext?.isLive == true) &&
            !_opening &&
            _engineState.activeEngine == PlaybackEngineKind.nativeExo) {
          if (name == 'tracks_changed' &&
              event['audioSupportState']?.toString() == 'unsupported') {
            unawaited(
              _triggerRuntimeFallback(
                'unsupported_audio_tracks',
                'ExoPlayer detecto audio incompatible para este canal',
                diagnostics: event,
              ),
            );
            return;
          }
          if (name == 'diagnostic' && event['fallbackRecommended'] == true) {
            unawaited(
              _triggerRuntimeFallback(
                event['code']?.toString() ??
                    event['kind']?.toString() ??
                    'native_diagnostic',
                event['message']?.toString() ??
                    'Native decoder became unstable',
                diagnostics: event,
              ),
            );
            return;
          }
        }
        if (_opening) {
          return;
        }
        return;
      case 'fallback_recommended':
        _logNativeEvent(name, event);
        if (!_nativeFallbackEnabled ||
            (_isAndroidTvLike && _currentContext?.isLive == true) ||
            _opening ||
            _engineState.activeEngine != PlaybackEngineKind.nativeExo) {
          return;
        }
        unawaited(
          _triggerRuntimeFallback(
            event['code']?.toString() ?? 'native_fallback_recommended',
            event['message']?.toString() ??
                'Cambiando al motor tolerante por incompatibilidad del stream',
            diagnostics: event,
          ),
        );
        return;
      case 'error':
        final message = event['message']?.toString();
        _logNativeEvent(name, event);
        if (_nativeFallbackEnabled &&
            !PlaybackFailureDisposition.preventsEngineFallback(
                event['code']?.toString()) &&
            !(_isAndroidTvLike && _currentContext?.isLive == true) &&
            event['fallbackRecommended'] == true &&
            !_opening &&
            _engineState.activeEngine == PlaybackEngineKind.nativeExo) {
          unawaited(
            _triggerRuntimeFallback(
              event['code']?.toString() ?? 'native_error',
              message ??
                  'ExoPlayer reportó un error incompatible con el stream',
              diagnostics: event,
            ),
          );
          return;
        }
        if (_opening) {
          return;
        }
        if (_engineState.activeEngine == PlaybackEngineKind.nativeExo) {
          // Publish the terminal reason before notifying screen retry logic.
          // An authorization denial must not become a generic reconnect.
          _emitEngineState(_engineState.copyWith(
            reasonCode: event['code']?.toString() ?? 'native_error',
            reasonMessage: message,
            switchInProgress: false,
            diagnostics: event,
          ));
          _bufferingController.add(false);
          _playingController.add(false);
          _errorController.add(message);
        }
        return;
    }
  }

  Future<void> _triggerRuntimeFallback(
    String reasonCode,
    String message, {
    Map<String, dynamic>? diagnostics,
  }) async {
    if (PlaybackFailureDisposition.preventsEngineFallback(reasonCode)) return;
    if (_runtimeFallbackInProgress) return;
    final context = _currentContext;
    if (context == null || context.candidates.isEmpty) return;
    if (_isAndroidTvLike && context.isLive) return;

    _runtimeFallbackInProgress = true;
    _rememberEngineHint(
      context,
      PlaybackEngineKind.mediaKit,
      reasonCode: reasonCode,
    );

    Logger.warn(
      'Runtime fallback scheduled engine=${PlaybackEngineKind.mediaKit.id} '
      'reason=$reasonCode message=$message',
    );

    _emitEngineState(
      _engineState.copyWith(
        activeEngine: PlaybackEngineKind.mediaKit,
        preferredEngine: _preferredEngine,
        fallbackActive: true,
        switchInProgress: true,
        reasonCode: reasonCode,
        reasonMessage: message,
        diagnostics: diagnostics,
      ),
    );

    _bufferingController.add(true);
    _playingController.add(false);

    _queuedCandidates = List<String>.from(context.candidates);
    _queuedHeaders = context.headers;
    _queuedIsLive = context.isLive;
    _queuedContentType = context.contentType;
    _preferredCandidateIndex = _preferredIndexForContext(context);
    _pendingMediaKitFallbackDiagnostics =
        diagnostics == null ? null : Map<String, dynamic>.from(diagnostics);
    _pendingOpen = true;

    final requestId = ++_openRequestId;
    Logger.info(
      'Queued internal reopen request=$requestId preferred=$_preferredCandidateIndex '
      'reason=$reasonCode',
    );
    unawaited(_drainOpenRequests());
  }

  Future<void> _applyPlatformPlayback(bool isLive) async {
    final platform = _player.platform;
    if (platform == null) return;

    try {
      await platform.waitForPlayerInitialization;
      final dynamic nativePlayer = platform;

      await _setMpvProperty(nativePlayer, 'cache', 'yes');
      // media_kit defaults seg_max_retry to five. Recovery belongs to the
      // application's bounded intent budget, including live EOF and HTTP denial.
      await _setMpvProperty(
          nativePlayer,
          'demuxer-lavf-o',
          [
            'seg_max_retry=0',
            'reconnect=0',
            'reconnect_streamed=0',
            'reconnect_at_eof=0',
            'reconnect_on_network_error=0',
            'strict=experimental',
            'allowed_extensions=ALL',
            'protocol_whitelist=[${platform.configuration.protocolWhitelist.join(',')}]',
          ].join(','));
      await _setMpvProperty(
        nativePlayer,
        'alang',
        _spanishAudioHints.join(','),
      );
      await _setMpvProperty(nativePlayer, 'slang', 'es,spa,esp');
      await _setMpvProperty(nativePlayer, 'sid', 'no');
      await _setMpvProperty(nativePlayer, 'sub-font', 'sans-serif');
      await _setMpvProperty(
        nativePlayer,
        'sub-font-size',
        _isAndroidTvLike ? '46' : '42',
      );
      await _setMpvProperty(nativePlayer, 'sub-bold', 'yes');
      await _setMpvProperty(nativePlayer, 'sub-color', '#FFFFFFFF');
      await _setMpvProperty(nativePlayer, 'sub-border-color', '#FF000000');
      await _setMpvProperty(
        nativePlayer,
        'sub-border-size',
        _isAndroidTvLike ? '3.2' : '2.8',
      );
      await _setMpvProperty(nativePlayer, 'sub-shadow-color', '#CC000000');
      await _setMpvProperty(nativePlayer, 'sub-shadow-offset', '1.4');
      await _setMpvProperty(nativePlayer, 'sub-ass-override', 'force');
      await _setMpvProperty(nativePlayer, 'sub-codepage', 'utf8:latin1');
      await _setMpvProperty(nativePlayer, 'vd-lavc-threads', '2');
      await _setMpvProperty(nativePlayer, 'network-timeout',
          '12'); // Increased from 6s for slow streams

      if (_isLinuxRuntime) {
        await _setMpvProperty(nativePlayer, 'vo', 'gpu');
        await _setMpvProperty(nativePlayer, 'gpu-context', 'auto');
        await _setMpvProperty(nativePlayer, 'hwdec', 'no');
        await _setMpvProperty(nativePlayer, 'video-sync', 'audio');
        await _setMpvProperty(nativePlayer, 'framedrop', 'vo');
      } else {
        await _setMpvProperty(
          nativePlayer,
          'hwdec',
          _isAndroidTvLike ? _mediaKitHwdecMode : 'auto-safe',
        );
        await _setMpvProperty(nativePlayer, 'video-sync', 'audio');
      }

      if (isLive) {
        await _setMpvProperty(
          nativePlayer,
          'cache-secs',
          _isAndroidTvLike ? '1.2' : '1.8',
        );
        await _setMpvProperty(
          nativePlayer,
          'demuxer-max-bytes',
          _isAndroidTvLike ? '10485760' : '12582912',
        );
        await _setMpvProperty(
          nativePlayer,
          'demuxer-readahead-secs',
          _isAndroidTvLike ? '0.9' : '1.2',
        );
        await _setMpvProperty(nativePlayer, 'cache-pause', 'no');
      } else {
        await _setMpvProperty(
          nativePlayer,
          'cache-secs',
          _isAndroidRuntime ? '10' : '12',
        );
        await _setMpvProperty(nativePlayer, 'demuxer-max-bytes', '41943040');
        await _setMpvProperty(
          nativePlayer,
          'demuxer-readahead-secs',
          _isLinuxRuntime ? '5' : '6',
        );
        await _setMpvProperty(nativePlayer, 'cache-pause', 'yes');
      }
    } catch (e) {
      Logger.warn('Failed to set MPV properties: $e');
    }
  }

  Future<void> _setMpvProperty(
    dynamic nativePlayer,
    String name,
    String value,
  ) async {
    try {
      await nativePlayer.setProperty(name, value);
    } catch (e) {
      Logger.warn('MPV option $name=$value failed: $e');
    }
  }

  Future<String?> openCandidates(
    List<String> candidates, {
    Map<String, String>? httpHeaders,
    bool isLive = false,
    int preferredCandidateIndex = 0,
    String contentType = 'vod',
    Duration startPosition = Duration.zero,
  }) async {
    if (!_initialized) {
      throw StateError('PlayerManager not initialized');
    }

    final requestId = ++_openRequestId;
    _invalidateMediaKitAttempt();
    _queuedCandidates = List<String>.from(candidates);
    _subtitlePreference.reset();
    _queuedHeaders = httpHeaders;
    _queuedIsLive = isLive;
    _queuedContentType = contentType.trim().isEmpty
        ? (isLive ? 'live' : 'vod')
        : contentType.trim().toLowerCase();
    _queuedStartPosition =
        isLive || startPosition.isNegative ? Duration.zero : startPosition;
    _latestPosition = _queuedStartPosition;
    _latestDuration = Duration.zero;
    _preferredCandidateIndex = candidates.isEmpty
        ? 0
        : preferredCandidateIndex.clamp(0, candidates.length - 1);
    _pendingOpen = true;
    _runtimeFallbackInProgress = false;
    _pendingMediaKitFallbackDiagnostics = null;

    final completer = Completer<String?>();
    _completers[requestId] = completer;
    _completeSupersededRequests(requestId);

    _debounceTimer?.cancel();
    final debounceMs = isLive ? _liveDebounceMs : _debounceMs;
    _debounceTimer = Timer(Duration(milliseconds: debounceMs), () {
      if (_pendingOpen) {
        unawaited(_drainOpenRequests());
      }
    });

    Logger.debug(
      'Queued open request id=$requestId isLive=$isLive '
      'candidates=${candidates.length}',
    );
    return completer.future;
  }

  void _completeSupersededRequests(int activeRequestId) {
    final staleIds =
        _completers.keys.where((id) => id < activeRequestId).toList()..sort();
    if (staleIds.isEmpty) {
      return;
    }

    for (final staleId in staleIds) {
      final completer = _completers.remove(staleId);
      if (completer != null && !completer.isCompleted) {
        completer.complete(null);
      }
    }

    Logger.debug(
      'Cancelled stale playback requests ids=${staleIds.join(",")}',
    );
  }

  Future<void> _drainOpenRequests() async {
    if (_opening) return;
    _opening = true;
    try {
      while (_pendingOpen) {
        final requestId = _openRequestId;
        _pendingOpen = false;
        await _openItem(requestId);
      }
    } finally {
      _opening = false;
      if (_pendingOpen) {
        unawaited(_drainOpenRequests());
      }
    }
  }

  Future<void> _openItem(int requestId) async {
    final candidates = _queuedCandidates;
    if (candidates.isEmpty) {
      _completers.remove(requestId)?.complete(null);
      return;
    }

    final context = _PlaybackOpenContext(
      sessionKey: _buildSessionKey(candidates),
      candidates: List<String>.from(candidates),
      headers: _queuedHeaders == null
          ? null
          : Map<String, String>.from(_queuedHeaders!),
      isLive: _queuedIsLive,
      contentType: _queuedContentType,
      startPosition: _queuedStartPosition,
      preferredIndex: _preferredCandidateIndex.clamp(0, candidates.length - 1),
      openedUrl: _queuedIsLive ? null : _currentContext?.openedUrl,
    );
    _currentContext = context;

    _completedController.add(false);
    _bufferingController.add(true);
    _playingController.add(false);

    final stickyEngine = _lookupStickyEngine(context);
    final engines = _buildEngineOrder(stickyEngine, context);

    Logger.info(
      'Opening playback request=$requestId preferred=${_preferredEngine.id} '
      'sticky=${stickyEngine?.id} engines=${engines.map((e) => e.id).join(",")}',
    );

    _EngineAttemptFailure? lastFailure;

    for (final engine in engines) {
      if (requestId != _openRequestId) {
        break;
      }

      final result = engine == PlaybackEngineKind.nativeExo
          ? await _openWithNative(context, previousFailure: lastFailure)
          : await _openWithMediaKit(
              context,
              requestId: requestId,
              previousFailure: lastFailure,
            );

      if (requestId != _openRequestId) {
        Logger.info(
          'Discarding stale open result request=$requestId active=$_openRequestId',
        );
        _completers.remove(requestId)?.complete(null);
        return;
      }

      if (result.openedUrl != null) {
        final openedIndex = result.openedIndex ?? context.preferredIndex;
        _currentContext = context.copyWith(
          preferredIndex: openedIndex,
          openedUrl: result.openedUrl,
        );
        _runtimeFallbackInProgress = false;
        _completers.remove(requestId)?.complete(result.openedUrl);
        return;
      }

      lastFailure = result.failure ?? lastFailure;
      if (!result.canContinue) {
        break;
      }
    }

    if (lastFailure?.code == 'cancelled') {
      // La apertura fue reemplazada por otra mas nueva (zapping): no es un
      // error del stream. Se resuelve en silencio; la apertura vigente sigue.
      Logger.warn('Open request=$requestId cancelado por una apertura nueva');
      _completers.remove(requestId)?.complete(null);
      return;
    }

    final finalMessage =
        lastFailure?.message ?? 'No se pudo abrir ningun stream';
    Logger.error(
      'All engines failed for request=$requestId code=${lastFailure?.code} '
      'message=$finalMessage',
    );

    _runtimeFallbackInProgress = false;
    _bufferingController.add(false);
    _playingController.add(false);
    _emitEngineState(
      _engineState.copyWith(
        activeEngine: PlaybackEngineKind.none,
        fallbackActive: false,
        switchInProgress: false,
        reasonCode: lastFailure?.code ?? 'all_candidates_failed',
        reasonMessage: finalMessage,
        diagnostics: lastFailure?.diagnostics,
      ),
    );
    _errorController.add(finalMessage);
    _completers.remove(requestId)?.complete(null);
  }

  List<PlaybackEngineKind> _buildEngineOrder(
    PlaybackEngineKind? stickyEngine,
    _PlaybackOpenContext context,
  ) {
    if (!_nativeEngineAvailable) {
      if (_isAndroidRuntime && !_nativeFallbackEnabled) {
        return const [];
      }
      return const [PlaybackEngineKind.mediaKit];
    }

    final engines = <PlaybackEngineKind>[];

    void add(PlaybackEngineKind engine) {
      if (!engines.contains(engine)) {
        engines.add(engine);
      }
    }

    final ignoreStickyFallback = _isAndroidTvLike &&
        context.isLive &&
        stickyEngine == PlaybackEngineKind.mediaKit;
    if (stickyEngine != null && !ignoreStickyFallback) {
      add(stickyEngine);
    }
    add(PlaybackEngineKind.nativeExo);
    if (_nativeFallbackEnabled && !(_isAndroidTvLike && context.isLive)) {
      add(PlaybackEngineKind.mediaKit);
    }

    return engines;
  }

  PlaybackEngineKind? _lookupStickyEngine(_PlaybackOpenContext context) {
    final direct = _streamEngineHints[context.sessionKey];
    if (direct != null) return direct;
    for (final candidate in context.candidates) {
      final sticky = _streamEngineHints[_normalizeUrl(candidate)];
      if (sticky != null) return sticky;
    }
    return null;
  }

  Future<_EngineAttemptResult> _openWithNative(
    _PlaybackOpenContext context, {
    _EngineAttemptFailure? previousFailure,
  }) async {
    if (!_nativeEngineAvailable) {
      return const _EngineAttemptResult.failure(
        failure: _EngineAttemptFailure(
          code: 'native_engine_unavailable',
          message: 'IJK no esta disponible en este dispositivo',
        ),
      );
    }

    final switchReasonCode = previousFailure?.code;
    final switchReasonMessage = previousFailure?.message;

    _emitEngineState(
      _engineState.copyWith(
        activeEngine: PlaybackEngineKind.nativeExo,
        preferredEngine: _preferredEngine,
        fallbackActive: false,
        switchInProgress: true,
        reasonCode: switchReasonCode,
        reasonMessage: switchReasonMessage,
        clearDiagnostics: previousFailure == null,
      ),
    );

    // IJK serializes replacement internally and does not open the next source
    // until the previous native player has really released. Calling stop here
    // duplicated the stop already issued by the player screen and caused up to
    // four native releases for a single D-pad channel change.
    await _stopEngines(except: PlaybackEngineKind.nativeExo);
    await AndroidVideoEngine.instance.setResizeMode(_requestedResizeMode);

    try {
      // Timeout duro: si la respuesta nativa se perdiera por cualquier razon,
      // este await NO puede quedar esperando para siempre. Sin esto, un solo
      // open sin respuesta dejaba _opening=true permanente y TODOS los cambios
      // de canal posteriores se descartaban en silencio (player "muerto" hasta
      // matar la app). El margen supera los timeouts nativos por candidato.
      final nativeResult = await AndroidVideoEngine.instance
          .open(
        context.candidates,
        headers: context.headers,
        isLive: context.isLive,
        preferredIndex: context.preferredIndex,
        contentType: context.contentType,
        startPositionMs: context.startPosition.inMilliseconds,
      )
          .timeout(
        Duration(seconds: context.isLive ? 45 : 70),
        onTimeout: () async {
          Logger.error('Native open sin respuesta (timeout de seguridad)');
          // No devolver el fallo hasta que el motor haya cerrado la fuente.
          // Así un reintento nunca se superpone a esta sesión.
          try {
            await AndroidVideoEngine.instance.stop();
          } on PlatformException catch (error) {
            return VideoEngineOpenResult(
              success: false,
              reasonCode: error.code,
              reasonMessage: 'No se pudo confirmar el cierre del reproductor',
            );
          }
          return const VideoEngineOpenResult(
            success: false,
            reasonCode: 'native_open_timeout',
            reasonMessage: 'El reproductor no respondio a tiempo',
          );
        },
      );

      if (nativeResult.success && nativeResult.openedUrl != null) {
        final openedIndex = context.candidates.indexOf(nativeResult.openedUrl!);
        final diagnostics = {
          ...nativeResult.diagnostics,
          'engine': PlaybackEngineKind.nativeExo.id,
          'openedUrl': nativeResult.openedUrl,
        };

        _emitEngineState(
          _engineState.copyWith(
            activeEngine: PlaybackEngineKind.nativeExo,
            preferredEngine: _preferredEngine,
            fallbackActive: false,
            switchInProgress: false,
            clearReason: true,
            diagnostics: diagnostics,
          ),
        );
        return _EngineAttemptResult.success(
          openedUrl: nativeResult.openedUrl,
          openedIndex: openedIndex >= 0 ? openedIndex : context.preferredIndex,
        );
      }

      final failure = _EngineAttemptFailure(
        code: nativeResult.reasonCode ?? 'native_open_failed',
        message: nativeResult.reasonMessage ??
            'IJK no pudo abrir un stream compatible',
        fallbackRecommended: nativeResult.fallbackRecommended,
        diagnostics: nativeResult.diagnostics,
      );

      Logger.warn(
        'Native engine rejected stream code=${failure.code} '
        'fallback=${failure.fallbackRecommended} message=${failure.message}',
      );

      return _EngineAttemptResult.failure(
        failure: failure,
        canContinue: _nativeFallbackEnabled &&
            !PlaybackFailureDisposition.preventsEngineFallback(failure.code),
      );
    } catch (e) {
      final code = e is PlatformException ? e.code : 'native_engine_exception';
      final releaseUnconfirmed = code.startsWith('native_release_');
      final failure = _EngineAttemptFailure(
        code: code,
        message: releaseUnconfirmed
            ? 'No se pudo confirmar el cierre del reproductor'
            : 'No se pudo iniciar la reproducción',
        fallbackRecommended:
            !PlaybackFailureDisposition.preventsEngineFallback(code),
      );
      Logger.warn('Native engine exception: $e');
      return _EngineAttemptResult.failure(
        failure: failure,
        canContinue: _nativeFallbackEnabled &&
            !PlaybackFailureDisposition.preventsEngineFallback(code),
      );
    }
  }

  Future<_EngineAttemptResult> _openWithMediaKit(
    _PlaybackOpenContext context, {
    required int requestId,
    _EngineAttemptFailure? previousFailure,
  }) async {
    await _ensureMediaKitPlayer(context.isLive);

    _emitEngineState(
      _engineState.copyWith(
        activeEngine: PlaybackEngineKind.mediaKit,
        preferredEngine: _preferredEngine,
        fallbackActive: previousFailure != null,
        switchInProgress: true,
        reasonCode: previousFailure?.code,
        reasonMessage: previousFailure?.message,
      ),
    );

    final startIndex =
        context.preferredIndex.clamp(0, context.candidates.length - 1);
    String? lastError;

    try {
      for (var offset = 0; offset < context.candidates.length; offset++) {
        if (requestId != _openRequestId) {
          return const _EngineAttemptResult.failure(
            failure: _EngineAttemptFailure(
              code: 'stale_request',
              message:
                  'La apertura MPV fue reemplazada por una solicitud nueva',
            ),
            canContinue: false,
          );
        }
        final index = (startIndex + offset) % context.candidates.length;
        final candidate = context.candidates[index];

        final hwdecAttempts =
            _buildMediaKitHwdecAttempts(context, previousFailure);
        final requireVideo = _mediaKitAttemptRequiresVideo(
          context,
          previousFailure,
        );

        for (final hwdecMode in hwdecAttempts) {
          _mediaKitHwdecMode = hwdecMode;
          _lastMediaKitDiagnostics = null;

          Logger.info(
            'Opening MPV candidate [$index] hwdec=$hwdecMode '
            'requireVideo=$requireVideo: $candidate',
          );

          try {
            _invalidateMediaKitAttempt();
            await _stopEngines(except: PlaybackEngineKind.mediaKit);
            await _stopMediaKitPlayback();
            if (requestId != _openRequestId) {
              return const _EngineAttemptResult.failure(
                failure: _EngineAttemptFailure(
                  code: 'stale_request',
                  message: 'La apertura MPV fue cancelada antes de iniciar',
                ),
                canContinue: false,
              );
            }
            await Future.delayed(_stopPause);
            await _applyPlatformPlayback(context.isLive);
            if (requestId != _openRequestId) {
              return const _EngineAttemptResult.failure(
                failure: _EngineAttemptFailure(
                    code: 'cancelled', message: 'Apertura reemplazada'),
                canContinue: false,
              );
            }
            _beginMediaKitAttempt(requestId, candidate);

            final timeout = Duration(seconds: context.isLive ? 8 : 10);
            final playbackTimeout =
                hwdecMode == 'auto-safe' && hwdecAttempts.length > 1
                    ? Duration(
                        milliseconds: context.isLive ? 2200 : 3200,
                      )
                    : timeout;
            await _player
                .open(
                  // MPV open() returns before file-loaded. An immediate seek
                  // can be discarded while the demuxer is still opening; the
                  // UI then waits forever for the saved position to arrive.
                  // Media.start is applied by media_kit's load hook instead.
                  Media(
                    candidate,
                    httpHeaders: context.headers,
                    start: context.startPosition,
                  ),
                  play: true,
                )
                .timeout(timeout);

            final deniedAfterOpen = _mediaKitTerminalFailure(requestId);
            if (deniedAfterOpen != null) return deniedAfterOpen;

            if (requestId != _openRequestId) {
              await _stopMediaKitPlayback();
              return const _EngineAttemptResult.failure(
                failure: _EngineAttemptFailure(
                  code: 'stale_request',
                  message: 'La apertura MPV fue reemplazada por otro canal',
                ),
                canContinue: false,
              );
            }

            final started = await _waitForMediaKitPlayback(
              playbackTimeout,
              requestId: requestId,
              requireVideo: requireVideo,
            );
            final deniedAfterWait = _mediaKitTerminalFailure(requestId);
            if (deniedAfterWait != null) return deniedAfterWait;
            if (requestId != _openRequestId) {
              await _stopMediaKitPlayback();
              return const _EngineAttemptResult.failure(
                failure: _EngineAttemptFailure(
                  code: 'stale_request',
                  message: 'La reproduccion MPV anterior fue cancelada',
                ),
                canContinue: false,
              );
            }
            if (started) {
              final runtimeDiagnostics = await _collectMpvRuntimeDiagnostics();
              if (requestId != _openRequestId) {
                return const _EngineAttemptResult.failure(
                  failure: _EngineAttemptFailure(
                      code: 'cancelled',
                      message: 'Apertura reemplazada durante diagnóstico'),
                  canContinue: false,
                );
              }
              final deniedAfterDiagnostics =
                  _mediaKitTerminalFailure(requestId);
              if (deniedAfterDiagnostics != null) return deniedAfterDiagnostics;
              unawaited(_preferSpanishAudio());
              unawaited(_syncMediaKitSubtitles().catchError((Object error) {
                Logger.warn('Subtitle preference failed: $error');
              }));
              if (previousFailure != null) {
                _rememberEngineHint(
                  context,
                  PlaybackEngineKind.mediaKit,
                  reasonCode: previousFailure.code,
                );
              }
              _rememberMediaKitHwdecHint(context, hwdecMode);

              final diagnostics = {
                ...?_lastMediaKitDiagnostics,
                ...runtimeDiagnostics,
                'engine': PlaybackEngineKind.mediaKit.id,
                'openedUrl': candidate,
                'fallbackFrom': previousFailure?.code,
                'hwdecAttempt': hwdecMode,
              };
              if (runtimeDiagnostics.isNotEmpty) {
                Logger.info(
                  'MPV runtime diagnostics '
                  '${runtimeDiagnostics.entries.map((e) => '${e.key}=${e.value}').join(' ')}',
                );
              }
              _pendingMediaKitFallbackDiagnostics = null;
              _emitEngineState(
                _engineState.copyWith(
                  activeEngine: PlaybackEngineKind.mediaKit,
                  preferredEngine: _preferredEngine,
                  fallbackActive: previousFailure != null,
                  switchInProgress: false,
                  clearReason: previousFailure == null,
                  diagnostics: diagnostics,
                ),
              );
              return _EngineAttemptResult.success(
                openedUrl: candidate,
                openedIndex: index,
              );
            }

            lastError =
                'media_kit no inicio reproduccion antes del timeout (hwdec=$hwdecMode)';
            Logger.warn('$lastError: $candidate');
          } catch (e) {
            final explicitHttp = MediaKitHttpFailure.terminalCode(e.toString());
            final attempt = _mediaKitAttempt;
            if (explicitHttp != null && attempt != null) {
              _failMediaKitHttp(attempt, explicitHttp);
            }
            final denied = _mediaKitTerminalFailure(requestId);
            if (denied != null) return denied;
            lastError = e.toString();
            Logger.warn(
              'MPV candidate failed: $candidate hwdec=$hwdecMode error=$e',
            );
          }
        }
      }

      return _EngineAttemptResult.failure(
        failure: _EngineAttemptFailure(
          code: 'media_kit_open_failed',
          message: lastError ?? 'MPV no pudo abrir ningun candidato',
          diagnostics: _lastMediaKitDiagnostics ?? const {},
        ),
        canContinue: false,
      );
    } finally {
      _forcedMediaKitHwdecMode = null;
    }
  }

  List<String> _buildMediaKitHwdecAttempts(
    _PlaybackOpenContext context,
    _EngineAttemptFailure? previousFailure,
  ) {
    final forcedHwdecMode = _forcedMediaKitHwdecMode;
    if (forcedHwdecMode != null && forcedHwdecMode.isNotEmpty) {
      return [forcedHwdecMode];
    }

    final stickyHwdecMode = _lookupMediaKitHwdecHint(context);
    if (stickyHwdecMode != null && stickyHwdecMode.isNotEmpty) {
      return [stickyHwdecMode];
    }

    if (!_isAndroidTvLike) {
      return const ['auto-safe'];
    }

    if (context.isLive) {
      return const ['auto-safe', 'no'];
    }

    final diagnostics = _flattenMediaKitFallbackDiagnostics(previousFailure);
    if (_diagnosticsSuggestHeavyVideo(diagnostics)) {
      return const ['auto-safe', 'no'];
    }
    return const ['no'];
  }

  bool _mediaKitAttemptRequiresVideo(
    _PlaybackOpenContext context,
    _EngineAttemptFailure? previousFailure,
  ) {
    if (_isAndroidTvLike &&
        context.isLive &&
        (previousFailure != null ||
            _lookupStickyEngine(context) == PlaybackEngineKind.mediaKit)) {
      return true;
    }

    final diagnostics = _flattenMediaKitFallbackDiagnostics(previousFailure);
    return _diagnosticsExpectVideo(diagnostics);
  }

  Map<String, dynamic> _flattenMediaKitFallbackDiagnostics(
    _EngineAttemptFailure? previousFailure,
  ) {
    final source = previousFailure?.diagnostics.isNotEmpty == true
        ? previousFailure!.diagnostics
        : (_runtimeFallbackInProgress
            ? _pendingMediaKitFallbackDiagnostics
            : null);
    if (source == null) return const {};

    final flattened = <String, dynamic>{...source};
    final nested = source['diagnostics'];
    if (nested is Map) {
      flattened.addAll(Map<String, dynamic>.from(nested));
    }
    return flattened;
  }

  bool _diagnosticsSuggestHeavyVideo(Map<String, dynamic> diagnostics) {
    final width = _diagnosticInt(
      diagnostics,
      const ['videoWidth', 'displayWidth', 'width'],
    );
    final height = _diagnosticInt(
      diagnostics,
      const ['videoHeight', 'displayHeight', 'height'],
    );
    return (width != null && width >= 1280) ||
        (height != null && height >= 720);
  }

  bool _diagnosticsExpectVideo(Map<String, dynamic> diagnostics) {
    final width = _diagnosticInt(
      diagnostics,
      const ['videoWidth', 'displayWidth', 'width'],
    );
    final height = _diagnosticInt(
      diagnostics,
      const ['videoHeight', 'displayHeight', 'height'],
    );
    final selectedVideoTracks = _diagnosticInt(
      diagnostics,
      const ['selectedVideoTracks', 'reportedVideoTracks'],
    );
    return (width != null && width > 0) ||
        (height != null && height > 0) ||
        (selectedVideoTracks != null && selectedVideoTracks > 0);
  }

  int? _diagnosticInt(Map<String, dynamic> diagnostics, List<String> keys) {
    for (final key in keys) {
      final value = diagnostics[key];
      if (value is num) return value.toInt();
      if (value is String) return int.tryParse(value);
    }
    return null;
  }

  Future<Map<String, dynamic>> _collectMpvRuntimeDiagnostics() async {
    if (!_mediaPlayerCreated) return const {};

    final platform = _player.platform;
    if (platform == null) return const {};

    try {
      await platform.waitForPlayerInitialization;
      final dynamic nativePlayer = platform;

      Future<String?> readProperty(String name) async {
        try {
          final value = await nativePlayer.getProperty(
            name,
            waitForInitialization: false,
          );
          final trimmed = value.toString().trim();
          if (trimmed.isEmpty || trimmed == 'null') return null;
          return trimmed;
        } catch (_) {
          return null;
        }
      }

      final diagnostics = <String, dynamic>{};
      final hwdecCurrent = await readProperty('hwdec-current');
      final currentVo = await readProperty('current-vo');
      final videoCodec = await readProperty('video-codec');
      final audioCodec = await readProperty('audio-codec-name');
      final videoSync = await readProperty('video-sync');

      if (hwdecCurrent != null) diagnostics['hwdecCurrent'] = hwdecCurrent;
      if (currentVo != null) diagnostics['currentVo'] = currentVo;
      if (videoCodec != null) diagnostics['videoCodec'] = videoCodec;
      if (audioCodec != null) diagnostics['audioCodec'] = audioCodec;
      if (videoSync != null) diagnostics['videoSync'] = videoSync;

      return diagnostics;
    } catch (e) {
      Logger.warn('collectMpvRuntimeDiagnostics failed: $e');
      return const {};
    }
  }

  void _rememberEngineHint(
    _PlaybackOpenContext context,
    PlaybackEngineKind engine, {
    String? reasonCode,
  }) {
    _streamEngineHints[context.sessionKey] = engine;
    for (final candidate in context.candidates) {
      _streamEngineHints[_normalizeUrl(candidate)] = engine;
    }
    Logger.info(
      'Sticky engine set session=${context.sessionKey} engine=${engine.id} '
      'reason=$reasonCode',
    );
  }

  void _rememberMediaKitHwdecHint(
    _PlaybackOpenContext context,
    String hwdecMode,
  ) {
    _streamMediaKitHwdecHints[context.sessionKey] = hwdecMode;
    for (final candidate in context.candidates) {
      _streamMediaKitHwdecHints[_normalizeUrl(candidate)] = hwdecMode;
    }
    unawaited(_persistMediaKitHwdecHint(context, hwdecMode));
  }

  String? _lookupMediaKitHwdecHint(_PlaybackOpenContext context) {
    final direct = _streamMediaKitHwdecHints[context.sessionKey];
    if (direct != null && direct.isNotEmpty) return direct;
    for (final candidate in context.candidates) {
      final sticky = _streamMediaKitHwdecHints[_normalizeUrl(candidate)];
      if (sticky != null && sticky.isNotEmpty) return sticky;
    }
    return null;
  }

  int _preferredIndexForContext(_PlaybackOpenContext context) {
    final openedUrl = context.openedUrl;
    if (openedUrl != null) {
      final index = context.candidates.indexOf(openedUrl);
      if (index >= 0) return index;
    }
    return context.preferredIndex.clamp(0, context.candidates.length - 1);
  }

  static const String _hwdecHintPrefsPrefix = 'nexo.player.hwdec.';
  static const String _liveBufferTarget22sMigrationKey =
      'player_live_buffer_target_22s_20260713';

  Future<void> _loadPersistentPlaybackHints() async {
    if (_persistentPlaybackHintsLoaded) return;
    _persistentPlaybackHintsLoaded = true;

    try {
      final prefs = await SharedPreferences.getInstance();
      _liveStreamFormat = _normalizeLiveStreamFormat(
        prefs.getString('player_live_stream_format') ?? 'auto',
      );
      const liveBufferDefaultMigrationKey =
          'player_live_buffer_default_low_latency_20260624';
      const effectiveLowLatencyMigrationKey =
          'player_live_buffer_effective_low_latency_20260629';
      final storedLiveBufferMode = prefs.getString('player_live_buffer_mode');
      final liveBufferMigrationApplied =
          prefs.getBool(liveBufferDefaultMigrationKey) ?? false;
      final effectiveMigrationApplied =
          prefs.getBool(effectiveLowLatencyMigrationKey) ?? false;
      final target22sMigrationApplied =
          prefs.getBool(_liveBufferTarget22sMigrationKey) ?? false;
      if (!target22sMigrationApplied) {
        // Versiones anteriores preservaban `stable` durante las migraciones.
        // En TV ese perfil agregaba cerca de 8 s de cola y podia llevar un
        // canal con ~18 s de retraso hasta ~28 s. Aplicar una sola vez el
        // perfil medido de baja latencia; cualquier eleccion manual posterior
        // se conserva porque la marca ya queda establecida.
        _liveBufferMode = 'low_latency';
        await prefs.setString('player_live_buffer_mode', _liveBufferMode);
        await prefs.setBool(_liveBufferTarget22sMigrationKey, true);
        await prefs.setBool(effectiveLowLatencyMigrationKey, true);
        await prefs.setBool(liveBufferDefaultMigrationKey, true);
      } else if (!effectiveMigrationApplied &&
          storedLiveBufferMode != 'stable') {
        _liveBufferMode = 'low_latency';
        await prefs.setString('player_live_buffer_mode', _liveBufferMode);
        await prefs.setBool(effectiveLowLatencyMigrationKey, true);
        if (!liveBufferMigrationApplied) {
          await prefs.setBool(liveBufferDefaultMigrationKey, true);
        }
      } else if (!liveBufferMigrationApplied &&
          (storedLiveBufferMode == null ||
              storedLiveBufferMode == 'balanced')) {
        _liveBufferMode = 'low_latency';
        await prefs.setString('player_live_buffer_mode', _liveBufferMode);
        await prefs.setBool(liveBufferDefaultMigrationKey, true);
      } else {
        _liveBufferMode = _normalizeLiveBufferMode(
          storedLiveBufferMode ?? 'low_latency',
        );
        if (!liveBufferMigrationApplied) {
          await prefs.setBool(liveBufferDefaultMigrationKey, true);
        }
        if (!effectiveMigrationApplied) {
          await prefs.setBool(effectiveLowLatencyMigrationKey, true);
        }
      }
      for (final key in prefs.getKeys()) {
        if (!key.startsWith(_hwdecHintPrefsPrefix)) continue;
        final hintKey = key.substring(_hwdecHintPrefsPrefix.length);
        final hwdecMode = prefs.getString(key);
        if (hintKey.isEmpty || hwdecMode == null || hwdecMode.isEmpty) {
          continue;
        }
        _streamMediaKitHwdecHints[hintKey] = hwdecMode;
      }
    } catch (e) {
      Logger.warn('loadPersistentPlaybackHints failed: $e');
    }
  }

  Future<void> _persistMediaKitHwdecHint(
    _PlaybackOpenContext context,
    String hwdecMode,
  ) async {
    if (hwdecMode.isEmpty) return;
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(
        '$_hwdecHintPrefsPrefix${context.sessionKey}',
        hwdecMode,
      );
      for (final candidate in context.candidates) {
        await prefs.setString(
          '$_hwdecHintPrefsPrefix${_normalizeUrl(candidate)}',
          hwdecMode,
        );
      }
    } catch (e) {
      Logger.warn('persistMediaKitHwdecHint failed: $e');
    }
  }

  String _buildSessionKey(List<String> candidates) {
    final normalized = candidates.map(_normalizeUrl).toList()..sort();
    return normalized.join('|');
  }

  String _normalizeUrl(String url) => url.trim();

  Future<void> _stopEngines({PlaybackEngineKind? except}) async {
    Object? nativeFailure;
    StackTrace? nativeStack;
    try {
      if (except != PlaybackEngineKind.nativeExo && _nativeEngineAvailable) {
        await AndroidVideoEngine.instance.stop();
      }
    } catch (e, stack) {
      nativeFailure = e;
      nativeStack = stack;
      Logger.warn('Native stop failed: $e');
    }
    if (except != PlaybackEngineKind.mediaKit && _mediaPlayerCreated) {
      try {
        await _player.stop();
      } catch (e) {
        Logger.warn('media_kit stop failed: $e');
      }
    }
    if (nativeFailure != null) {
      Error.throwWithStackTrace(nativeFailure, nativeStack!);
    }
  }

  Future<void> _stopMediaKitPlayback() async {
    if (!_mediaPlayerCreated) return;
    final terminalClose = _mediaKitTerminalClose;
    if (terminalClose != null) {
      await terminalClose;
      if (identical(_mediaKitTerminalClose, terminalClose)) {
        _mediaKitTerminalClose = null;
      }
    }
    try {
      await _player.stop();
    } catch (e) {
      Logger.warn('media_kit immediate stop failed: $e');
    }
  }

  Future<void> stop() async {
    _debounceTimer?.cancel();
    _pendingOpen = false;
    _runtimeFallbackInProgress = false;
    _pendingMediaKitFallbackDiagnostics = null;
    _forcedMediaKitHwdecMode = null;
    final stopRequestId = ++_openRequestId;
    _invalidateMediaKitAttempt();
    _currentContext = null;

    for (final completer in _completers.values) {
      if (!completer.isCompleted) {
        completer.complete(null);
      }
    }
    _completers.clear();

    await _stopEngines();
    // Native close is asynchronous. A newer open must not be marked engine=none
    // by the completion of an old route's stop (its Play/Seek then became no-ops).
    if (stopRequestId != _openRequestId) return;
    _latestPosition = Duration.zero;
    _latestDuration = Duration.zero;
    _playingController.add(false);
    _bufferingController.add(false);
    _emitEngineState(
      _engineState.copyWith(
        activeEngine: PlaybackEngineKind.none,
        fallbackActive: false,
        switchInProgress: false,
        clearReason: true,
        clearDiagnostics: true,
      ),
    );
  }

  Future<void> play() async {
    if (_engineState.activeEngine == PlaybackEngineKind.nativeExo) {
      await AndroidVideoEngine.instance.play();
      return;
    }
    if (!_mediaPlayerCreated) return;
    unawaited(_player.play());
  }

  Future<void> pause() async {
    if (_engineState.activeEngine == PlaybackEngineKind.nativeExo) {
      await AndroidVideoEngine.instance.pause();
      return;
    }
    if (!_mediaPlayerCreated) return;
    unawaited(_player.pause());
  }

  Future<void> recoverMediaKitVideoOutput({
    required String reasonCode,
    required String message,
    Map<String, dynamic>? diagnostics,
    String? preferHwdecMode,
  }) async {
    if (_engineState.activeEngine != PlaybackEngineKind.mediaKit) return;
    if (_opening || _runtimeFallbackInProgress) return;

    final context = _currentContext;
    if (context == null || context.candidates.isEmpty) return;

    final now = DateTime.now();
    final lastRecoveryAt = _lastMediaKitRecoveryAt;
    if (lastRecoveryAt != null &&
        now.difference(lastRecoveryAt) < const Duration(seconds: 6)) {
      return;
    }
    _lastMediaKitRecoveryAt = now;

    _runtimeFallbackInProgress = true;
    _forcedMediaKitHwdecMode = preferHwdecMode;
    _rememberEngineHint(
      context,
      PlaybackEngineKind.mediaKit,
      reasonCode: reasonCode,
    );

    Logger.warn(
      'MediaKit recovery scheduled reason=$reasonCode '
      'hwdecOverride=${preferHwdecMode ?? "keep"} message=$message',
    );

    _emitEngineState(
      _engineState.copyWith(
        activeEngine: PlaybackEngineKind.mediaKit,
        preferredEngine: _preferredEngine,
        fallbackActive: true,
        switchInProgress: true,
        reasonCode: reasonCode,
        reasonMessage: message,
        diagnostics: diagnostics,
      ),
    );

    _bufferingController.add(true);
    _playingController.add(false);

    _queuedCandidates = List<String>.from(context.candidates);
    _queuedHeaders = context.headers;
    _queuedIsLive = context.isLive;
    _queuedContentType = context.contentType;
    _queuedStartPosition = _player.state.position;
    _preferredCandidateIndex = _preferredIndexForContext(context);
    _pendingMediaKitFallbackDiagnostics =
        diagnostics == null ? null : Map<String, dynamic>.from(diagnostics);
    _pendingOpen = true;

    final requestId = ++_openRequestId;
    Logger.info(
      'Queued media_kit recovery request=$requestId '
      'preferred=$_preferredCandidateIndex reason=$reasonCode',
    );
    unawaited(_drainOpenRequests());
  }

  Future<void> seek(Duration position) async {
    // El motor nativo publica su reloj por intervalos. Sin esta actualizacion
    // optimista, durante 1-3 s la UI y Continuar viendo conservaban la posicion
    // anterior aunque IJK ya hubiera aceptado el seek (en RK35xx podia verse
    // como un regreso momentaneo a 00:03). El siguiente evento nativo vuelve a
    // ser la fuente de verdad y corrige cualquier diferencia fina de keyframe.
    final target = _latestDuration > Duration.zero && position > _latestDuration
        ? _latestDuration
        : position < Duration.zero
            ? Duration.zero
            : position;
    _latestPosition = target;
    _positionController.add(target);
    if (_engineState.activeEngine == PlaybackEngineKind.nativeExo) {
      await AndroidVideoEngine.instance.seek(target.inMilliseconds);
      return;
    }
    if (!_mediaPlayerCreated) return;
    await _player.seek(target);
  }

  Future<List<Map<String, dynamic>>> getAudioTracks() async {
    if (_engineState.activeEngine == PlaybackEngineKind.nativeExo) {
      return AndroidVideoEngine.instance.getAudioTracks();
    }
    if (!_mediaPlayerCreated) return const [];
    final selectedId = _player.state.track.audio.id;
    final tracks = _player.state.tracks.audio
        .where((track) => track.id != 'auto' && track.id != 'no')
        .toList();
    return [
      for (var i = 0; i < tracks.length; i++)
        _audioTrackToMap(
          tracks[i],
          selected:
              selectedId == tracks[i].id || (selectedId == 'auto' && i == 0),
        ),
    ];
  }

  Future<List<Map<String, dynamic>>> getSubtitleTracks() async {
    if (_engineState.activeEngine == PlaybackEngineKind.nativeExo) {
      return AndroidVideoEngine.instance.getSubtitleTracks();
    }
    if (!_mediaPlayerCreated) return const [];
    final selectedId = _player.state.track.subtitle.id;
    return _player.state.tracks.subtitle
        .where((track) => track.id != 'auto' && track.id != 'no')
        .map((track) =>
            _subtitleTrackToMap(track, selected: selectedId == track.id))
        .toList();
  }

  Future<void> selectAudioTrack(String trackId) async {
    if (_engineState.activeEngine == PlaybackEngineKind.nativeExo) {
      await AndroidVideoEngine.instance.selectAudioTrack(trackId);
      return;
    }
    if (!_mediaPlayerCreated) return;
    final track = _player.state.tracks.audio.firstWhere(
      (track) => track.id == trackId,
      orElse: () => AudioTrack(trackId, null, null),
    );
    if (track.id == _player.state.track.audio.id) {
      await _applyMediaKitAudioGain(track);
      return;
    }

    final wasPlaying = _player.state.playing;
    await _player.setAudioTrack(track).timeout(const Duration(seconds: 2));
    await _applyMediaKitAudioGain(track);
    if (wasPlaying && !_player.state.playing) {
      unawaited(_player.play());
    }
  }

  Future<void> selectSubtitleTrack(String? trackId) async {
    if (_engineState.activeEngine == PlaybackEngineKind.nativeExo) {
      await AndroidVideoEngine.instance.selectSubtitleTrack(trackId);
      return;
    }
    if (!_mediaPlayerCreated) return;
    final requestId = _openRequestId;
    final tracks = await getSubtitleTracks();
    if (requestId != _openRequestId) return;
    _subtitlePreference.select(trackId, tracks);
    await _syncMediaKitSubtitles();
  }

  Future<void> _syncMediaKitSubtitles() {
    final requestId = _openRequestId;
    final serial = ++_subtitleSelectionSerial;
    final operation = _subtitleSelectionTail.then((_) async {
      if (!_mediaPlayerCreated ||
          _engineState.activeEngine != PlaybackEngineKind.mediaKit ||
          requestId != _openRequestId ||
          serial != _subtitleSelectionSerial) {
        return;
      }
      final tracks = await getSubtitleTracks();
      if (requestId != _openRequestId ||
          serial != _subtitleSelectionSerial ||
          _engineState.activeEngine != PlaybackEngineKind.mediaKit) {
        return;
      }
      final target = _subtitlePreference.resolve(tracks);
      if (_player.state.track.subtitle.id == (target ?? 'no')) return;
      if (target == null) {
        await _player.setSubtitleTrack(SubtitleTrack.no());
      } else {
        final track =
            _player.state.tracks.subtitle.firstWhere((t) => t.id == target);
        await _player.setSubtitleTrack(track);
      }
    });
    _subtitleSelectionTail = operation.catchError((Object error) {
      Logger.warn('Subtitle selection failed: $error');
    });
    return operation;
  }

  Future<void> setResizeMode(String mode) async {
    _requestedResizeMode = mode;
    _emitEngineState(
      _engineState.copyWith(
        resizeMode: mode,
      ),
    );
    if (_nativeEngineAvailable) {
      await AndroidVideoEngine.instance.setResizeMode(mode);
    }
  }

  Future<String> getResizeMode() async => _requestedResizeMode;

  Future<String> getDecoderMode() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      const nexoVideoAutoMigrationKey =
          'player_decoder_mode_nexo_auto_20260724';
      if (!(prefs.getBool(nexoVideoAutoMigrationKey) ?? false)) {
        _decoderMode = 'auto';
        await prefs.setString('player_decoder_mode', _decoderMode);
        await prefs.setBool(nexoVideoAutoMigrationKey, true);
      } else {
        const softwareResetKey =
            'player_decoder_mode_software_reset_20260623_low_latency';
        final resetApplied = prefs.getBool(softwareResetKey) ?? false;
        final stored = prefs.getString('player_decoder_mode') ?? 'auto';
        if (!resetApplied && stored == 'software') {
          _decoderMode = 'auto';
          await prefs.setString('player_decoder_mode', _decoderMode);
          await prefs.setBool(softwareResetKey, true);
        } else {
          _decoderMode = stored;
          if (!resetApplied) {
            await prefs.setBool(softwareResetKey, true);
          }
        }
      }
    } catch (_) {}
    if (_nativeEngineAvailable) {
      await AndroidVideoEngine.instance.setDecoderMode(_decoderMode);
    }
    return _decoderMode;
  }

  Future<void> setDecoderMode(String mode) async {
    final normalized = mode == 'hardware' || mode == 'software' ? mode : 'auto';
    _decoderMode = normalized;
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString('player_decoder_mode', normalized);
    } catch (_) {}
    if (_nativeEngineAvailable) {
      await AndroidVideoEngine.instance.setDecoderMode(normalized);
    }
  }

  String _normalizeLiveBufferMode(String mode) {
    if (mode == 'low_latency' || mode == 'stable') return mode;
    return 'balanced';
  }

  Future<String> getLiveBufferMode() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      const effectiveLowLatencyMigrationKey =
          'player_live_buffer_effective_low_latency_20260629';
      final stored = prefs.getString('player_live_buffer_mode');
      final migrated = prefs.getBool(effectiveLowLatencyMigrationKey) ?? false;
      final target22sMigrationApplied =
          prefs.getBool(_liveBufferTarget22sMigrationKey) ?? false;
      if (!target22sMigrationApplied) {
        _liveBufferMode = 'low_latency';
        await prefs.setString('player_live_buffer_mode', _liveBufferMode);
        await prefs.setBool(_liveBufferTarget22sMigrationKey, true);
        await prefs.setBool(effectiveLowLatencyMigrationKey, true);
      } else if (!migrated && stored != 'stable') {
        _liveBufferMode = 'low_latency';
        await prefs.setString('player_live_buffer_mode', _liveBufferMode);
        await prefs.setBool(effectiveLowLatencyMigrationKey, true);
      } else {
        _liveBufferMode = _normalizeLiveBufferMode(stored ?? 'low_latency');
        if (!migrated) {
          await prefs.setBool(effectiveLowLatencyMigrationKey, true);
        }
      }
    } catch (_) {}
    if (_nativeEngineAvailable) {
      await AndroidVideoEngine.instance.setLiveBufferMode(_liveBufferMode);
    }
    return _liveBufferMode;
  }

  Future<void> setLiveBufferMode(String mode) async {
    final normalized = _normalizeLiveBufferMode(mode);
    _liveBufferMode = normalized;
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString('player_live_buffer_mode', normalized);
      await prefs.setBool(_liveBufferTarget22sMigrationKey, true);
    } catch (_) {}
    if (_nativeEngineAvailable) {
      await AndroidVideoEngine.instance.setLiveBufferMode(normalized);
    }
  }

  String _normalizeLiveStreamFormat(String value) {
    if (value == 'ts' || value == 'hls') return value;
    return 'auto';
  }

  Future<String> getLiveStreamFormat() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      _liveStreamFormat = _normalizeLiveStreamFormat(
        prefs.getString('player_live_stream_format') ?? _liveStreamFormat,
      );
    } catch (_) {}
    return _liveStreamFormat;
  }

  Future<void> setLiveStreamFormat(String value) async {
    _liveStreamFormat = _normalizeLiveStreamFormat(value);
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(
        'player_live_stream_format',
        _liveStreamFormat,
      );
    } catch (_) {}
  }

  Map<String, dynamic> _audioTrackToMap(
    AudioTrack track, {
    required bool selected,
  }) {
    return {
      'id': track.id,
      'type': 'audio',
      'label': _buildMediaKitTrackLabel(track, fallback: 'Audio'),
      'language': track.language,
      'mimeType': track.codec,
      'channelCount': track.channelscount ?? track.audiochannels,
      'title': track.title,
      'selected': selected,
      'supported': true,
    };
  }

  Map<String, dynamic> _subtitleTrackToMap(
    SubtitleTrack track, {
    required bool selected,
  }) {
    return {
      'id': track.id,
      'type': 'subtitle',
      'label': _buildMediaKitTrackLabel(track, fallback: 'Subtitulo'),
      'language': track.language,
      'mimeType': track.codec,
      'title': track.title,
      'selected': selected,
      'supported': true,
    };
  }

  String _buildMediaKitTrackLabel(dynamic track, {required String fallback}) {
    final parts = <String>[];
    final title = track.title?.toString();
    final language = track.language?.toString();
    final codec = track.codec?.toString();
    final channels = track.channels?.toString();

    if (title != null && title.isNotEmpty) parts.add(title);
    if (language != null && language.isNotEmpty && language != 'und') {
      parts.add(language);
    }
    if (codec != null && codec.isNotEmpty) parts.add(codec);
    if (channels != null && channels.isNotEmpty) parts.add(channels);

    return parts.isEmpty ? fallback : parts.join(' - ');
  }

  bool _mediaKitHasVisibleVideo() {
    final diagnostics = _lastMediaKitDiagnostics;
    if (diagnostics == null) return false;

    final width = _diagnosticInt(
      diagnostics,
      const ['videoWidth', 'displayWidth'],
    );
    final height = _diagnosticInt(
      diagnostics,
      const ['videoHeight', 'displayHeight'],
    );
    return (width != null && width > 0) || (height != null && height > 0);
  }

  Future<bool> _waitForMediaKitPlayback(
    Duration timeout, {
    required int requestId,
    bool requireVideo = false,
  }) async {
    final completer = Completer<bool>();
    final subscriptions = <StreamSubscription<dynamic>>[];
    Timer? timer;
    var sawPlayback = false;
    Duration? firstPosition;

    void complete(bool value) {
      if (completer.isCompleted) return;
      timer?.cancel();
      for (final subscription in subscriptions) {
        unawaited(subscription.cancel());
      }
      completer.complete(value);
    }

    void maybeComplete() {
      if (requestId != _openRequestId) {
        complete(false);
        return;
      }
      if (sawPlayback && (!requireVideo || _mediaKitHasVisibleVideo())) {
        complete(true);
      }
    }

    subscriptions.add(_player.stream.playing.listen((playing) {
      if (!playing) return;
      maybeComplete();
    }));
    subscriptions.add(_player.stream.position.listen((position) {
      // An absolute bookmark or one late sample does not prove progress.
      final first = firstPosition;
      if (first == null || position < first) {
        firstPosition = position;
        return;
      }
      if (position - first <= const Duration(milliseconds: 300)) return;
      sawPlayback = true;
      maybeComplete();
    }));
    subscriptions.add(_player.stream.videoParams.listen((_) {
      maybeComplete();
    }));
    subscriptions.add(_player.stream.width.listen((_) {
      maybeComplete();
    }));
    subscriptions.add(_player.stream.height.listen((_) {
      maybeComplete();
    }));
    subscriptions.add(_player.stream.error.listen((_) {
      complete(false);
    }));

    timer = Timer(timeout, () {
      complete(requestId == _openRequestId &&
          sawPlayback &&
          (!requireVideo || _mediaKitHasVisibleVideo()));
    });

    return completer.future;
  }

  Future<void> _preferSpanishAudio({
    Duration timeout = const Duration(seconds: 2),
  }) async {
    List<AudioTrack> tracks = _usableAudioTracks(_player.state.tracks.audio);
    if (tracks.isEmpty) {
      try {
        tracks = await _player.stream.tracks
            .map((event) => _usableAudioTracks(event.audio))
            .firstWhere((event) => event.isNotEmpty)
            .timeout(timeout);
      } catch (_) {
        return;
      }
    }

    final track = _bestSpanishAudioTrack(tracks);
    if (track == null) return;
    if (track.id == _player.state.track.audio.id) {
      await _applyMediaKitAudioGain(track);
      return;
    }

    try {
      await _player.setAudioTrack(track);
      await _applyMediaKitAudioGain(track);
      Logger.info('Spanish audio selected: ${track.id}');
    } catch (e) {
      Logger.warn('Spanish audio selection failed: $e');
    }
  }

  List<AudioTrack> _usableAudioTracks(List<AudioTrack> tracks) {
    return tracks
        .where((track) => track.id != 'auto' && track.id != 'no')
        .toList();
  }

  AudioTrack? _bestSpanishAudioTrack(List<AudioTrack> tracks) {
    AudioTrack? best;
    var bestScore = 0;

    for (final track in tracks) {
      final language = (track.language ?? '').toLowerCase();
      final title = (track.title ?? '').toLowerCase();
      final codec = (track.codec ?? '').toLowerCase();
      final haystack = '$language $title $codec';

      var score = 0;
      if (language == 'es' || language == 'spa' || language == 'esp') {
        score += 100;
      }
      if (language.startsWith('es-')) score += 90;
      for (final hint in _spanishAudioHints) {
        if (haystack.contains(hint)) score += 20;
      }
      if (title.contains('latino') || title.contains('latam')) score += 12;
      if (title.contains('castellano')) score += 10;

      if (score > bestScore) {
        bestScore = score;
        best = track;
      }
    }

    return bestScore > 0 ? best : null;
  }

  bool _isSpanishAudioTrack(AudioTrack track) {
    final language = (track.language ?? '').toLowerCase();
    final title = (track.title ?? '').toLowerCase();
    final codec = (track.codec ?? '').toLowerCase();
    final haystack = '$language $title $codec';

    if (language == 'es' || language == 'spa' || language == 'esp') {
      return true;
    }
    if (language.startsWith('es-')) return true;
    return _spanishAudioHints.any(haystack.contains);
  }

  Future<void> _applyMediaKitAudioGain(AudioTrack track) async {
    if (!_mediaPlayerCreated) return;
    final volume =
        _isSpanishAudioTrack(track) ? _spanishAudioVolume : _defaultAudioVolume;
    try {
      await _player.setVolume(volume);
      Logger.info('media_kit audio gain track=${track.id} volume=$volume');
    } catch (e) {
      Logger.warn('media_kit audio gain failed: $e');
    }
  }

  void _logNativeEvent(String name, Map<String, dynamic> event) {
    switch (name) {
      case 'tracks_changed':
        Logger.info(
          'native_tracks audioState=${event['audioSupportState']} '
          'audio=${event['reportedAudioTracks']}/${event['supportedAudioTracks']} '
          'video=${event['reportedVideoTracks']}/${event['selectedVideoTracks']} '
          'audioTracks=${event['audio']}',
        );
        return;
      case 'diagnostic':
        final diagnostics = event['diagnostics'];
        final nativeDetails = diagnostics is Map
            ? ' decoder=${diagnostics['decoder']} '
                'profile=${diagnostics['sourceProfile']} '
                'size=${diagnostics['videoWidth']}x${diagnostics['videoHeight']} '
                'candidate=${diagnostics['candidateIndex']}'
            : '';
        final eventDetails = <String, Object?>{
          for (final entry in event.entries)
            if (!const {
              'event',
              'type',
              'diagnostics',
              'kind',
              'code',
              'reason',
              'message',
            }.contains(entry.key))
              entry.key: entry.value,
        };
        Logger.info(
          'native_diagnostic kind=${event['kind']} code=${event['code']} '
          'reason=${event['reason']} message=${event['message']}$nativeDetails '
          'details=$eventDetails',
        );
        return;
      case 'fallback_recommended':
        Logger.warn(
          'native_fallback code=${event['code']} message=${event['message']}',
        );
        return;
      case 'error':
        Logger.warn(
          'native_error code=${event['code']} message=${event['message']} '
          'fallback=${event['fallbackRecommended']}',
        );
        return;
    }
  }

  void _emitEngineState(PlaybackEngineState next) {
    final shouldLog = _engineState.activeEngine != next.activeEngine ||
        _engineState.preferredEngine != next.preferredEngine ||
        _engineState.fallbackActive != next.fallbackActive ||
        _engineState.switchInProgress != next.switchInProgress ||
        _engineState.resizeMode != next.resizeMode ||
        _engineState.reasonCode != next.reasonCode ||
        _engineState.reasonMessage != next.reasonMessage;
    _engineState = next;
    _engineStateController.add(next);
    if (shouldLog) {
      Logger.info(
        'engine_state active=${next.activeEngine.id} preferred=${next.preferredEngine.id} '
        'fallback=${next.fallbackActive} switching=${next.switchInProgress} '
        'reason=${next.reasonCode}',
      );
    }
  }

  Future<void> dispose() async {
    _invalidateMediaKitAttempt();
    _debounceTimer?.cancel();
    _pendingOpen = false;

    for (final completer in _completers.values) {
      if (!completer.isCompleted) {
        completer.complete(null);
      }
    }
    _completers.clear();

    try {
      await _engineSub?.cancel();
      _engineSub = null;
      if (_nativeEngineAvailable) {
        await AndroidVideoEngine.instance.stop();
        await AndroidVideoEngine.instance.dispose();
      }
    } catch (e) {
      Logger.warn('Native engine dispose failed: $e');
    }

    for (final subscription in _mediaKitSubs) {
      await subscription.cancel();
    }
    _mediaKitSubs.clear();

    if (_mediaPlayerCreated) {
      try {
        await _player.stop();
      } catch (_) {}
      await _player.dispose();
    }

    await _playingController.close();
    await _bufferingController.close();
    await _positionController.close();
    await _durationController.close();
    await _completedController.close();
    await _subtitleController.close();
    await _errorController.close();
    await _engineStateController.close();

    _initialized = false;
    _mediaPlayerCreated = false;
    _nativeEngineAvailable = false;
    Logger.info('PlayerManager disposed');
  }
}
