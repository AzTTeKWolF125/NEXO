/// Recommendations are an offer, not evidence that playback has ended.
/// Only the decoder's completed event may start automatic next playback.
class VodEndPolicy {
  static bool shouldOfferRecommendations({
    required Duration position,
    required Duration duration,
    required bool timelineReady,
  }) {
    if (!timelineReady ||
        duration <= const Duration(minutes: 10) ||
        position <= Duration.zero ||
        position >= duration) {
      return false;
    }
    return duration - position <= const Duration(minutes: 10);
  }
}
