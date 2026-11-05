String joinBase(String baseUrl, String path) {
  if (baseUrl.endsWith('/')) baseUrl = baseUrl.substring(0, baseUrl.length - 1);
  if (path.startsWith('/')) path = path.substring(1);
  return '$baseUrl/$path'.replaceFirst('\u007f', '');
}
