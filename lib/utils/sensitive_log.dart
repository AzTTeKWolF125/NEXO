/// Logs are exported for field diagnostics. Stream paths, URL userinfo and
/// queries can contain account passwords; keep only the endpoint for context.
String redactLogText(String value) {
  return value.replaceAllMapped(
    RegExp(r'''https?://[^\s<>"']+''', caseSensitive: false),
    (match) {
      final uri = Uri.tryParse(match[0]!);
      if (uri == null || uri.host.isEmpty) return '[URL omitida]';
      return Uri(
        scheme: uri.scheme,
        host: uri.host,
        port: uri.hasPort ? uri.port : null,
        path: uri.path.isEmpty || uri.path == '/' ? '/' : '/…',
      ).toString();
    },
  );
}
