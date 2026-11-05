import 'package:nexo_player/models/models.dart';
import 'package:nexo_player/services/api_service.dart';
import 'package:nexo_player/services/recommendation_service.dart';
import 'package:nexo_player/state/app_state.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() {
    SharedPreferences.setMockInitialValues({});
  });

  test('watch later persists and remains isolated by account', () async {
    const first = Account(
      name: 'Sala',
      baseUrl: 'http://one.example',
      username: 'user',
      password: 'one',
    );
    const second = Account(
      name: 'Dormitorio',
      baseUrl: 'http://two.example',
      username: 'user',
      password: 'two',
    );
    final state = AppState();
    await state.addAccount(first);
    await state.toggleWatchLater(
      WatchLaterItem(
        id: 'movie-1',
        title: 'Pelicula uno',
        imageUrl: 'http://images.example/1.jpg',
        type: 'vod',
        accountKey: first.continueAccountKey,
        addedAt: DateTime.utc(2026, 1, 1),
      ),
    );
    await state.addAccount(second);

    expect(state.watchLaterFor(first), hasLength(1));
    expect(state.watchLaterFor(second), isEmpty);

    final restored = AppState();
    await restored.load();
    expect(restored.watchLaterFor(first).single.id, 'movie-1');
    expect(restored.watchLaterFor(second), isEmpty);
  });

  test('recommendations prefer same genre and then highest rating', () async {
    const account = Account(
      name: 'Sala',
      baseUrl: 'http://catalog.example:8080',
      username: 'user',
      password: 'pass',
    );
    final state = AppState();
    await state.addAccount(account);
    state.setAccountCache(
      account,
      'vod_streams',
      const [
        {
          'stream_id': 'current',
          'name': 'Actual',
          'category_id': 'action',
          'rating': '6.0',
        },
        {
          'stream_id': 'same-low',
          'name': 'Mismo genero 7',
          'category_id': 'action',
          'rating': '7.0',
        },
        {
          'stream_id': 'other-high',
          'name': 'Otro genero 10',
          'category_id': 'drama',
          'rating': '10.0',
        },
        {
          'stream_id': 'same-high',
          'name': 'Mismo genero 9',
          'category_id': 'action',
          'rating': '9.0',
        },
      ],
      scheduleSave: false,
    );

    final playlist = RecommendationService.buildMoviePlaylist(
      current: const {
        'stream_id': 'current',
        'name': 'Actual',
        'category_id': 'action',
        'rating': '6.0',
      },
      api: ApiService(account),
      state: state,
      resumeSeconds: 135,
    );

    expect(
      playlist.map((item) => item['id']).toList(),
      ['current', 'same-high', 'same-low', 'other-high'],
    );
    expect(playlist.first['resumeSeconds'], '135');
  });

  test('series recommendations are roots and prefer the same genre', () async {
    const account = Account(
      name: 'Sala',
      baseUrl: 'http://catalog.example:8080',
      username: 'user',
      password: 'pass',
    );
    final state = AppState();
    await state.addAccount(account);
    state.setAccountCache(
      account,
      'series',
      const [
        {
          'series_id': 'current',
          'name': 'Actual',
          'category_id': 'drama',
          'rating': '6.0',
        },
        {
          'series_id': 'same-low',
          'name': 'Drama 7',
          'category_id': 'drama',
          'rating': '7.0',
        },
        {
          'series_id': 'other-high',
          'name': 'Comedia 10',
          'category_id': 'comedy',
          'rating': '10.0',
        },
        {
          'series_id': 'same-high',
          'name': 'Drama 9',
          'category_id': 'drama',
          'rating': '9.0',
        },
      ],
      scheduleSave: false,
    );

    final recommendations = RecommendationService.buildSeriesRecommendations(
      current: const {
        'series_id': 'current',
        'name': 'Actual',
        'category_id': 'drama',
      },
      api: ApiService(account),
      state: state,
    );

    expect(
      recommendations.map((item) => item['seriesId']).toList(),
      ['same-high', 'same-low', 'other-high'],
    );
    expect(recommendations, everyElement(containsPair('url', '')));
    expect(
      recommendations,
      everyElement(containsPair('recommendationRoot', 'true')),
    );
  });

  test('movie catalog offers 60 unique options without another server request',
      () async {
    const account = Account(
        name: 'QA',
        baseUrl: 'http://catalog.example',
        username: 'test',
        password: 'test');
    final state = AppState();
    final catalog = List.generate(
        2000,
        (i) => <String, dynamic>{
              'stream_id': '$i',
              'name': 'Movie $i',
              'category_id': i.isEven ? 'action' : 'drama',
              'rating': '${i % 10}',
            });
    state.setAccountCache(account, 'vod_streams', catalog, scheduleSave: false);
    final playlist = RecommendationService.buildMoviePlaylist(
        current: catalog.first, api: ApiService(account), state: state);
    expect(playlist, hasLength(61));
    expect(playlist.map((item) => item['id']).toSet(), hasLength(61));
    expect(
        playlist.skip(1), everyElement(containsPair('categoryId', 'action')));
    await Future<void>.delayed(Duration.zero);
    state.dispose();
  });
}
