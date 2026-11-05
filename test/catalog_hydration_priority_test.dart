import 'dart:io';

import 'package:nexo_player/models/models.dart';
import 'package:nexo_player/services/content_cache_store.dart';
import 'package:nexo_player/state/app_state.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  test('active catalogs publish before other accounts without reverting RAM',
      () async {
    SharedPreferences.setMockInitialValues({});
    final root = await Directory.systemTemp.createTemp('nexo-hydration-');
    const channel = MethodChannel('plugins.flutter.io/path_provider');
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(channel, (_) async => root.path);
    final state = AppState();
    const active = Account(
        name: 'Active',
        baseUrl: 'https://active.invalid',
        username: 'synthetic',
        password: 'synthetic');
    const other = Account(
        name: 'Other',
        baseUrl: 'https://other.invalid',
        username: 'synthetic',
        password: 'synthetic');
    await state.addAccount(other);
    await state.addAccount(active);
    final store = ContentCacheStore.instance;
    for (final account in [other, active]) {
      for (final scope in [
        'live_cats',
        'live_streams',
        'vod_cats',
        'vod_streams',
        'series_cats',
        'series'
      ]) {
        await store.put(
            key: state.contentCacheKey(account, scope),
            accountKey: account.accountKey,
            scope: scope,
            savedAt: DateTime.utc(2025),
            value: [
              {'name': 'stored ${account.name} $scope'}
            ]);
      }
    }
    state.setAccountCache(
        active,
        'vod_streams',
        [
          {'name': 'new response already in RAM'}
        ],
        scheduleSave: false);
    var publishedActiveBeforeOther = false;
    void observe() {
      if (state.getAccountCache(active, 'live_streams', allowExpired: true) !=
              null &&
          state.getAccountCache(other, 'live_streams', allowExpired: true) ==
              null) {
        publishedActiveBeforeOther = true;
      }
    }

    state.addListener(observe);
    await state.hydratePersistentCache();
    expect(publishedActiveBeforeOther, isTrue,
        reason: 'Saved TV content must not wait behind other-account details');
    expect(state.getAccountCache(active, 'vod_streams', allowExpired: true), [
      {'name': 'new response already in RAM'}
    ]);
    expect(
        state.getAccountCache(other, 'series', allowExpired: true), isNotNull);
    // Verify direct-first reads are skipped by the remaining bulk load.
    final rest = await store.loadAll(skipKeys: {
      state.contentCacheKey(active, 'live_cats'),
      state.contentCacheKey(active, 'live_streams'),
    });
    expect(rest.where((entry) => entry.accountKey == active.accountKey),
        hasLength(4));
    state.removeListener(observe);
    await state.flushPersistentCache();
    state.dispose();
    messenger.setMockMethodCallHandler(channel, null);
    await root.delete(recursive: true);
  });
}
