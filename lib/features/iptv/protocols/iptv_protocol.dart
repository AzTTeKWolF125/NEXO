import '../models/auth_response.dart';
import '../models/iptv_models.dart';

abstract class IptvProtocol {
  Future<AuthResponse> login(String baseUrl, String username, String password);

  Future<List<Category>> getLiveCategories(String baseUrl, String authToken);

  Future<List<IptvStream>> getLiveStreams(
    String baseUrl,
    String authToken, {
    String? categoryId,
  });

  Future<List<Category>> getVodCategories(String baseUrl, String authToken);

  Future<List<IptvStream>> getVodStreams(
    String baseUrl,
    String authToken, {
    String? categoryId,
  });

  Future<List<Category>> getSeriesCategories(String baseUrl, String authToken);

  Future<List<IptvStream>> getSeriesStreams(
    String baseUrl,
    String authToken, {
    String? categoryId,
  });

  Future<List<EpgEntry>> getShortEpg(String baseUrl, String authToken);

  Future<Map<String, dynamic>?> getAccountInfo(
    String baseUrl,
    String authToken,
  );
}
