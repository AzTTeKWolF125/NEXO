// ignore_for_file: depend_on_referenced_packages
import 'dart:convert';

import 'package:nexo_player/models/models.dart';
import 'package:nexo_player/state/app_state.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:shared_preferences_platform_interface/shared_preferences_platform_interface.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUp(() => SharedPreferences.setMockInitialValues({}));

  const original = Account(
      name: 'Sala',
      baseUrl: 'http://provider.test:8080/base',
      username: 'Viewer',
      password: 'old');

  test('rename preserves history, removed-series markers and watch later',
      () async {
    final state = AppState();
    addTearDown(state.dispose);
    await state.addAccount(original);
    final history = _item(
        original, '1', 'http://provider.test:8080/base/movie/Viewer/old/1.mp4');
    final removed = _item(
        original, '2', 'http://provider.test:8080/base/series/Viewer/old/2.mp4',
        series: true);
    await state.addToHistory(history);
    await state.addToHistory(removed);
    await state.removeFromHistory(removed);
    await state.toggleFavorite(original, 'vod', '1');
    await state.toggleWatchLater(WatchLaterItem(
        id: '1',
        title: 'Movie',
        imageUrl: '',
        type: 'vod',
        accountKey: original.continueAccountKey,
        addedAt: DateTime.utc(2026)));
    final renamed = original.copyWith(name: 'Familia');
    await state.updateAccount(0, renamed);
    final migrated = state.watchHistory.single;
    expect(migrated.accountKey, renamed.continueAccountKey);
    expect(migrated.watchedAt, history.watchedAt);
    expect(migrated.progressSeconds, history.progressSeconds);
    expect(migrated.streamUrl, history.streamUrl);
    expect(
        state.isRemovedFromContinue(
            removed.copyWith(accountKey: renamed.continueAccountKey)),
        isTrue);
    expect(state.favoritesFor(renamed, 'vod'), contains('1'));
    expect(state.isInWatchLater(renamed, 'vod', '1'), isTrue);
    final prefs = await SharedPreferences.getInstance();
    final savedHistory = jsonDecode(prefs.getString('watchHistory')!) as List;
    expect(savedHistory.single['accountKey'], renamed.continueAccountKey);
    final removedKeys =
        (jsonDecode(prefs.getString('removedContinueKeys')!) as List)
            .cast<String>();
    expect(
        removedKeys
            .every((key) => key.startsWith('${renamed.continueAccountKey}|')),
        isTrue);
  });

  test(
      'password correction rewrites only canonical same-source Xtream auth paths',
      () async {
    final state = AppState();
    addTearDown(state.dispose);
    await state.addAccount(original);
    final urls = [
      'http://provider.test:8080/base/movie/Viewer/old/1.mp4',
      'http://provider.test:8080/base/movie/Viewer/old/2.mp4?signature=keep',
      'https://cdn.test/signed/3.mp4?signature=keep',
      'http://provider.test:8080/base/movie/Viewer/not-this-password/4.mp4',
    ];
    for (var index = 0; index < urls.length; index++) {
      await state.addToHistory(_item(original, '${index + 1}', urls[index]));
    }
    final changed = original.copyWith(password: 'new/secret ?#');
    await state.updateAccount(0, changed);
    final byId = {for (final item in state.watchHistory) item.id: item};
    expect(Uri.parse(byId['1']!.streamUrl).pathSegments[3], changed.password);
    for (var index = 1; index < urls.length; index++) {
      expect(byId['${index + 1}']!.streamUrl, urls[index]);
    }
    expect(
        state.watchHistory
            .every((e) => e.accountKey == changed.continueAccountKey),
        isTrue);
  });

  test('URL-based legacy removal marker follows password migration', () async {
    final state = AppState();
    addTearDown(state.dispose);
    await state.addAccount(original);
    const oldUrl = 'http://provider.test:8080/base/movie/Viewer/old/9.mp4';
    final removed = _item(original, oldUrl, oldUrl);
    await state.addToHistory(removed);
    await state.removeFromHistory(removed);
    final changed = original.copyWith(password: 'new');
    await state.updateAccount(0, changed);
    const newUrl = 'http://provider.test:8080/base/movie/Viewer/new/9.mp4';
    expect(state.isRemovedFromContinue(_item(changed, newUrl, newUrl)), isTrue);
  });

  for (final changeUser in [false, true]) {
    test(
        '${changeUser ? 'username' : 'server'} change preserves old scopes without migrating IDs or cache',
        () async {
      final state = AppState();
      addTearDown(state.dispose);
      await state.addAccount(original);
      final history = _item(original, '1',
          'http://provider.test:8080/base/movie/Viewer/old/1.mp4');
      final removed = _item(original, '2',
          'http://provider.test:8080/base/movie/Viewer/old/2.mp4');
      await state.addToHistory(history);
      await state.addToHistory(removed);
      await state.removeFromHistory(removed);
      await state.toggleFavorite(original, 'vod', '1');
      await state.toggleWatchLater(WatchLaterItem(
          id: '1',
          title: 'Old provider',
          imageUrl: '',
          type: 'vod',
          accountKey: original.continueAccountKey,
          addedAt: DateTime.utc(2026)));
      state.setAccountCache(
          original,
          'vod_streams',
          [
            {'stream_id': '1', 'name': 'Old provider'}
          ],
          scheduleSave: false);
      final changed = changeUser
          ? original.copyWith(username: 'Another')
          : original.copyWith(baseUrl: 'http://different.test:8080/base');
      await state.updateAccount(0, changed);
      expect(state.watchHistory.single.accountKey, original.continueAccountKey);
      expect(state.watchHistory.single.streamUrl, history.streamUrl);
      expect(state.recentByType('vod'), isEmpty);
      expect(state.getAccountCache(changed, 'vod_streams'), isNull);
      expect(state.getAccountCache(original, 'vod_streams'), isNotNull);
      expect(state.favoritesFor(changed, 'vod'), isEmpty);
      expect(state.favoritesFor(original, 'vod'), contains('1'));
      expect(state.isInWatchLater(changed, 'vod', '1'), isFalse);
      expect(state.isInWatchLater(original, 'vod', '1'), isTrue);
      final prefs = await SharedPreferences.getInstance();
      final tombstones =
          (jsonDecode(prefs.getString('removedContinueKeys')!) as List)
              .cast<String>();
      expect(
          tombstones.every(
              (key) => key.startsWith('${original.continueAccountKey}|')),
          isTrue);
    });
  }

  test(
      'server edit cannot overwrite another provider catalog with matching IDs',
      () async {
    final state = AppState();
    addTearDown(state.dispose);
    await state.addAccount(original);
    await state.addToHistory(_item(original, '1',
        'http://provider.test:8080/base/movie/Viewer/old/1.mp4'));
    state.setAccountCache(
        original,
        'vod_streams',
        [
          {'stream_id': '1', 'name': 'First catalog'}
        ],
        scheduleSave: false);
    final other =
        original.copyWith(name: 'Other', baseUrl: 'http://other.test');
    await state.addAccount(other);
    state.setAccountCache(
        other,
        'vod_streams',
        [
          {'stream_id': '1', 'name': 'Second catalog'}
        ],
        scheduleSave: false);
    await state.addToHistory(
        _item(other, '1', 'http://other.test/movie/Viewer/old/1.mp4'));
    await state.switchAccount(0);
    await state.updateAccount(0, original.copyWith(baseUrl: other.baseUrl));
    expect(state.getAccountCache(other, 'vod_streams')!.single['name'],
        'Second catalog');
    expect(state.watchHistory.map((e) => e.accountKey).toSet(),
        {original.continueAccountKey, other.continueAccountKey});
  });

  for (final userCase in [false, true]) {
    test(
        '${userCase ? 'username' : 'base path'} case change never reassigns history or auth URLs',
        () async {
      final state = AppState();
      addTearDown(state.dispose);
      await state.addAccount(original);
      final history = _item(original, '1',
          'http://provider.test:8080/base/movie/Viewer/old/1.mp4');
      await state.addToHistory(history);
      final changed = original.copyWith(
          name: 'Edited',
          password: 'different',
          username: userCase ? 'viewer' : original.username,
          baseUrl:
              userCase ? original.baseUrl : 'http://provider.test:8080/Base');
      await state.updateAccount(0, changed);
      expect(state.watchHistory.single.accountKey, original.continueAccountKey);
      expect(state.watchHistory.single.streamUrl, history.streamUrl);
      expect(state.recentByType('vod'), isEmpty);
    });
  }

  test('case-sensitive signed M3U source change does not migrate history',
      () async {
    final state = AppState();
    addTearDown(state.dispose);
    const old = Account(
        name: 'List',
        baseUrl: '',
        username: '',
        password: '',
        accountType: 'm3u',
        m3uUrl: 'https://playlist.test/list?signature=AbC');
    await state.addAccount(old);
    final history =
        _item(old, '1', 'https://cdn.test/video.mp4?signature=Keep');
    await state.addToHistory(history);
    await state.updateAccount(
        0,
        old.copyWith(
            name: 'New', m3uUrl: 'https://playlist.test/list?signature=abc'));
    expect(state.watchHistory.single.accountKey, old.continueAccountKey);
    expect(state.watchHistory.single.streamUrl, history.streamUrl);
  });

  for (final field in ['watchHistory', 'accounts', 'activeAccountIndex']) {
    test(
        'failed $field write restores account/history/removals and permits retry',
        () async {
      final store = _FailOncePreferences();
      SharedPreferencesStorePlatform.instance = store;
      final state = AppState();
      addTearDown(state.dispose);
      await state.addAccount(original);
      final history = _item(original, '1',
          'http://provider.test:8080/base/movie/Viewer/old/1.mp4');
      final removed = _item(original, '2',
          'http://provider.test:8080/base/series/Viewer/old/2.mp4',
          series: true);
      await state.addToHistory(history);
      await state.addToHistory(removed);
      await state.removeFromHistory(removed);
      await state.toggleFavorite(original, 'vod', '1');
      await state.toggleWatchLater(WatchLaterItem(
          id: '1',
          title: 'Later',
          imageUrl: '',
          type: 'vod',
          accountKey: original.continueAccountKey,
          addedAt: DateTime.utc(2026)));
      final before = Map<String, Object>.from(await store.getAll());
      store.failKey = 'flutter.$field';
      store.throwFailure = field == 'watchHistory';
      final edited = original.copyWith(name: 'Family', password: 'new');
      await expectLater(
          state.updateAccount(0, edited), throwsA(isA<StateError>()));
      expect(state.accounts.single.continueAccountKey,
          original.continueAccountKey);
      expect(state.watchHistory.single.toJson(), history.toJson());
      expect(state.isRemovedFromContinue(removed), isTrue);
      expect(state.isInWatchLater(original, 'vod', '1'), isTrue);
      expect(await store.getAll(), before);
      await state.updateAccount(0, edited);
      expect(
          state.accounts.single.continueAccountKey, edited.continueAccountKey);
      expect(state.watchHistory.single.accountKey, edited.continueAccountKey);
      expect(
          state.isRemovedFromContinue(
              removed.copyWith(accountKey: edited.continueAccountKey)),
          isTrue);
    });
  }

  for (final collision in ['username', 'path', 'm3u']) {
    test(
        'case-only $collision edit opts into exact identity without inheriting content',
        () async {
      final state = AppState();
      addTearDown(state.dispose);
      final before = collision == 'm3u'
          ? const Account(
              name: 'List',
              baseUrl: '',
              username: '',
              password: '',
              accountType: 'm3u',
              m3uUrl: 'https://playlist.test/list?signature=AbC')
          : original;
      final candidate = switch (collision) {
        'username' => before.copyWith(username: 'viewer'),
        'path' => before.copyWith(baseUrl: 'http://provider.test:8080/Base'),
        _ =>
          before.copyWith(m3uUrl: 'https://playlist.test/list?signature=abc'),
      };
      expect(candidate.accountKey,
          before.accountKey); // Legacy collision reproduced.
      await state.addAccount(before);
      await state
          .addToHistory(_item(before, '1', 'https://content.test/1.mp4'));
      await state.toggleFavorite(before, 'vod', '1');
      state.setAccountCache(
          before,
          'vod_streams',
          [
            {'stream_id': '1', 'name': 'Old identity'}
          ],
          scheduleSave: false);
      await state.updateAccount(0, candidate);
      final effective = state.accounts.single;
      expect(effective.useExactContentIdentity, isTrue);
      expect(effective.accountKey, isNot(before.accountKey));
      expect(state.watchHistory.single.accountKey, before.continueAccountKey);
      expect(state.recentByType('vod'), isEmpty);
      expect(state.getAccountCache(effective, 'vod_streams'), isNull);
      expect(state.favoritesFor(effective, 'vod'), isEmpty);
      expect(Account.fromJson(effective.toJson()).accountKey,
          effective.accountKey);
      await state.addToHistory(
          _item(effective, '1', 'https://new-content.test/1.mp4'));
      await state.updateAccount(0, effective.copyWith(name: 'Renamed exact'));
      final renamed = state.accounts.single;
      expect(renamed.useExactContentIdentity, isTrue);
      expect(renamed.accountKey, effective.accountKey);
      expect(
          state.watchHistory
              .where((e) => e.accountKey == before.continueAccountKey),
          hasLength(1));
      expect(state.recentByType('vod').single.streamUrl,
          'https://new-content.test/1.mp4');
      final prefs = await SharedPreferences.getInstance();
      final rawLegacy =
          _item(before, 'legacy', 'https://old-content.test/legacy.mp4')
              .copyWith(accountKey: before.accountKey);
      await prefs.setString(
          'watchHistory',
          jsonEncode([
            ...state.watchHistory.map((e) => e.toJson()),
            rawLegacy.toJson(),
          ]));
      final restored = AppState();
      addTearDown(restored.dispose);
      await restored.load(loadPersistentCache: false);
      expect(restored.accounts.single.useExactContentIdentity, isTrue);
      expect(restored.accounts.single.accountKey, renamed.accountKey);
      expect(
          restored.watchHistory.singleWhere((e) => e.id == 'legacy').accountKey,
          before.accountKey);
      expect(restored.getAccountCache(restored.accounts.single, 'vod_streams'),
          isNull);
    });
  }

  test(
      'adding the missing http scheme during credential correction preserves scope content',
      () async {
    final state = AppState();
    addTearDown(state.dispose);
    final schemeless = original.copyWith(baseUrl: 'provider.test:8080/base');
    await state.addAccount(schemeless);
    await state.addToHistory(_item(schemeless, '1',
        'http://provider.test:8080/base/movie/Viewer/old/1.mp4'));
    final corrected = original.copyWith(password: 'correct');
    await state.updateAccount(0, corrected);
    expect(state.watchHistory.single.accountKey, corrected.continueAccountKey);
    expect(Uri.parse(state.watchHistory.single.streamUrl).pathSegments[3],
        'correct');
  });
}

WatchedItem _item(Account account, String id, String source,
        {bool series = false}) =>
    WatchedItem(
        id: id,
        title: 'Contenido $id',
        imageUrl: '',
        streamUrl: source,
        type: series ? 'series' : 'vod',
        watchedAt: DateTime.utc(2026, 1, 1),
        progressSeconds: 120,
        durationSeconds: 3600,
        parentId: series ? 'parent-1' : null,
        accountKey: account.continueAccountKey);

class _FailOncePreferences extends InMemorySharedPreferencesStore {
  _FailOncePreferences() : super.empty();
  String? failKey;
  bool throwFailure = false;
  @override
  Future<bool> setValue(String valueType, String key, Object value) async {
    if (key == failKey) {
      failKey = null;
      if (throwFailure) throw StateError('Injected write failure');
      return false;
    }
    return super.setValue(valueType, key, value);
  }
}
