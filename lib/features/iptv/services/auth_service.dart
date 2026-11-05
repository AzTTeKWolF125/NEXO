import 'dart:convert';

import 'package:shared_preferences/shared_preferences.dart';

import '../local/cache_service.dart';
import '../models/auth_response.dart';
import '../network/xtream_api.dart';

class AuthService {
  final XtreamApi xtreamApi;
  final CacheService cache;

  AuthService({required this.xtreamApi, required this.cache});

  Future<AuthResponse> login(String baseUrl, String username, String password) async {
    final resp = await xtreamApi.login(baseUrl, username, password);

    if (resp.authToken != null) {
      await _persistAuth(baseUrl, resp);
      cache.set('auth_token:$baseUrl', resp.authToken, ttl: const Duration(hours: 1));
    }

    return resp;
  }

  Future<void> _persistAuth(String baseUrl, AuthResponse resp) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString('iptv_auth:$baseUrl', jsonEncode(resp.toJson()));
  }

  Future<AuthResponse?> loadSavedAuth(String baseUrl) async {
    final prefs = await SharedPreferences.getInstance();
    final raw = prefs.getString('iptv_auth:$baseUrl');
    if (raw == null) return null;
    final json = jsonDecode(raw) as Map<String, dynamic>;
    return AuthResponse.fromJson(json);
  }
}
