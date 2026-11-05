import 'dart:collection';
import 'package:nexo_player/models/models.dart';
import 'package:nexo_player/state/app_state.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

class CountingCatalog extends ListBase<dynamic> {
  final List<dynamic> values;
  int reads = 0;
  CountingCatalog(this.values);
  @override
  int get length => values.length;
  @override
  set length(int value) => values.length = value;
  @override
  dynamic operator [](int index) {
    reads++;
    return values[index];
  }

  @override
  void operator []=(int index, dynamic value) => values[index] = value;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const account = Account(
      name: 'Test',
      baseUrl: 'http://test.example',
      username: 'test',
      password: 'test');
  late AppState state;
  setUp(() async {
    SharedPreferences.setMockInitialValues({});
    state = AppState();
    await state.addAccount(account);
  });
  tearDown(() async {
    await Future<void>.delayed(Duration.zero);
    state.dispose();
  });
  WatchedItem item(String id,
          {String type = 'vod',
          String? parent,
          String url = '',
          bool completed = false,
          String? owner}) =>
      WatchedItem(
        id: id,
        title: id,
        imageUrl: '',
        streamUrl: url,
        type: type,
        watchedAt: DateTime(2026),
        progressSeconds: 120,
        durationSeconds: 3600,
        parentId: parent,
        completed: completed,
        accountKey: owner ?? account.continueAccountKey,
      );

  test('300 history entries scan a 20000-item catalog only once', () {
    state.watchHistory.addAll(List.generate(300, (i) => item('${19999 - i}')));
    final catalog =
        CountingCatalog(List.generate(20000, (i) => {'stream_id': '$i'}));
    state.setAccountCache(account, 'vod_streams', catalog, scheduleSave: false);
    catalog.reads = 0;
    final result = state.recentByType('vod');
    expect(result.map((e) => e.id), List.generate(20, (i) => '${19999 - i}'));
    expect(catalog.reads, lessThanOrEqualTo(20000));
  });

  test('unloaded catalog preserves history; loaded empty catalog removes it',
      () {
    state.watchHistory.add(item('one'));
    expect(state.recentByType('vod'), hasLength(1));
    state.setAccountCache(account, 'vod_streams', [], scheduleSave: false);
    expect(state.recentByType('vod'), isEmpty);
  });

  test('URL fallback survives changed IDs without admitting another account',
      () {
    state.watchHistory.addAll([
      item('old', url: 'http://test.example/sample.mp4'),
      item('missing'),
      item('done', completed: true),
      item('other', owner: 'other-account'),
    ]);
    state.setAccountCache(
        account,
        'vod_streams',
        [
          {'stream_id': 'new', 'stream_url': 'http://test.example/sample.mp4'},
          {'stream_id': 'done'},
          {'stream_id': 'other'},
          null,
        ],
        scheduleSave: false);
    expect(state.recentByType('vod').map((e) => e.id), ['old']);
  });

  test('series deduplicate parent and retain most recent episode in one pass',
      () {
    state.watchHistory.addAll([
      item('new-episode', type: 'series', parent: 'one'),
      item('old-episode', type: 'series', parent: 'one'),
      item('another', type: 'series', parent: 'two'),
      item('removed', type: 'series', parent: 'gone'),
    ]);
    state.setAccountCache(
        account,
        'series',
        [
          {'series_id': 'one'},
          {'series_id': 'two'},
        ],
        scheduleSave: false);
    expect(state.recentByType('series').map((e) => e.id),
        ['new-episode', 'another']);
  });

  test('catalog refresh does not leave a stale membership index', () {
    state.watchHistory.addAll([item('one'), item('two')]);
    state.setAccountCache(
        account,
        'vod_streams',
        [
          {'stream_id': 'one'}
        ],
        scheduleSave: false);
    expect(state.recentByType('vod').map((e) => e.id), ['one']);
    state.setAccountCache(
        account,
        'vod_streams',
        [
          {'stream_id': 'two'}
        ],
        scheduleSave: false);
    expect(state.recentByType('vod').map((e) => e.id), ['two']);
  });
}
