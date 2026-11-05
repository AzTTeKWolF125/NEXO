import 'dart:async';

class VideoEngineOpenResult {
  final bool success;
  final String? openedUrl;
  final String engine;
  final String? reasonCode;
  final String? reasonMessage;
  final bool fallbackRecommended;
  final Map<String, dynamic> diagnostics;

  const VideoEngineOpenResult({
    required this.success,
    this.openedUrl,
    this.engine = 'unknown',
    this.reasonCode,
    this.reasonMessage,
    this.fallbackRecommended = false,
    this.diagnostics = const {},
  });

  factory VideoEngineOpenResult.fromMap(Map<String, dynamic> map) {
    return VideoEngineOpenResult(
      success: map['success'] == true,
      openedUrl: map['openedUrl']?.toString(),
      engine: map['engine']?.toString() ?? 'unknown',
      reasonCode: map['reasonCode']?.toString(),
      reasonMessage: map['reasonMessage']?.toString(),
      fallbackRecommended: map['fallbackRecommended'] == true,
      diagnostics: map['diagnostics'] is Map
          ? Map<String, dynamic>.from(map['diagnostics'] as Map)
          : const {},
    );
  }

  Map<String, dynamic> toMap() {
    return {
      'success': success,
      'openedUrl': openedUrl,
      'engine': engine,
      'reasonCode': reasonCode,
      'reasonMessage': reasonMessage,
      'fallbackRecommended': fallbackRecommended,
      'diagnostics': diagnostics,
    };
  }
}

/// Common VideoEngine interface used by Flutter to control native playback.
abstract class VideoEngine {
  Future<void> init();
  Future<void> dispose();

  /// Open a list of candidate URLs. Returns the opened URL or null on failure.
  Future<VideoEngineOpenResult> open(
    List<String> urls, {
    Map<String, String>? headers,
    bool isLive = false,
    int preferredIndex = 0,
    String contentType = 'vod',
    int startPositionMs = 0,
  });

  Future<void> stop();
  Future<void> play();
  Future<void> pause();
  Future<void> seek(int positionMs);

  Future<int> position();
  Future<int> duration();
  Future<List<Map<String, dynamic>>> getAudioTracks();
  Future<List<Map<String, dynamic>>> getSubtitleTracks();
  Future<void> selectAudioTrack(String trackId);
  Future<void> selectSubtitleTrack(String? trackId);
  Future<void> setResizeMode(String mode);
  Future<String> getResizeMode();

  /// Broadcast of events coming from native player.
  /// Events include: {"event":"loading|playing|error|position", ...}
  Stream<Map<String, dynamic>> get events;
}
