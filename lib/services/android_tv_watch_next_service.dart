import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

import '../models/models.dart';

class AndroidTvWatchNextService {
  AndroidTvWatchNextService._();

  static const _channel = MethodChannel('nexo/watch_next');

  static bool get _supportedPlatform =>
      !kIsWeb && defaultTargetPlatform == TargetPlatform.android;

  static Future<void> upsertContinue({
    required Account account,
    required String id,
    required String type,
    required String title,
    required String imageUrl,
    required int progressSeconds,
    required int durationSeconds,
    String? parentId,
    String? parentTitle,
  }) async {
    if (!_supportedPlatform || id.isEmpty || progressSeconds < 60) return;
    if (durationSeconds >= 60 && progressSeconds / durationSeconds >= 0.95) {
      await remove(account: account, id: id, type: type);
      return;
    }
    try {
      await _channel.invokeMethod<void>('upsert', {
        'accountId': account.launcherAccountId,
        'id': id,
        'type': type,
        'title': title,
        'imageUrl': imageUrl,
        'progressMillis': progressSeconds * 1000,
        'durationMillis': durationSeconds * 1000,
        'parentId': parentId,
        'parentTitle': parentTitle,
      });
    } on PlatformException {
      // Watch Next no debe interferir con la reproduccion.
    } on MissingPluginException {
      // Windows y pruebas unitarias no registran este canal.
    }
  }

  /// Reconciles only this package's Android/Google TV Home recommendations.
  /// Internal watch history is deliberately not sent or truncated here.
  static Future<void> reconcile({Iterable<String>? allowedAccountIds}) async {
    if (!_supportedPlatform) return;
    try {
      await _channel.invokeMethod<bool>(
        'reconcile',
        allowedAccountIds == null
            ? null
            : {'allowedAccountIds': allowedAccountIds.toSet().toList()},
      );
    } on PlatformException {
      // A missing/disabled TV provider must not block startup or playback.
    } on MissingPluginException {
      // Non-TV Android builds and unit tests may not expose this provider.
    }
  }

  static Future<void> remove({
    required Account account,
    required String id,
    required String type,
  }) async {
    if (!_supportedPlatform || id.isEmpty) return;
    try {
      await _channel.invokeMethod<void>('remove', {
        'accountId': account.launcherAccountId,
        'id': id,
        'type': type,
      });
    } on PlatformException {
      // No afecta al historial interno de la app.
    } on MissingPluginException {
      // Plataforma no Android.
    }
  }

  static Future<Map<String, String>?> consumeLaunchRequest() async {
    if (!_supportedPlatform) return null;
    try {
      final raw = await _channel.invokeMapMethod<String, dynamic>(
        'consumeLaunchRequest',
      );
      if (raw == null || raw.isEmpty) return null;
      return raw.map((key, value) => MapEntry(key, '${value ?? ''}'));
    } on PlatformException {
      return null;
    } on MissingPluginException {
      return null;
    }
  }
}
