import 'dart:async';
import 'dart:io';

import 'package:flutter/services.dart';

import 'video_engine.dart';

class AndroidVideoEngine implements VideoEngine {
  AndroidVideoEngine._();
  static final AndroidVideoEngine instance = AndroidVideoEngine._();

  static const _methodChannel =
      MethodChannel('com.nexo.player/video_engine/methods');
  static const _eventChannel =
      EventChannel('com.nexo.player/video_engine/events');

  // Android usa un unico motor IJK. Esto mantiene el mismo ciclo de apertura,
  // cambio de pista y cierre en TV, tablet y movil.
  static const String _preferredEngine = 'ijk';

  StreamController<Map<String, dynamic>>? _eventsController;
  StreamSubscription? _nativeSub;

  @override
  Future<void> init() async {
    if (!Platform.isAndroid) return;
    // El mensaje se conserva por compatibilidad con builds anteriores.
    unawaited(
      _methodChannel.invokeMethod<void>('setPreferredEngine',
          {'engine': _preferredEngine}).catchError((_) {}),
    );
    _eventsController ??= StreamController.broadcast();
    if (_nativeSub != null) {
      return;
    }
    _nativeSub = _eventChannel.receiveBroadcastStream().listen((dynamic e) {
      if (e is Map) {
        final map = Map<String, dynamic>.from(e);
        _eventsController?.add(map);
      }
    }, onError: (err) {
      _eventsController?.add({"event": "error", "message": err.toString()});
    });
  }

  @override
  Future<void> dispose() async {
    await _nativeSub?.cancel();
    _nativeSub = null;
    await _eventsController?.close();
    _eventsController = null;
  }

  @override
  Stream<Map<String, dynamic>> get events {
    _eventsController ??= StreamController.broadcast();
    return _eventsController!.stream;
  }

  Future<Map<String, dynamic>> getPlaybackAnalytics() async {
    if (!Platform.isAndroid) return {};
    final res =
        await _methodChannel.invokeMethod<dynamic>('getPlaybackAnalytics');
    if (res is Map) {
      return Map<String, dynamic>.from(res);
    }
    return {};
  }

  Future<Map<String, dynamic>> getPersistentDecoderState() async {
    if (!Platform.isAndroid) return {};
    final res =
        await _methodChannel.invokeMethod<dynamic>('getPersistentDecoderState');
    if (res is Map) return Map<String, dynamic>.from(res);
    return {};
  }

  Future<void> dumpDiagnosticsLog() async {
    if (!Platform.isAndroid) return;
    try {
      await _methodChannel.invokeMethod('dumpDiagnosticsLog');
    } catch (_) {
      // ignore
    }
  }

  Future<void> setForceSoftwareDecoder(bool enabled) async {
    if (!Platform.isAndroid) return;
    await _methodChannel
        .invokeMethod('setForceSoftwareDecoder', {'enabled': enabled});
  }

  Future<String> getDecoderMode() async {
    if (!Platform.isAndroid) return 'auto';
    final res = await _methodChannel.invokeMethod<dynamic>('getDecoderMode');
    return (res as String?) ?? 'auto';
  }

  Future<void> setDecoderMode(String mode) async {
    if (!Platform.isAndroid) return;
    await _methodChannel.invokeMethod('setDecoderMode', {'mode': mode});
  }

  Future<String> getLiveBufferMode() async {
    if (!Platform.isAndroid) return 'low_latency';
    final res = await _methodChannel.invokeMethod<dynamic>('getLiveBufferMode');
    return (res as String?) ?? 'low_latency';
  }

  Future<void> setLiveBufferMode(String mode) async {
    if (!Platform.isAndroid) return;
    await _methodChannel.invokeMethod('setLiveBufferMode', {'mode': mode});
  }

  Future<void> setPerformanceMode(String mode) async {
    if (!Platform.isAndroid) return;
    await _methodChannel.invokeMethod('setPerformanceMode', {'mode': mode});
  }

  Future<void> clearPersistentDecoderBlacklists() async {
    if (!Platform.isAndroid) return;
    await _methodChannel.invokeMethod('clearPersistentDecoderBlacklists');
  }

  Future<int> textureId() async {
    if (!Platform.isAndroid) return -1;
    final result = await _methodChannel.invokeMethod<dynamic>('textureId');
    return (result as num?)?.toInt() ?? -1;
  }

  @override
  Future<VideoEngineOpenResult> open(
    List<String> urls, {
    Map<String, String>? headers,
    bool isLive = false,
    int preferredIndex = 0,
    String contentType = 'vod',
    int startPositionMs = 0,
  }) async {
    if (!Platform.isAndroid) {
      throw UnsupportedError('AndroidVideoEngine only on Android');
    }
    final args = {
      'urls': urls,
      'headers': headers ?? {},
      'isLive': isLive,
      'preferredIndex': preferredIndex,
      'contentType': contentType,
      'startPositionMs': isLive ? 0 : startPositionMs.clamp(0, 1 << 62),
      // Time stretching is opt-in until measured on the target TV. Ordinary
      // playback uses the native 1x path, including low-resource devices.
      'allowLiveCatchUp':
          const bool.fromEnvironment('NEXO_IJK_LIVE_CATCHUP'),
      'timeoutMs': isLive ? 25000 : 30000,
    };
    final res = await _methodChannel.invokeMethod<dynamic>('open', args);
    final map =
        (res is Map) ? Map<String, dynamic>.from(res) : <String, dynamic>{};
    return VideoEngineOpenResult.fromMap(map);
  }

  @override
  Future<void> stop() async {
    if (!Platform.isAndroid) return;
    await _methodChannel.invokeMethod('stop');
  }

  @override
  Future<void> play() async {
    if (!Platform.isAndroid) return;
    await _methodChannel.invokeMethod('play');
  }

  @override
  Future<void> pause() async {
    if (!Platform.isAndroid) return;
    await _methodChannel.invokeMethod('pause');
  }

  @override
  Future<void> seek(int positionMs) async {
    if (!Platform.isAndroid) return;
    await _methodChannel.invokeMethod('seek', {'position': positionMs});
  }

  @override
  Future<int> position() async {
    if (!Platform.isAndroid) return 0;
    final res = await _methodChannel.invokeMethod<dynamic>('position');
    return (res as num?)?.toInt() ?? 0;
  }

  @override
  Future<int> duration() async {
    if (!Platform.isAndroid) return 0;
    final res = await _methodChannel.invokeMethod<dynamic>('duration');
    return (res as num?)?.toInt() ?? 0;
  }

  @override
  Future<List<Map<String, dynamic>>> getAudioTracks() async {
    if (!Platform.isAndroid) return const [];
    final res = await _methodChannel.invokeMethod<dynamic>('getAudioTracks');
    final list = (res as List?) ?? const [];
    return list.map((e) => Map<String, dynamic>.from(e as Map)).toList();
  }

  @override
  Future<List<Map<String, dynamic>>> getSubtitleTracks() async {
    if (!Platform.isAndroid) return const [];
    final res = await _methodChannel.invokeMethod<dynamic>('getSubtitleTracks');
    final list = (res as List?) ?? const [];
    return list.map((e) => Map<String, dynamic>.from(e as Map)).toList();
  }

  @override
  Future<void> selectAudioTrack(String trackId) async {
    if (!Platform.isAndroid) return;
    await _methodChannel.invokeMethod('selectAudioTrack', {'trackId': trackId});
  }

  @override
  Future<void> selectSubtitleTrack(String? trackId) async {
    if (!Platform.isAndroid) return;
    await _methodChannel
        .invokeMethod('selectSubtitleTrack', {'trackId': trackId});
  }

  @override
  Future<void> setResizeMode(String mode) async {
    if (!Platform.isAndroid) return;
    await _methodChannel.invokeMethod('setResizeMode', {'mode': mode});
  }

  @override
  Future<String> getResizeMode() async {
    if (!Platform.isAndroid) return 'fit';
    final res = await _methodChannel.invokeMethod<dynamic>('getResizeMode');
    return (res as String?) ?? 'fit';
  }
}
