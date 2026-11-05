import 'package:nexo_player/shared/models/xtream_account_profile.dart';
import 'package:dio/dio.dart';

class XtreamApiClient {
  const XtreamApiClient(this._dio);

  final Dio _dio;

  Future<XtreamAccountProfile> validate({
    required String serverUrl,
    required String username,
    required String password,
  }) async {
    final normalizedBaseUrl = _normalizeBaseUrl(serverUrl);
    final uri = Uri.parse('$normalizedBaseUrl/player_api.php').replace(
      queryParameters: {
        'username': username.trim(),
        'password': password,
      },
    );

    final response = await _dio.getUri<Object?>(uri);
    if (response.statusCode != 200) {
      throw Exception('Server responded with ${response.statusCode}.');
    }

    final payload = _coerceMap(response.data);
    final userInfo = _coerceMap(payload['user_info']);
    final serverInfo = _coerceMap(payload['server_info']);

    if (userInfo.isEmpty) {
      throw Exception('The server did not return a valid Xtream profile.');
    }

    final allowedFormats =
        _coerceStringList(userInfo['allowed_output_formats']);
    final normalizedFormats =
        allowedFormats.isEmpty ? const ['m3u8', 'ts'] : allowedFormats;

    final status =
        '${userInfo['status'] ?? payload['status'] ?? 'Active'}'.trim();
    final displayName = '${userInfo['username'] ?? username.trim()}'.trim();

    return XtreamAccountProfile(
      normalizedBaseUrl: normalizedBaseUrl,
      username: username.trim(),
      displayName: displayName.isEmpty ? username.trim() : displayName,
      status: status.isEmpty ? 'Active' : status,
      expiresAt: _parseExpiry(userInfo['exp_date'] ?? payload['exp_date']),
      allowedOutputFormats: normalizedFormats,
      rawUserInfo: userInfo,
      rawServerInfo: serverInfo,
    );
  }

  String _normalizeBaseUrl(String rawUrl) {
    final trimmed = rawUrl.trim();
    if (trimmed.isEmpty) {
      throw Exception('Server URL is required.');
    }

    final withScheme =
        trimmed.startsWith('http://') || trimmed.startsWith('https://')
            ? trimmed
            : 'http://$trimmed';

    final uri = Uri.parse(withScheme);
    if (uri.host.isEmpty) {
      throw Exception('Server URL is invalid.');
    }
    final cleanedPath = uri.path.replaceFirst(RegExp(r'/+$'), '');
    final normalized = '${uri.origin}$cleanedPath';
    return normalized.replaceFirst(RegExp(r'/+$'), '');
  }

  Map<String, dynamic> _coerceMap(Object? value) {
    if (value is Map<String, dynamic>) {
      return value;
    }
    if (value is Map) {
      return value.map(
        (key, mapValue) => MapEntry('$key', mapValue),
      );
    }
    return const <String, dynamic>{};
  }

  List<String> _coerceStringList(Object? value) {
    if (value is! List) {
      return const <String>[];
    }

    return value
        .map((item) => '$item'.trim().toLowerCase())
        .where((item) => item.isNotEmpty)
        .toList(growable: false);
  }

  DateTime? _parseExpiry(Object? value) {
    if (value == null) {
      return null;
    }

    final asInt = switch (value) {
      int current => current,
      _ => int.tryParse('$value'),
    };

    if (asInt == null || asInt <= 0) {
      return null;
    }

    return DateTime.fromMillisecondsSinceEpoch(asInt * 1000, isUtc: true)
        .toLocal();
  }
}
