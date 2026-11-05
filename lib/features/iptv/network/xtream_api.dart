import 'dart:convert';

import 'http_client.dart';
import '../models/auth_response.dart';
import '../models/iptv_models.dart';

class XtreamApi {
  final HttpClient httpClient;

  XtreamApi({required this.httpClient});

  Future<AuthResponse> login(String baseUrl, String username, String password) async {
    final resp = await httpClient.postForm(baseUrl, {'action': 'login', 'username': username, 'password': password});
    final dynamic data = resp.data is String ? jsonDecode(resp.data as String) : resp.data;
    return AuthResponse.fromJson(Map<String, dynamic>.from(data as Map));
  }

  Future<List<Category>> getLiveCategories(String baseUrl, String authToken) async {
    final resp = await httpClient.postForm(baseUrl, {'action': 'get_live_categories', 'auth_token': authToken});
    final dynamic data = resp.data is String ? jsonDecode(resp.data as String) : resp.data;

    // xtream sometimes returns a list or an object with data field
    if (data is List) {
      return data.map((e) => Category.fromJson(Map<String, dynamic>.from(e as Map))).toList();
    }
    if (data is Map && data['data'] is List) {
      return (data['data'] as List).map((e) => Category.fromJson(Map<String, dynamic>.from(e as Map))).toList();
    }
    return [];
  }

  Future<List<IptvStream>> getLiveStreams(String baseUrl, String authToken, {String? categoryId}) async {
    final form = {'action': 'get_live_streams', 'auth_token': authToken};
    if (categoryId != null) form['category_id'] = categoryId;
    final resp = await httpClient.postForm(baseUrl, form);
    final dynamic data = resp.data is String ? jsonDecode(resp.data as String) : resp.data;

    if (data is List) {
      return data.map((e) => IptvStream.fromJson(Map<String, dynamic>.from(e as Map))).toList();
    }
    if (data is Map && data['data'] is List) {
      return (data['data'] as List).map((e) => IptvStream.fromJson(Map<String, dynamic>.from(e as Map))).toList();
    }
    return [];
  }

  Future<List<EpgEntry>> getShortEpg(String baseUrl, String authToken) async {
    final resp = await httpClient.postForm(baseUrl, {'action': 'get_short_epg', 'auth_token': authToken});
    final dynamic data = resp.data is String ? jsonDecode(resp.data as String) : resp.data;

    if (data is List) {
      return data.map((e) => EpgEntry.fromJson(Map<String, dynamic>.from(e as Map))).toList();
    }
    if (data is Map && data['data'] is List) {
      return (data['data'] as List).map((e) => EpgEntry.fromJson(Map<String, dynamic>.from(e as Map))).toList();
    }
    return [];
  }
}
