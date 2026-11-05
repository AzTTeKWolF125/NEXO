import 'package:dio/dio.dart';

Dio buildNexoDio() {
  return Dio(
    BaseOptions(
      connectTimeout: const Duration(seconds: 12),
      receiveTimeout: const Duration(seconds: 20),
      sendTimeout: const Duration(seconds: 12),
      headers: const {
        'Accept': 'application/json, text/plain, */*',
        'Accept-Language': 'es-EC,es;q=0.9,en;q=0.7',
        'User-Agent': 'NEXO',
        'X-Requested-With': 'com.nexo.player',
      },
      followRedirects: true,
      validateStatus: (status) =>
          status != null && status >= 200 && status < 500,
    ),
  );
}
