import '../models/models.dart';
import '../state/app_state.dart';
import 'api_service.dart';

class RecommendationService {
  RecommendationService._();

  static List<Map<String, String>> buildSeriesRecommendations({
    required Map current,
    required ApiService api,
    required AppState state,
    int limit = 30,
  }) {
    final currentId = '${current['series_id'] ?? current['id'] ?? ''}'.trim();
    if (currentId.isEmpty) return const [];
    final categoryId = '${current['category_id'] ?? ''}';
    final catalog =
        state.getAccountCache(api.account, 'series', allowExpired: true) ??
            const [];
    final candidates = catalog
        .whereType<Map>()
        .where((series) => '${series['series_id'] ?? ''}' != currentId)
        .toList(growable: false);

    int compareRating(Map a, Map b) => _ratingOf(b).compareTo(_ratingOf(a));
    final sameCategory = candidates
        .where(
          (series) =>
              categoryId.isNotEmpty &&
              '${series['category_id'] ?? ''}' == categoryId,
        )
        .toList(growable: true)
      ..sort(compareRating);
    final other = candidates
        .where(
          (series) =>
              categoryId.isEmpty ||
              '${series['category_id'] ?? ''}' != categoryId,
        )
        .toList(growable: true)
      ..sort(compareRating);

    final result = <Map<String, String>>[];
    final seen = <String>{currentId};
    for (final series in [...sameCategory, ...other]) {
      if (result.length >= limit) break;
      final id = '${series['series_id'] ?? ''}'.trim();
      if (id.isEmpty || !seen.add(id)) continue;
      final title = '${series['name'] ?? series['title'] ?? 'Serie'}'.trim();
      result.add(<String, String>{
        'id': 'series:$id',
        'seriesId': id,
        'title': title.isEmpty ? 'Serie' : title,
        'parentId': id,
        'parentTitle': title.isEmpty ? 'Serie' : title,
        'imageUrl': '${series['cover'] ?? series['stream_icon'] ?? ''}',
        'categoryId': '${series['category_id'] ?? ''}',
        'rating': _ratingOf(series).toStringAsFixed(1),
        'recommendation': 'true',
        'recommendationRoot': 'true',
        'itemType': 'series',
        'url': '',
      });
    }
    return result;
  }

  static List<Map<String, String>> buildMoviePlaylist({
    required Map current,
    required ApiService api,
    required AppState state,
    int resumeSeconds = 0,
    int limit = 60,
  }) {
    final currentId = '${current['stream_id'] ?? current['id'] ?? ''}';
    final currentEntry = _playlistEntry(current, api);
    if (currentId.isEmpty || currentEntry == null) return const [];
    if (resumeSeconds > 0) {
      currentEntry['resumeSeconds'] = '$resumeSeconds';
    }

    final categoryId = '${current['category_id'] ?? ''}';
    final catalog =
        state.getAccountCache(api.account, 'vod_streams', allowExpired: true) ??
            const [];
    final candidates = catalog
        .whereType<Map>()
        .where((movie) => '${movie['stream_id'] ?? ''}' != currentId)
        .toList(growable: false);

    int compareRating(Map a, Map b) => _ratingOf(b).compareTo(_ratingOf(a));

    final sameCategory = candidates
        .where(
          (movie) =>
              categoryId.isNotEmpty &&
              '${movie['category_id'] ?? ''}' == categoryId,
        )
        .toList(growable: true)
      ..sort(compareRating);
    final other = candidates
        .where(
          (movie) =>
              categoryId.isEmpty ||
              '${movie['category_id'] ?? ''}' != categoryId,
        )
        .toList(growable: true)
      ..sort(compareRating);

    final result = <Map<String, String>>[currentEntry];
    final seen = <String>{currentId};
    for (final movie in [...sameCategory, ...other]) {
      if (result.length >= limit + 1) break;
      final id = '${movie['stream_id'] ?? ''}';
      if (id.isEmpty || !seen.add(id)) continue;
      final entry = _playlistEntry(movie, api);
      if (entry != null) result.add(entry);
    }
    return result;
  }

  static List<Map<String, String>> buildMoviePlaylistFromHistory({
    required WatchedItem item,
    required ApiService api,
    required AppState state,
  }) {
    final catalog =
        state.getAccountCache(api.account, 'vod_streams', allowExpired: true) ??
            const [];
    final match = catalog.whereType<Map>().cast<Map?>().firstWhere(
          (movie) => '${movie?['stream_id'] ?? ''}' == item.id,
          orElse: () => null,
        );
    final current = match ??
        <String, dynamic>{
          'stream_id': item.id,
          'name': item.title,
          'stream_icon': item.imageUrl,
          'stream_url': item.streamUrl,
        };
    return buildMoviePlaylist(
      current: current,
      api: api,
      state: state,
      resumeSeconds: item.progressSeconds,
    );
  }

  static Map<String, String>? _playlistEntry(Map movie, ApiService api) {
    final id = '${movie['stream_id'] ?? movie['id'] ?? ''}'.trim();
    if (id.isEmpty) return null;
    final extension = '${movie['container_extension'] ?? 'mp4'}'.trim();
    final directUrl = '${movie['stream_url'] ?? ''}'.trim();
    final title = '${movie['name'] ?? movie['title'] ?? 'Pelicula'}'.trim();
    return <String, String>{
      'id': id,
      'title': title.isEmpty ? 'Pelicula' : title,
      'url': directUrl.isNotEmpty ? directUrl : api.vodUrl(id, extension),
      'imageUrl': '${movie['stream_icon'] ?? movie['imageUrl'] ?? ''}',
      'categoryId': '${movie['category_id'] ?? ''}',
      'rating': _ratingOf(movie).toStringAsFixed(1),
      'recommendation': 'true',
    };
  }

  static double _ratingOf(Map movie) {
    for (final key in const ['rating', 'rating_5based', 'tmdb_rating']) {
      final value = movie[key];
      if (value is num) return value.toDouble();
      final parsed = double.tryParse('$value'.replaceAll(',', '.'));
      if (parsed != null) return parsed;
    }
    return 0;
  }
}
