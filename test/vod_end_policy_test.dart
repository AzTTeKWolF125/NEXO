import 'package:nexo_player/services/vod_end_policy.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  bool offer(int position, int duration, {bool ready = true}) =>
      VodEndPolicy.shouldOfferRecommendations(
        position: Duration(seconds: position),
        duration: Duration(seconds: duration),
        timelineReady: ready,
      );

  test('two-hour movie does not offer next at 1:08 or minute 108', () {
    expect(offer(68 * 60, 120 * 60), isFalse);
    expect(offer(108 * 60, 120 * 60), isFalse);
    expect(offer(110 * 60 - 1, 120 * 60), isFalse);
    expect(offer(110 * 60, 120 * 60), isTrue);
  });

  test('Coyote catalog duration offers at 1:32:46, not halfway', () {
    expect(offer(68 * 60, 6166), isFalse);
    expect(offer(5565, 6166), isFalse);
    expect(offer(5566, 6166), isTrue);
  });

  test('opening, seeking and buffering cannot trigger an offer', () {
    expect(offer(7000, 7200, ready: false), isFalse);
  });

  test('unknown, short, stale and out-of-range timelines cannot offer', () {
    expect(offer(100, 0), isFalse);
    expect(offer(10, 60), isFalse);
    expect(offer(0, 7200), isFalse);
    expect(offer(7200, 7200), isFalse);
    expect(offer(8000, 7200), isFalse);
  });
}
