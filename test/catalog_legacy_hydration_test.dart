import 'dart:convert';
import 'dart:io';

import 'package:nexo_player/models/models.dart';
import 'package:nexo_player/state/app_state.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  test('legacy upgrade restores missing catalogs without overwriting fresh RAM',
      () async {
    SharedPreferences.setMockInitialValues({});
    final root = await Directory.systemTemp.createTemp('nexo-legacy-');
    const channel = MethodChannel('plugins.flutter.io/path_provider');
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(channel, (_) async => root.path);
    final state = AppState();
    const account = Account(
        name: 'Synthetic',
        baseUrl: 'https://example.invalid',
        username: 'synthetic',
        password: 'synthetic');
    await state.addAccount(account);
    final liveKey = state.contentCacheKey(account, 'live_streams');
    final vodKey = state.contentCacheKey(account, 'vod_streams');
    await File('${root.path}/nexo_content_cache.json')
        .writeAsString(jsonEncode({
      'data': {
        liveKey: [
          {'name': 'stale TV'}
        ],
        vodKey: [
          {'name': 'saved movie'}
        ]
      },
      'times': {liveKey: '2025-01-01T00:00:00Z', vodKey: '2025-01-01T00:00:00Z'}
    }));
    state.setAccountCache(
        account,
        'live_streams',
        [
          {'name': 'new TV response'}
        ],
        scheduleSave: false);
    await state.hydratePersistentCache();
    expect(state.getAccountCache(account, 'live_streams', allowExpired: true), [
      {'name': 'new TV response'}
    ]);
    expect(state.getAccountCache(account, 'vod_streams', allowExpired: true), [
      {'name': 'saved movie'}
    ]);
    await state.flushPersistentCache();
    state.dispose();
    messenger.setMockMethodCallHandler(channel, null);
    await root.delete(recursive: true);
  });
}
