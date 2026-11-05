import 'dart:async';
import 'dart:convert';

import 'package:http/http.dart' as http;

import 'xtream_login_service.dart';

/// Resolves private Xtream endpoints only from the build or explicit user input.
///
/// Store builds should use NEXO_PROVIDER_CONFIG_URL, pointing to an HTTPS
/// endpoint owned by the provider. A private/sideload build may alternatively
/// use NEXO_XTREAM_LOCAL_URL.
class ProviderEndpointService {
  ProviderEndpointService._();

  static const String directUrl = String.fromEnvironment(
    'NEXO_XTREAM_LOCAL_URL',
  );
  static const String configUrl = String.fromEnvironment(
    'NEXO_PROVIDER_CONFIG_URL',
  );

  static bool get isConfigured =>
      directUrl.trim().isNotEmpty || configUrl.trim().isNotEmpty;

  static Future<List<String>> resolve({String enteredUrl = ''}) async {
    final resolved = <String>{};

    void add(dynamic value) {
      if (value is! String) return;
      final normalized = XtreamLoginService.normalizeBaseUrl(value);
      if (normalized.isNotEmpty) resolved.add(normalized);
    }

    if (!isConfigured) {
      add(enteredUrl);
      return resolved.toList(growable: false);
    }
    add(directUrl);

    final remote = configUrl.trim();
    if (remote.isNotEmpty) {
      final uri = Uri.tryParse(remote);
      if (uri == null ||
          uri.scheme.toLowerCase() != 'https' ||
          uri.host.isEmpty) {
        throw const FormatException(
          'La configuracion del proveedor debe usar HTTPS',
        );
      }
      try {
        final response = await http.get(
          uri,
          headers: const {
            'Accept': 'application/json',
            'User-Agent': 'NEXO',
          },
        ).timeout(const Duration(seconds: 8));
        if (response.statusCode != 200) {
          throw StateError(
            'Configuracion del proveedor no disponible (${response.statusCode})',
          );
        }
        if (response.bodyBytes.length > 64 * 1024) {
          throw const FormatException(
            'La configuracion del proveedor es demasiado grande',
          );
        }

        final decoded = jsonDecode(response.body);
        if (decoded is String) {
          add(decoded);
        } else if (decoded is Map) {
          add(decoded['base_url']);
          add(decoded['baseUrl']);
          add(decoded['player_api_url']);
          add(decoded['playerApiUrl']);
          add(decoded['url']);
          final servers = decoded['servers'] ?? decoded['endpoints'];
          if (servers is List) {
            for (final server in servers) {
              if (server is String) {
                add(server);
              } else if (server is Map) {
                add(server['base_url']);
                add(server['baseUrl']);
                add(server['player_api_url']);
                add(server['playerApiUrl']);
                add(server['url']);
              }
            }
          }
        } else if (decoded is List) {
          for (final item in decoded) {
            if (item is String) {
              add(item);
            } else if (item is Map) {
              add(item['base_url']);
              add(item['baseUrl']);
              add(item['player_api_url']);
              add(item['playerApiUrl']);
              add(item['url']);
            }
          }
        }
      } catch (_) {
        if (resolved.isEmpty) rethrow;
      }
    }

    return resolved.toList(growable: false);
  }
}
