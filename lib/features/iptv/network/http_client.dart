import 'package:dio/dio.dart';

class HttpClient {
  static const Duration _minimumRequestSpacing = Duration(milliseconds: 1400);
  static Future<void> _requestGate = Future<void>.value();
  static DateTime? _lastRequestAt;

  final Dio dio;

  HttpClient({Dio? dio}) : dio = dio ?? Dio();

  /// Envía un POST form-url-encoded a `player_api.php` del servidor base.
  Future<Response> postForm(String baseUrl, Map<String, dynamic> form) async {
    await _waitForTurn();
    final url = baseUrl.endsWith('/')
        ? '${baseUrl}player_api.php'
        : '$baseUrl/player_api.php';
    final options = Options(
      contentType: Headers.formUrlEncodedContentType,
      headers: const {
        'Accept': 'application/json, text/plain, */*',
        'Accept-Language': 'es-EC,es;q=0.9,en;q=0.7',
        'User-Agent': 'NEXO',
        'X-Requested-With': 'com.nexo.player',
        'Connection': 'keep-alive',
        'Keep-Alive': 'timeout=300, max=1000',
      },
    );
    return dio.post(url, data: form, options: options);
  }

  static Future<void> _waitForTurn() {
    final next = _requestGate.then((_) async {
      final lastRequestAt = _lastRequestAt;
      if (lastRequestAt != null) {
        final elapsed = DateTime.now().difference(lastRequestAt);
        if (elapsed < _minimumRequestSpacing) {
          await Future.delayed(_minimumRequestSpacing - elapsed);
        }
      }
      _lastRequestAt = DateTime.now();
    });
    _requestGate = next.catchError((_) {});
    return next;
  }
}
