import 'package:dio/dio.dart';

import '../local/cache_service.dart';
import '../network/http_client.dart';
import '../network/xtream_api.dart';
import '../protocols/xtream_protocol_impl.dart';
import '../repository/iptv_repository.dart';
import '../services/auth_service.dart';

class IptvModule {
  static IptvRepository? _repository;

  /// Inicializa el módulo IPTV y devuelve un singleton de `IptvRepository`.
  static IptvRepository init({Dio? dio}) {
    if (_repository != null) return _repository!;

    final httpClient = HttpClient(dio: dio);
    final xtreamApi = XtreamApi(httpClient: httpClient);
    final cache = CacheService();
    final auth = AuthService(xtreamApi: xtreamApi, cache: cache);

    _repository = IptvRepository(
      protocol: XtreamProtocolImpl(httpClient: httpClient),
      authService: auth,
      cache: cache,
    );

    return _repository!;
  }

  static IptvRepository repository() {
    if (_repository == null) throw Exception('IptvModule not initialized. Call IptvModule.init() first.');
    return _repository!;
  }
}
