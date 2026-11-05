import 'package:nexo_player/config/device_resource_budget.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('1-GiB/two-core devices keep focus and entrance motion static', () {
    for (final facts in [
      (1024 * 1024 * 1024, 2),
      (1024 * 1024 * 1024, 4),
      (6 * 1024 * 1024 * 1024, 2),
      (DeviceResourceBudget.minimalMotionMemoryBytes, 8),
    ]) {
      final budget = DeviceResourceBudget(
        lowResource: true,
        television: true,
        totalMemoryBytes: facts.$1,
        processors: facts.$2,
      );
      expect(budget.motionTier, DeviceMotionTier.minimal);
    }
    expect(
        const DeviceResourceBudget(
          lowResource: false,
          television: true,
          totalMemoryBytes: 4 * 1024 * 1024 * 1024,
          processors: 8,
          androidLowRam: true,
        ).motionTier,
        DeviceMotionTier.minimal);
  });

  test('known 1.8-GiB four-core TV can use finite motion with capped artwork',
      () {
    final budget = DeviceResourceBudget(
      lowResource: true,
      television: true,
      totalMemoryBytes: (1.8 * 1024 * 1024 * 1024).floor(),
      processors: 4,
      legacyLowEnd: true,
    );
    expect(budget.motionTier, DeviceMotionTier.balanced);
    expect(budget.imageMemoryBytes, 12 * 1024 * 1024);
    expect(budget.concurrentImageRequests, 4);
  });

  test('enhanced tier requires both positive resource facts and no low flags',
      () {
    const capable = DeviceResourceBudget(
      lowResource: false,
      television: true,
      totalMemoryBytes: 4 * 1024 * 1024 * 1024,
      processors: 4,
    );
    expect(capable.motionTier, DeviceMotionTier.enhanced);
    for (final facts in [
      (null, 4),
      (4 * 1024 * 1024 * 1024, null),
      (0, 0),
      (-1, -1),
      (4 * 1024 * 1024 * 1024, 3),
    ]) {
      expect(
          DeviceResourceBudget(
            lowResource: false,
            television: true,
            totalMemoryBytes: facts.$1,
            processors: facts.$2,
          ).motionTier,
          DeviceMotionTier.balanced);
    }
    expect(
        const DeviceResourceBudget(
          lowResource: true,
          television: true,
        ).motionTier,
        DeviceMotionTier.minimal);
    expect(
        const DeviceResourceBudget(
          lowResource: false,
          television: true,
          legacyLowEnd: true,
        ).motionTier,
        DeviceMotionTier.minimal);
  });

  test('uses low UI budget for 1/2 GiB, two cores, or Android low-RAM', () {
    for (final bytes in [1024, 2048]) {
      expect(
          DeviceResourceBudget.needsLowResourceMode(
            totalMemoryBytes: bytes * 1024 * 1024,
            processors: 4,
          ),
          isTrue);
    }
    expect(
        DeviceResourceBudget.needsLowResourceMode(
          totalMemoryBytes: 4 * 1024 * 1024 * 1024,
          processors: 2,
        ),
        isTrue);
    expect(
        DeviceResourceBudget.needsLowResourceMode(androidLowRam: true), isTrue);
    expect(
        DeviceResourceBudget.needsLowResourceMode(legacyLowEnd: true), isTrue);
  });

  test('missing or invalid memory facts are not mistaken for zero RAM', () {
    expect(DeviceResourceBudget.needsLowResourceMode(), isFalse);
    expect(
        DeviceResourceBudget.needsLowResourceMode(
          totalMemoryBytes: 0,
          processors: 0,
        ),
        isFalse);
    expect(
        DeviceResourceBudget.needsLowResourceMode(
          totalMemoryBytes: 4 * 1024 * 1024 * 1024,
          processors: 4,
        ),
        isFalse);
  });

  test('low resource priority wins over television for image fetches', () {
    for (final tv in [true, false]) {
      final budget = DeviceResourceBudget(lowResource: true, television: tv);
      expect(budget.concurrentImageRequests, 4);
      expect(budget.imageMemoryEntries, 48);
      expect(budget.imageMemoryBytes, 12 * 1024 * 1024);
      expect(budget.imageDiskEntries, 320);
      expect(budget.imageDiskBytes, 64 * 1024 * 1024);
    }
  });

  test('ordinary TV/mobile retain their existing image budgets', () {
    const tv = DeviceResourceBudget(lowResource: false, television: true);
    const mobile = DeviceResourceBudget(lowResource: false, television: false);
    expect(tv.imageMemoryBytes, 22 * 1024 * 1024);
    expect(tv.concurrentImageRequests, 8);
    expect(mobile.imageMemoryBytes, 32 * 1024 * 1024);
    expect(mobile.concurrentImageRequests, 10);
  });
}
