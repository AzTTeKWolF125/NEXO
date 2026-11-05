/// libmpv exposes HTTP status as text, not structured request metadata.
/// Only explicit HTTP status syntax qualifies; IDs/URLs containing 401 do not.
class MediaKitHttpFailure {
  static final _url = RegExp(r'''https?://[^\s<>"']+''', caseSensitive: false);
  static final _status = RegExp(
    r'\bHTTP(?:/\d+(?:\.\d+)?\s+|[ _-]+(?:error|status(?:[ _-]+code)?|response(?:[ _-]+code)?)[\s:=_-]+)(401|403|410)(?!\d)',
    caseSensitive: false,
  );

  static String? terminalCode(String text) {
    // A title, URL path or query is transport data, never a status response.
    final match = _status.firstMatch(text.replaceAll(_url, '[source]'));
    return match == null ? null : 'http_${match.group(1)}';
  }
}

/// One opening attempt owns its pending status; the manager invalidates this
/// object before stop, a new request, or another candidate/decoder attempt.
class MediaKitHttpAttempt {
  MediaKitHttpAttempt({required this.requestId, required this.url});
  final int requestId;
  final String url;
  final Stopwatch _clock = Stopwatch()..start();
  String? _pendingStatus;
  int? _pendingAtMs;

  void noteWarning(String message) {
    final status = MediaKitHttpFailure.terminalCode(message);
    if (status == null) return;
    _pendingStatus = status;
    _pendingAtMs = _clock.elapsedMilliseconds;
  }

  String? classifyError(String message) {
    final explicit = MediaKitHttpFailure.terminalCode(message);
    if (explicit != null) return explicit;
    final since = _pendingAtMs;
    if (since == null || _clock.elapsedMilliseconds - since > 5000) return null;
    // mpv's ffmpeg warning omits the URL. Correlate it only with a failing
    // source that names this exact URL; a warning alone cannot stop playback.
    final hasExactSource =
        MediaKitHttpFailure._url.allMatches(message).any((match) {
      final source = match.group(0);
      // The SDK appends one sentence period after the complete source URL.
      return source == url || source == '$url.';
    });
    if (!hasExactSource) {
      return null;
    }
    return _pendingStatus;
  }
}
