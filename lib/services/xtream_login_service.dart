class XtreamLoginService {
  XtreamLoginService._();

  static bool isAuthorized(Map<String, dynamic>? response) {
    final info = response?['user_info'];
    if (info is! Map) return false;
    final auth = '${info['auth'] ?? ''}'.trim().toLowerCase();
    if (auth != '1' && auth != 'true') return false;
    final status = '${info['status'] ?? ''}'.trim().toLowerCase();
    return !const {'disabled', 'banned', 'expired', 'inactive'}.contains(status);
  }

  static String normalizeBaseUrl(String raw) {
    final trimmed = raw
        .trim()
        .replaceFirst(
            RegExp(r'(&#x20;|&#32;|&nbsp;)+$', caseSensitive: false), '')
        .trim();
    if (trimmed.isEmpty) return '';
    final explicitScheme = RegExp(
      r'^([a-z][a-z0-9+.-]*):\/\/',
      caseSensitive: false,
    ).firstMatch(trimmed);
    if (explicitScheme != null) {
      final scheme = explicitScheme.group(1)!.toLowerCase();
      if (scheme != 'http' && scheme != 'https') return '';
    }
    final lower = trimmed.toLowerCase();
    final withScheme =
        lower.startsWith('http://') || lower.startsWith('https://')
            ? trimmed
            : 'http://$trimmed';
    final uri = Uri.tryParse(withScheme);
    if (uri == null ||
        uri.host.isEmpty ||
        uri.userInfo.isNotEmpty ||
        RegExp(r'\s|%20', caseSensitive: false).hasMatch(uri.host) ||
        (uri.scheme.toLowerCase() != 'http' &&
            uri.scheme.toLowerCase() != 'https')) {
      return '';
    }
    final segments = uri.pathSegments
        .where((segment) => segment.trim().isNotEmpty)
        .toList(growable: true);
    const knownApiFiles = {
      'player_api.php',
      'panel_api.php',
      'get.php',
      'xmltv.php',
      'enigma2.php',
    };
    if (segments.isNotEmpty &&
        knownApiFiles.contains(segments.last.toLowerCase())) {
      segments.removeLast();
    }
    final cleanPath = segments.isEmpty ? '' : '/${segments.join('/')}';
    try {
      if (uri.port < 1 || uri.port > 65535) return '';
      return '${uri.origin}$cleanPath'.replaceFirst(RegExp(r'/+$'), '');
    } on FormatException {
      return '';
    }
  }
}
