/// One bounded window of Flutter UI/raster-thread timings, not a GPU counter.
class TvMotionFrameWindow {
  final int index;
  final int sampleCount;
  final double refreshRate;
  final double frameBudgetUs;
  final int buildP95Us;
  final int rasterP95Us;
  final int slowBuildFrames;
  final int slowRasterFrames;
  final int slowFrames;
  final int slowQuarters;
  final int startUs;
  final int endUs;
  final bool disableMotion;

  const TvMotionFrameWindow({
    required this.index,
    required this.sampleCount,
    required this.refreshRate,
    required this.frameBudgetUs,
    required this.buildP95Us,
    required this.rasterP95Us,
    required this.slowBuildFrames,
    required this.slowRasterFrames,
    required this.slowFrames,
    required this.slowQuarters,
    required this.startUs,
    required this.endUs,
    required this.disableMotion,
  });
}

/// Conservative visual-effects fallback. Samples use the engine's monotonic
/// frame timestamps, never callback arrival time (release reports are batched).
/// No timer, scheduler, disk I/O, synthetic frames or unbounded sample history.
class TvMotionFrameBudget {
  static const warmupUs = 1800000;
  static const windowFrames = 24;
  static const slowFrameThreshold = 6;
  static const slowQuarterThreshold = 3;
  static const maxInterFrameGapUs = 2000000;
  static const maxWindowSpanUs = 5000000;

  final double refreshRate;
  final double frameBudgetUs;
  final int activatedAtUs;
  final List<int> _build = [];
  final List<int> _raster = [];
  int? _firstObservedUs;
  int? _lastFrameUs;
  int? _windowStartUs;
  int _slowBuild = 0;
  int _slowRaster = 0;
  int _slow = 0;
  int _slowQuarterMask = 0;
  int _windowIndex = 0;
  bool _disabled = false;

  TvMotionFrameBudget(
      {required double refreshRate, required this.activatedAtUs})
      : refreshRate = resolveRefreshRate(refreshRate),
        frameBudgetUs = 1000000 / resolveRefreshRate(refreshRate);

  static double resolveRefreshRate(double value) =>
      value.isFinite && value >= 20 && value <= 240 ? value : 60;

  bool get motionDisabled => _disabled;
  int get pendingSampleCount => _build.length;

  TvMotionFrameWindow? addFrame({
    required int timestampUs,
    required int buildUs,
    required int rasterUs,
  }) {
    if (_disabled ||
        timestampUs < activatedAtUs ||
        buildUs < 0 ||
        rasterUs < 0) {
      return null;
    }
    final previous = _lastFrameUs;
    if (previous != null && timestampUs <= previous) return null;
    if (previous != null && timestampUs - previous > maxInterFrameGapUs) {
      _clearWindow();
    }
    _lastFrameUs = timestampUs;
    _firstObservedUs ??= timestampUs;
    final start = activatedAtUs > 0 ? activatedAtUs : _firstObservedUs!;
    if (timestampUs - start < warmupUs) return null;
    if (_windowStartUs != null &&
        timestampUs - _windowStartUs! > maxWindowSpanUs) {
      _clearWindow();
    }
    _windowStartUs ??= timestampUs;

    final slowBuild = buildUs > frameBudgetUs;
    final slowRaster = rasterUs > frameBudgetUs;
    if (slowBuild) _slowBuild++;
    if (slowRaster) _slowRaster++;
    if (slowBuild || slowRaster) {
      _slow++;
      _slowQuarterMask |= 1 << (_build.length ~/ 6);
    }
    _build.add(buildUs);
    _raster.add(rasterUs);
    if (_build.length < windowFrames) return null;

    final quarters = _countBits(_slowQuarterMask);
    _disabled = _slow >= slowFrameThreshold && quarters >= slowQuarterThreshold;
    final result = TvMotionFrameWindow(
      index: ++_windowIndex,
      sampleCount: _build.length,
      refreshRate: refreshRate,
      frameBudgetUs: frameBudgetUs,
      buildP95Us: _p95(_build),
      rasterP95Us: _p95(_raster),
      slowBuildFrames: _slowBuild,
      slowRasterFrames: _slowRaster,
      slowFrames: _slow,
      slowQuarters: quarters,
      startUs: _windowStartUs!,
      endUs: timestampUs,
      disableMotion: _disabled,
    );
    _clearWindow();
    return result;
  }

  static int _p95(List<int> values) {
    final sorted = List<int>.of(values)..sort();
    return sorted[(sorted.length * .95).ceil() - 1];
  }

  static int _countBits(int value) {
    var count = 0;
    while (value != 0) {
      count += value & 1;
      value >>= 1;
    }
    return count;
  }

  void _clearWindow() {
    _build.clear();
    _raster.clear();
    _windowStartUs = null;
    _slowBuild = 0;
    _slowRaster = 0;
    _slow = 0;
    _slowQuarterMask = 0;
  }
}
