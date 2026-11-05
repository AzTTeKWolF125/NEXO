import '../local/cache_service.dart';
import '../models/iptv_models.dart';
import '../network/xtream_api.dart';

class EpgService {
  final XtreamApi xtreamApi;
  final CacheService cache;

  EpgService({required this.xtreamApi, required this.cache});

  Future<List<EpgEntry>> getShortEpg(String baseUrl, String authToken) async {
    final cacheKey = 'short_epg:$baseUrl';
    final cached = cache.get<List<EpgEntry>>(cacheKey);
    if (cached != null) return cached;

    // Dejar implementación real para etapas posteriores; por ahora pedir al API y mapear.
    final resp = await xtreamApi.getShortEpg(baseUrl, authToken);
    cache.set(cacheKey, resp, ttl: const Duration(minutes: 5));
    return resp;
  }
}
