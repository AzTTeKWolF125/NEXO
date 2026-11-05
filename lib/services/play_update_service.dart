import 'package:flutter/services.dart';
import 'package:flutter/foundation.dart';

class PlayUpdateStatus {
  final bool supported;
  final bool installedFromPlay;
  final bool available;
  final int? availableVersionCode;

  const PlayUpdateStatus({
    required this.supported,
    required this.installedFromPlay,
    required this.available,
    this.availableVersionCode,
  });

  factory PlayUpdateStatus.fromMap(Map<Object?, Object?> map) {
    return PlayUpdateStatus(
      supported: map['supported'] == true,
      installedFromPlay: map['installedFromPlay'] == true,
      available: map['available'] == true,
      availableVersionCode: (map['availableVersionCode'] as num?)?.toInt(),
    );
  }
}

class PlayUpdateService {
  static const _channel = MethodChannel('nexo/play_update');

  static Future<PlayUpdateStatus> check() async {
    if (kIsWeb || defaultTargetPlatform != TargetPlatform.android) {
      return const PlayUpdateStatus(
          supported: false, installedFromPlay: false, available: false);
    }
    final value = await _channel
        .invokeMapMethod<Object?, Object?>('check')
        .timeout(const Duration(seconds: 12));
    if (value == null) {
      throw PlatformException(code: 'empty_play_update_response');
    }
    return PlayUpdateStatus.fromMap(value);
  }

  static Future<bool> startImmediateUpdate() async {
    try {
      return await _channel
              .invokeMethod<bool>('startImmediate')
              .timeout(const Duration(seconds: 15)) ??
          false;
    } on Exception {
      return false;
    }
  }

  static Future<bool> openPlayStore() async {
    return await _channel.invokeMethod<bool>('openStore') ?? false;
  }
}
