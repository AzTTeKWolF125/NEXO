import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

import '../models/models.dart';
import '../state/app_state.dart';
import 'android_tv_watch_next_service.dart';

class NativeContinueWatchingService {
  NativeContinueWatchingService._();

  static const MethodChannel _channel = MethodChannel(
    'nexo/native_player_activity',
  );

  static bool get _supportedPlatform =>
      !kIsWeb && defaultTargetPlatform == TargetPlatform.android;

  static Future<void> syncToState(AppState state) async {
    if (!_supportedPlatform) return;
    try {
      await _syncNativeHistory(state);
    } finally {
      // Also clean old launcher entries when there is no legacy native history.
      // The native policy reads only WatchNext rows; both histories stay intact.
      await AndroidTvWatchNextService.reconcile(
        allowedAccountIds:
            state.accounts.map((account) => account.launcherAccountId),
      );
    }
  }

  static Future<void> _syncNativeHistory(AppState state) async {
    dynamic decoded;
    try {
      final raw = await _channel.invokeMethod<String>('continueHistory');
      if (raw == null || raw.trim().isEmpty) return;
      decoded = jsonDecode(raw);
    } catch (_) {
      return;
    }
    if (decoded is! List) return;

    final activeAccountKey = state.activeContinueAccountKey;
    if (activeAccountKey == null || activeAccountKey.isEmpty) return;

    for (final entry in decoded) {
      if (entry is! Map) continue;
      final type = '${entry['type'] ?? 'vod'}';
      if (type == 'live') continue;

      final entryAccountKey = '${entry['accountKey'] ?? ''}'.trim();
      if (entryAccountKey != activeAccountKey) continue;

      final url = '${entry['url'] ?? ''}'.trim();
      final id = '${entry['id'] ?? ''}'.trim();
      if (id.isEmpty && url.isEmpty) continue;

      final positionMs = _asInt(entry['position']);
      final durationMs = _asInt(entry['duration']);
      if (positionMs < 1000) continue;

      final candidate = WatchedItem(
        id: id.isNotEmpty ? id : url,
        title: '${entry['title'] ?? 'Continuar viendo'}',
        imageUrl: '${entry['image'] ?? ''}',
        streamUrl: url,
        type: type,
        watchedAt: DateTime.now(),
        progressSeconds: (positionMs / 1000).round(),
        durationSeconds: (durationMs / 1000).round(),
        parentId: _nullableText(entry['parentId']),
        parentTitle: _nullableText(entry['parentTitle']),
        accountKey: activeAccountKey,
      );
      if (state.isRemovedFromContinue(candidate)) continue;

      await state.updateProgress(
        candidate.id,
        type,
        candidate.progressSeconds,
        candidate.durationSeconds,
        streamUrl: url,
        title: candidate.title,
        imageUrl: candidate.imageUrl,
        parentId: candidate.parentId,
        parentTitle: candidate.parentTitle,
        restoreIfRemoved: false,
      );
    }
  }

  static Future<void> removeFromNative(WatchedItem item) async {
    if (!_supportedPlatform) return;
    try {
      await _channel.invokeMethod<bool>('removeContinueHistory', {
        'id': item.id,
        'type': item.type,
        'url': item.streamUrl,
        'parentId': item.parentId ?? '',
        'accountKey': item.accountKey ?? '',
      });
    } catch (_) {
      // El borrado en Flutter deja una marca local para que no reaparezca.
    }
  }

  static Future<void> clearNativeHistory() async {
    if (!_supportedPlatform) return;
    try {
      await _channel.invokeMethod<bool>('clearContinueHistory');
    } catch (_) {
      // Flutter mantiene marcas locales para que el historial viejo no reaparezca.
    }
  }

  static int _asInt(dynamic value) {
    if (value is int) return value;
    if (value is double) return value.round();
    return int.tryParse('$value') ?? 0;
  }

  static String? _nullableText(dynamic value) {
    final text = '${value ?? ''}'.trim();
    return text.isEmpty ? null : text;
  }
}
