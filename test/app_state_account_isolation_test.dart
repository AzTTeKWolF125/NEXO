import 'package:nexo_player/models/models.dart';
import 'package:nexo_player/state/app_state.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    SharedPreferences.setMockInitialValues({});
  });

  test('catalog and continue watching remain isolated by account', () async {
    final state = AppState();
    const first = Account(
      name: 'Primera',
      baseUrl: 'http://one.example:8080',
      username: 'same-user',
      password: 'one',
    );
    const second = Account(
      name: 'Segunda',
      baseUrl: 'http://two.example:8080',
      username: 'same-user',
      password: 'two',
    );

    await state.addAccount(first);
    state.setAccountCache(
      first,
      'live_streams',
      const [
        {'stream_id': '1', 'name': 'Canal uno'},
      ],
      scheduleSave: false,
    );
    await state.updateProgress(
      'episode-1',
      'series',
      120,
      1200,
      title: 'Cuenta uno',
      streamUrl: 'http://one.example/series/episode-1.ts',
      parentId: 'series-1',
    );

    await state.addAccount(second);
    state.setAccountCache(
      second,
      'live_streams',
      const [
        {'stream_id': '2', 'name': 'Canal dos'},
      ],
      scheduleSave: false,
    );
    await state.updateProgress(
      'episode-1',
      'series',
      30,
      1200,
      title: 'Cuenta dos',
      streamUrl: 'http://two.example/series/episode-1.ts',
      parentId: 'series-1',
    );

    expect(
        state.getAccountCache(first, 'live_streams')!.first['stream_id'], '1');
    expect(
      state.getAccountCache(second, 'live_streams')!.first['stream_id'],
      '2',
    );
    expect(state.recentByType('series').single.title, 'Cuenta dos');

    await state.switchAccount(0);
    expect(state.recentByType('series').single.title, 'Cuenta uno');
  });

  test('local account is not treated as Xtream', () {
    const local = Account(
      name: 'Local',
      baseUrl: '',
      username: 'local',
      password: '',
      accountType: 'local',
    );

    expect(local.isLocal, isTrue);
    expect(local.isXtream, isFalse);
    expect(local.isM3u, isFalse);
  });

  test('adding the same server account updates instead of duplicating',
      () async {
    final state = AppState();
    const first = Account(
      name: 'Original',
      baseUrl: 'http://same.example:8080',
      username: 'user',
      password: 'old',
    );
    const updated = Account(
      name: 'Actualizada',
      baseUrl: 'http://same.example:8080',
      username: 'user',
      password: 'new',
    );

    await state.addAccount(first);
    await state.addAccount(updated);

    expect(state.accounts, hasLength(1));
    expect(state.activeAccount?.name, 'Actualizada');
    expect(state.activeAccount?.password, 'new');
  });
}
