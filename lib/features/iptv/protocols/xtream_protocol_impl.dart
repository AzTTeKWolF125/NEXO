import 'dart:convert';

import '../network/http_client.dart';
import '../models/auth_response.dart';
import '../models/iptv_models.dart';
import 'iptv_protocol.dart';

class XtreamProtocolImpl implements IptvProtocol {
  final HttpClient httpClient;

  XtreamProtocolImpl({required this.httpClient});

  @override
  Future<AuthResponse> login(
    String baseUrl,
    String username,
    String password,
  ) async {
    final resp = await httpClient.postForm(baseUrl, {
      'action': 'login',
      'username': username,
      'password': password,
    });
    final dynamic data =
        resp.data is String ? jsonDecode(resp.data as String) : resp.data;
    return AuthResponse.fromJson(Map<String, dynamic>.from(data as Map));
  }

  @override
  Future<List<Category>> getLiveCategories(
    String baseUrl,
    String authToken,
  ) async {
    final resp = await httpClient.postForm(
      baseUrl,
      {'action': 'get_live_categories', 'auth_token': authToken},
    );
    final dynamic data =
        resp.data is String ? jsonDecode(resp.data as String) : resp.data;

    if (data is List) {
      return data
          .map((e) => Category.fromJson(Map<String, dynamic>.from(e as Map)))
          .toList();
    }
    if (data is Map && data['data'] is List) {
      return (data['data'] as List)
          .map((e) => Category.fromJson(Map<String, dynamic>.from(e as Map)))
          .toList();
    }
    return [];
  }

  @override
  Future<List<IptvStream>> getLiveStreams(
    String baseUrl,
    String authToken, {
    String? categoryId,
  }) async {
    final form = {'action': 'get_live_streams', 'auth_token': authToken};
    if (categoryId != null) form['category_id'] = categoryId;
    final resp = await httpClient.postForm(baseUrl, form);
    final dynamic data =
        resp.data is String ? jsonDecode(resp.data as String) : resp.data;

    if (data is List) {
      return data
          .map((e) => IptvStream.fromJson(Map<String, dynamic>.from(e as Map)))
          .toList();
    }
    if (data is Map && data['data'] is List) {
      return (data['data'] as List)
          .map((e) => IptvStream.fromJson(Map<String, dynamic>.from(e as Map)))
          .toList();
    }
    return [];
  }

  @override
  Future<List<Category>> getVodCategories(
    String baseUrl,
    String authToken,
  ) async {
    final resp = await httpClient.postForm(
      baseUrl,
      {'action': 'get_vod_categories', 'auth_token': authToken},
    );
    final dynamic data =
        resp.data is String ? jsonDecode(resp.data as String) : resp.data;

    if (data is List) {
      return data
          .map((e) => Category.fromJson(Map<String, dynamic>.from(e as Map)))
          .toList();
    }
    if (data is Map && data['data'] is List) {
      return (data['data'] as List)
          .map((e) => Category.fromJson(Map<String, dynamic>.from(e as Map)))
          .toList();
    }
    return [];
  }

  @override
  Future<List<IptvStream>> getVodStreams(
    String baseUrl,
    String authToken, {
    String? categoryId,
  }) async {
    final form = {'action': 'get_vod_streams', 'auth_token': authToken};
    if (categoryId != null) form['category_id'] = categoryId;
    final resp = await httpClient.postForm(baseUrl, form);
    final dynamic data =
        resp.data is String ? jsonDecode(resp.data as String) : resp.data;

    if (data is List) {
      return data
          .map((e) => IptvStream.fromJson(Map<String, dynamic>.from(e as Map)))
          .toList();
    }
    if (data is Map && data['data'] is List) {
      return (data['data'] as List)
          .map((e) => IptvStream.fromJson(Map<String, dynamic>.from(e as Map)))
          .toList();
    }
    return [];
  }

  @override
  Future<List<Category>> getSeriesCategories(
    String baseUrl,
    String authToken,
  ) async {
    final resp = await httpClient.postForm(
      baseUrl,
      {'action': 'get_series_categories', 'auth_token': authToken},
    );
    final dynamic data =
        resp.data is String ? jsonDecode(resp.data as String) : resp.data;

    if (data is List) {
      return data
          .map((e) => Category.fromJson(Map<String, dynamic>.from(e as Map)))
          .toList();
    }
    if (data is Map && data['data'] is List) {
      return (data['data'] as List)
          .map((e) => Category.fromJson(Map<String, dynamic>.from(e as Map)))
          .toList();
    }
    return [];
  }

  @override
  Future<List<IptvStream>> getSeriesStreams(
    String baseUrl,
    String authToken, {
    String? categoryId,
  }) async {
    final form = {'action': 'get_series', 'auth_token': authToken};
    if (categoryId != null) form['category_id'] = categoryId;
    final resp = await httpClient.postForm(baseUrl, form);
    final dynamic data =
        resp.data is String ? jsonDecode(resp.data as String) : resp.data;

    if (data is List) {
      return data
          .map((e) => IptvStream.fromJson(Map<String, dynamic>.from(e as Map)))
          .toList();
    }
    if (data is Map && data['data'] is List) {
      return (data['data'] as List)
          .map((e) => IptvStream.fromJson(Map<String, dynamic>.from(e as Map)))
          .toList();
    }
    return [];
  }

  @override
  Future<List<EpgEntry>> getShortEpg(
    String baseUrl,
    String authToken,
  ) async {
    final resp = await httpClient.postForm(
      baseUrl,
      {'action': 'get_short_epg', 'auth_token': authToken},
    );
    final dynamic data =
        resp.data is String ? jsonDecode(resp.data as String) : resp.data;

    if (data is List) {
      return data
          .map((e) => EpgEntry.fromJson(Map<String, dynamic>.from(e as Map)))
          .toList();
    }
    if (data is Map && data['data'] is List) {
      return (data['data'] as List)
          .map((e) => EpgEntry.fromJson(Map<String, dynamic>.from(e as Map)))
          .toList();
    }
    return [];
  }

  @override
  Future<Map<String, dynamic>?> getAccountInfo(
    String baseUrl,
    String authToken,
  ) async {
    try {
      final resp = await httpClient.postForm(
        baseUrl,
        {'action': 'get_account_info', 'auth_token': authToken},
      );
      final dynamic data =
          resp.data is String ? jsonDecode(resp.data as String) : resp.data;
      return data is Map ? Map<String, dynamic>.from(data) : null;
    } catch (e) {
      return null;
    }
  }
}
