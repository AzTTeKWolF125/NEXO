import 'package:intl/intl.dart';

/// Retry-After allows either delay-seconds or an HTTP date. A valid server
/// deadline must never be shortened to a local default cooldown.
Duration apiRetryDelay(
  String? header, {
  DateTime? now,
  Duration fallback = const Duration(seconds: 60),
}) {
  final value = header?.trim();
  if (value == null || value.isEmpty) return fallback;
  final seconds = int.tryParse(value);
  if (seconds != null && seconds >= 0) {
    // Reject unrepresentable/malformed deadlines instead of overflowing DateTime.
    if (seconds > 315360000) return fallback;
    return Duration(seconds: seconds);
  }
  for (final pattern in const [
    "EEE, dd MMM yyyy HH:mm:ss 'GMT'",
    "EEEE, dd-MMM-yy HH:mm:ss 'GMT'",
    'EEE MMM d HH:mm:ss yyyy',
  ]) {
    try {
      final deadline = DateFormat(pattern, 'en_US').parseStrict(value, true);
      final delay = deadline.difference((now ?? DateTime.now()).toUtc());
      return delay.isNegative ? Duration.zero : delay;
    } on FormatException {
      // Try the other HTTP-date spellings, then use the conservative default.
    }
  }
  return fallback;
}
