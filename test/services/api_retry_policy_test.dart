import 'package:nexo_player/services/api_retry_policy.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('respects a server delay longer than the local default', () {
    expect(apiRetryDelay('7200'), const Duration(hours: 2));
    expect(apiRetryDelay('0'), Duration.zero);
  });

  test('understands HTTP-date deadlines and already expired deadlines', () {
    final now = DateTime.utc(2026, 10, 28, 8);
    expect(apiRetryDelay('Wed, 28 Oct 2026 09:00:00 GMT', now: now),
        const Duration(hours: 1));
    expect(apiRetryDelay('Wed, 28 Oct 2026 07:00:00 GMT', now: now),
        Duration.zero);
  });

  test('missing or invalid Retry-After uses a brief recovery backoff', () {
    for (final value in [
      null,
      '',
      '-1',
      'not a date',
      '999999999999999999999'
    ]) {
      expect(apiRetryDelay(value), const Duration(seconds: 60));
    }
  });
}
