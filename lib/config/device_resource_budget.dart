/// Motion is a separate budget: a 2-GiB artwork cap does not imply zero motion.
enum DeviceMotionTier { minimal, balanced, enhanced }

/// UI/artwork budgets only. Never changes video resolution or the decoder.
class DeviceResourceBudget {
  static const int minimalMotionMemoryBytes = 1288490188; // floor(1.2 GiB)
  final bool lowResource;
  final bool television;
  final int? totalMemoryBytes;
  final int? processors;
  final bool androidLowRam;
  final bool legacyLowEnd;

  const DeviceResourceBudget({
    required this.lowResource,
    required this.television,
    this.totalMemoryBytes,
    this.processors,
    this.androidLowRam = false,
    this.legacyLowEnd = false,
  });

  /// Conservative UI policy, not a measured FPS or a playback capability claim.
  /// Physical RAM <=1.2 GiB or <=2 CPUs keeps focus feedback static. Unknown
  /// facts never authorize the enhanced tier; known 1.8-GiB/4-core TVs can use
  /// brief transitions while retaining their existing low artwork budget.
  DeviceMotionTier get motionTier {
    final memory = totalMemoryBytes;
    final cores = processors;
    final knownMemory = memory != null && memory > 0;
    final knownCores = cores != null && cores > 0;
    if (androidLowRam ||
        (knownMemory && memory <= minimalMotionMemoryBytes) ||
        (knownCores && cores <= 2)) {
      return DeviceMotionTier.minimal;
    }
    if ((lowResource || legacyLowEnd) && (!knownMemory || !knownCores)) {
      return DeviceMotionTier.minimal;
    }
    if (!lowResource &&
        !legacyLowEnd &&
        knownMemory &&
        memory > 2 * 1024 * 1024 * 1024 &&
        knownCores &&
        cores >= 4) {
      return DeviceMotionTier.enhanced;
    }
    return DeviceMotionTier.balanced;
  }

  static bool needsLowResourceMode({
    int? totalMemoryBytes,
    int? processors,
    bool androidLowRam = false,
    bool legacyLowEnd = false,
  }) =>
      androidLowRam ||
      legacyLowEnd ||
      (totalMemoryBytes != null &&
          totalMemoryBytes > 0 &&
          totalMemoryBytes <= 2 * 1024 * 1024 * 1024) ||
      (processors != null && processors > 0 && processors <= 2);

  int get imageMemoryBytes =>
      (lowResource ? 12 : (television ? 22 : 32)) * 1024 * 1024;
  int get imageMemoryEntries => lowResource ? 48 : (television ? 84 : 120);
  int get imageDiskEntries => lowResource ? 320 : (television ? 480 : 650);
  int get imageDiskBytes =>
      (lowResource ? 64 : (television ? 96 : 128)) * 1024 * 1024;
  int get concurrentImageRequests => lowResource ? 4 : (television ? 8 : 10);
}
