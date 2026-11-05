import 'package:nexo_player/config/tv_motion_frame_budget.dart';
import 'package:flutter_test/flutter_test.dart';

TvMotionFrameWindow _window(
  TvMotionFrameBudget budget, {
  Set<int> slowBuild = const {},
  Set<int> slowRaster = const {},
  int startUs = 2000000,
  int goodUs = 4000,
}) {
  TvMotionFrameWindow? result;
  for (var i = 0; i < 24; i++) {
    result = budget.addFrame(
      timestampUs: startUs + i * 16667,
      buildUs: slowBuild.contains(i) ? 30000 : goodUs,
      rasterUs: slowRaster.contains(i) ? 30000 : goodUs,
    );
  }
  return result!;
}

void main() {
  TvMotionFrameBudget fresh({double hz = 60}) =>
      TvMotionFrameBudget(refreshRate: hz, activatedAtUs: 100000);

  test('one slow outlier cannot latch or inflate nearest-rank p95', () {
    final budget = fresh();
    final result = _window(budget, slowRaster: {12});
    expect(result.sampleCount, 24);
    expect(result.slowFrames, 1);
    expect(result.rasterP95Us, 4000);
    expect(result.disableMotion, isFalse);
    expect(budget.motionDisabled, isFalse);
  });

  test('six bad frames across three quarters latch for this monitor session',
      () {
    final budget = fresh();
    final result = _window(budget, slowRaster: {0, 1, 6, 7, 12, 13});
    expect(result.slowFrames, 6);
    expect(result.slowQuarters, 3);
    expect(result.rasterP95Us, 30000);
    expect(result.disableMotion, isTrue);
    expect(budget.motionDisabled, isTrue);
    for (var i = 0; i < 100; i++) {
      expect(
          budget.addFrame(
              timestampUs: 4000000 + i * 16667, buildUs: 1000, rasterUs: 1000),
          isNull);
    }
    expect(budget.pendingSampleCount, 0);
    expect(budget.motionDisabled, isTrue);
  });

  test('one short burst in two quarters is not sustained overload', () {
    final result = _window(fresh(), slowBuild: {0, 1, 2, 3, 4, 5, 6, 7});
    expect(result.slowFrames, 8);
    expect(result.slowQuarters, 2);
    expect(result.disableMotion, isFalse);
  });

  test('build or raster pressure counts, but a doubly slow frame counts once',
      () {
    final result =
        _window(fresh(), slowBuild: {0, 6, 12}, slowRaster: {0, 6, 12});
    expect(result.slowBuildFrames, 3);
    expect(result.slowRasterFrames, 3);
    expect(result.slowFrames, 3);
    expect(result.disableMotion, isFalse);
    final mixed =
        _window(fresh(), slowBuild: {0, 6, 12}, slowRaster: {1, 7, 13});
    expect(mixed.disableMotion, isTrue);
  });

  test('display Hz determines budget rather than a fixed 16-ms threshold', () {
    final at60 = _window(fresh(), goodUs: 10000);
    final at120 = _window(fresh(hz: 120), goodUs: 10000);
    final at30 = _window(fresh(hz: 30), goodUs: 30000);
    expect(at60.disableMotion, isFalse);
    expect(at120.disableMotion, isTrue);
    expect(at30.disableMotion, isFalse);
    expect(at120.frameBudgetUs, closeTo(8333.333, .001));
    for (final hz in [0.0, -1.0, double.nan, double.infinity, 1000.0]) {
      expect(fresh(hz: hz).refreshRate, 60);
    }
  });

  test('native timestamps exclude stale callbacks and 1.8-s startup work', () {
    final budget = fresh();
    for (final timestamp in [50000, 100000, 1500000, 1899999]) {
      expect(
          budget.addFrame(
              timestampUs: timestamp, buildUs: 200000, rasterUs: 200000),
          isNull);
      expect(budget.pendingSampleCount, 0);
    }
    budget.addFrame(timestampUs: 1900000, buildUs: 1000, rasterUs: 1000);
    expect(budget.pendingSampleCount, 1);
    budget.addFrame(timestampUs: 1900000, buildUs: 200000, rasterUs: 200000);
    budget.addFrame(timestampUs: 1800000, buildUs: 200000, rasterUs: 200000);
    budget.addFrame(timestampUs: 1910000, buildUs: -1, rasterUs: 200000);
    expect(budget.pendingSampleCount, 1);
  });

  test('idle gaps discard a partial window instead of accumulating rare jank',
      () {
    final budget = fresh();
    for (var i = 0; i < 12; i++) {
      budget.addFrame(
          timestampUs: 2000000 + i * 16667, buildUs: 30000, rasterUs: 30000);
    }
    expect(budget.pendingSampleCount, 12);
    final afterIdle = _window(budget, startUs: 6000000);
    expect(afterIdle.slowFrames, 0);
    expect(afterIdle.disableMotion, isFalse);
  });

  test('sampling stays bounded across many healthy windows', () {
    final budget = fresh();
    for (var window = 0; window < 100; window++) {
      final result = _window(budget, startUs: 2000000 + window * 500000);
      expect(result.index, window + 1);
      expect(budget.pendingSampleCount, 0);
    }
    expect(budget.motionDisabled, isFalse);
  });

  test('raw p95 uses separate build/raster samples, not summed frame costs',
      () {
    final budget = fresh(hz: 30);
    TvMotionFrameWindow? result;
    for (var i = 0; i < 24; i++) {
      result = budget.addFrame(
          timestampUs: 2000000 + i * 33334,
          buildUs: (i + 1) * 1000,
          rasterUs: (24 - i) * 1000);
    }
    expect(result!.buildP95Us, 23000);
    expect(result.rasterP95Us, 23000);
    expect(result.slowFrames, 0);
  });
}
