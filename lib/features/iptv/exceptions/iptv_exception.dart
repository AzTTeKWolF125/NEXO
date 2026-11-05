class IptvException implements Exception {
  final String message;
  IptvException(this.message);

  @override
  String toString() => 'IptvException: $message';
}
