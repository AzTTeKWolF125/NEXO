import 'package:nexo_player/video_engine/android_video_engine.dart';
import 'package:nexo_player/video_engine/video_engine.dart';
import 'package:flutter/foundation.dart';

class NativePlayerBridge {
  NativePlayerBridge() : _engine = AndroidVideoEngine.instance;

  final AndroidVideoEngine _engine;

  Future<void> initialize() async {
    if (defaultTargetPlatform == TargetPlatform.android) {
      await _engine.init();
    }
  }

  Future<VideoEngineOpenResult> open({
    required List<String> urls,
    Map<String, String>? headers,
    required bool isLive,
    int preferredIndex = 0,
    String contentType = 'vod',
  }) {
    return _engine.open(
      urls,
      headers: headers,
      isLive: isLive,
      preferredIndex: preferredIndex,
      contentType: contentType,
    );
  }

  Future<Map<String, dynamic>> playbackAnalytics() {
    if (defaultTargetPlatform != TargetPlatform.android) {
      return Future.value(<String, dynamic>{});
    }
    return _engine.getPlaybackAnalytics();
  }
}
