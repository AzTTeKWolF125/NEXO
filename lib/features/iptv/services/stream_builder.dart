import '../models/iptv_models.dart';
import '../utils/url_helpers.dart';

/// Servicio encargado de construir URLs de streaming desde la información
/// del stream y las credenciales del usuario.
class StreamBuilderService {
  /// Construye una URL reproducible. No realiza llamadas de red.
  /// Soporta varios patrones de Xtream/M3U: cuando `stream.streamId` es una URL
  /// devuelve la URL tal cual; si `username`/`password` se proveen, forma
  /// la ruta `/streaming/users/{user}/{pass}/{id}/{format}`.
  String buildStreamUrl(
      {required String baseUrl,
      required IptvStream stream,
      String format = 'ts',
      String? username,
      String? password}) {
    // Si el streamId ya es una URL absoluta, úsala directamente
    final sid = stream.streamId;
    if (sid.startsWith('http://') || sid.startsWith('https://')) return sid;

    final cleanBase = baseUrl.endsWith('/')
        ? baseUrl.substring(0, baseUrl.length - 1)
        : baseUrl;

    final idPart = Uri.encodeComponent(stream.customSid ?? sid);

    if (username != null && password != null) {
      final user = Uri.encodeComponent(username);
      final pass = Uri.encodeComponent(password);
      return joinBase(cleanBase, 'streaming/users/$user/$pass/$idPart/$format');
    }

    // Fallback generic path
    return joinBase(cleanBase, 'streaming/$idPart.$format');
  }

  /// Construye headers recomendados para reproducción (User-Agent, Accept) y
  /// añade `Authorization` si se proporciona un token.
  Map<String, String> buildHeaders(
      {String? authToken, String userAgent = 'NEXO'}) {
    final headers = <String, String>{
      'User-Agent': userAgent,
      'Accept': 'video/mp2t, application/vnd.apple.mpegurl, */*',
    };
    if (authToken != null && authToken.isNotEmpty) {
      headers['Authorization'] = 'Bearer $authToken';
    }
    return headers;
  }

  /// Prepara la info completa para el reproductor: `url`, `headers` y `type`.
  Map<String, dynamic> preparePlaybackInfo(
      {required String baseUrl,
      required IptvStream stream,
      String format = 'ts',
      String? username,
      String? password,
      String? authToken}) {
    final url = buildStreamUrl(
        baseUrl: baseUrl,
        stream: stream,
        format: format,
        username: username,
        password: password);
    final headers = buildHeaders(authToken: authToken);
    return {
      'url': url,
      'headers': headers,
      'type': format,
    };
  }
}
