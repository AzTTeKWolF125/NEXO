import 'package:dio/dio.dart';

/// Interceptor simple que añade un header de autenticación si `authToken`
/// está presente. No modifica UI; queda disponible para ser usado por `HttpClient`.
class AuthInterceptor extends Interceptor {
  final String? authToken;

  AuthInterceptor({this.authToken});

  @override
  void onRequest(RequestOptions options, RequestInterceptorHandler handler) {
    if (authToken != null && authToken!.isNotEmpty) {
      options.headers['Authorization'] = 'Bearer $authToken';
    }
    super.onRequest(options, handler);
  }
}
