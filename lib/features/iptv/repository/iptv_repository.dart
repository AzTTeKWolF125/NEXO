import '../local/cache_service.dart';
import '../models/iptv_models.dart';
import '../protocols/iptv_protocol.dart';
import '../services/auth_service.dart';
import '../services/player_service.dart';

class IptvRepository {
  final IptvProtocol protocol;
  final AuthService authService;
  final CacheService cache;

  IptvRepository({
    required this.protocol,
    required this.authService,
    required this.cache,
  });

  Future<bool> signIn(String baseUrl, String username, String password) async {
    final resp = await authService.login(baseUrl, username, password);
    return resp.authToken != null;
  }

  Future<List<Category>> getLiveCategories(String baseUrl, String authToken,
      {bool refresh = false}) async {
    final cacheKey = 'live_categories:$baseUrl';
    if (!refresh) {
      final cached = cache.get<List<Category>>(cacheKey);
      if (cached != null) return cached;
    }

    final categories = await protocol.getLiveCategories(baseUrl, authToken);
    cache.set(cacheKey, categories, ttl: const Duration(minutes: 15));
    return categories;
  }

  Future<List<IptvStream>> getLiveStreams(String baseUrl, String authToken,
      {String? categoryId, bool refresh = false}) async {
    final cacheKey = 'live_streams:$baseUrl:${categoryId ?? 'all'}';
    if (!refresh) {
      final cached = cache.get<List<IptvStream>>(cacheKey);
      if (cached != null) return cached;
    }

    final streams =
        await protocol.getLiveStreams(baseUrl, authToken, categoryId: categoryId);
    cache.set(cacheKey, streams, ttl: const Duration(minutes: 10));
    return streams;
  }

  Future<List<Category>> getVodCategories(String baseUrl, String authToken,
      {bool refresh = false}) async {
    final cacheKey = 'vod_categories:$baseUrl';
    if (!refresh) {
      final cached = cache.get<List<Category>>(cacheKey);
      if (cached != null) return cached;
    }

    final categories = await protocol.getVodCategories(baseUrl, authToken);
    cache.set(cacheKey, categories, ttl: const Duration(minutes: 15));
    return categories;
  }

  Future<List<IptvStream>> getVodStreams(String baseUrl, String authToken,
      {String? categoryId, bool refresh = false}) async {
    final cacheKey = 'vod_streams:$baseUrl:${categoryId ?? 'all'}';
    if (!refresh) {
      final cached = cache.get<List<IptvStream>>(cacheKey);
      if (cached != null) return cached;
    }

    final streams =
        await protocol.getVodStreams(baseUrl, authToken, categoryId: categoryId);
    cache.set(cacheKey, streams, ttl: const Duration(minutes: 10));
    return streams;
  }

  Future<List<Category>> getSeriesCategories(String baseUrl, String authToken,
      {bool refresh = false}) async {
    final cacheKey = 'series_categories:$baseUrl';
    if (!refresh) {
      final cached = cache.get<List<Category>>(cacheKey);
      if (cached != null) return cached;
    }

    final categories = await protocol.getSeriesCategories(baseUrl, authToken);
    cache.set(cacheKey, categories, ttl: const Duration(minutes: 15));
    return categories;
  }

  Future<List<IptvStream>> getSeriesStreams(String baseUrl, String authToken,
      {String? categoryId, bool refresh = false}) async {
    final cacheKey = 'series_streams:$baseUrl:${categoryId ?? 'all'}';
    if (!refresh) {
      final cached = cache.get<List<IptvStream>>(cacheKey);
      if (cached != null) return cached;
    }

    final streams = await protocol.getSeriesStreams(baseUrl, authToken,
        categoryId: categoryId);
    cache.set(cacheKey, streams, ttl: const Duration(minutes: 10));
    return streams;
  }

  Future<List<EpgEntry>> getShortEpg(String baseUrl, String authToken) async {
    return protocol.getShortEpg(baseUrl, authToken);
  }

  /// Prepara los metadatos para reproducción (url, headers, type) usando el
  /// `PlayerService` local. Esto mantiene la integración opcional con la UI.
  Future<Map<String, dynamic>> preparePlayback({
    required String baseUrl,
    required IptvStream stream,
    String format = 'm3u8',
    String? username,
    String? password,
    String? authToken,
  }) async {
    final player = PlayerService();
    return player.preparePlayback(
      baseUrl: baseUrl,
      stream: stream,
      format: format,
      username: username,
      password: password,
      authToken: authToken,
    );
  }
}

