import 'dart:ui' show FramePhase;

import 'package:flutter/material.dart';
import 'package:flutter/scheduler.dart';

import '../config/device_mode.dart';
import '../config/device_resource_budget.dart';
import '../config/tv_motion_frame_budget.dart';
import '../utils/logger.dart';

const _tvMotionDiagnostics =
    bool.fromEnvironment('NEXO_TV_MOTION_DIAGNOSTICS');

/// Short, finite TV transitions. This never changes player/decoder settings.
class TvMotionSpec {
  final DeviceMotionTier tier;
  final bool animate;
  final Duration duration;
  final Duration entranceDuration;
  final double focusScale;
  final double entranceOffset;

  const TvMotionSpec._({
    required this.tier,
    required this.animate,
    required this.duration,
    required this.entranceDuration,
    required this.focusScale,
    required this.entranceOffset,
  });

  static TvMotionSpec of(
    BuildContext context, {
    DeviceResourceBudget? budget,
    bool active = true,
  }) {
    final environment =
        context.dependOnInheritedWidgetOfExactType<_TvMotionEnvironment>();
    final tier =
        (budget ?? environment?.budget ?? DeviceMode.resourceBudget).motionTier;
    final media = MediaQuery.maybeOf(context);
    final systemFeatures =
        WidgetsBinding.instance.platformDispatcher.accessibilityFeatures;
    final lifecycle = WidgetsBinding.instance.lifecycleState;
    final animate = active &&
        !DeviceMode.isDesktopPlatform &&
        tier != DeviceMotionTier.minimal &&
        environment?.performanceDisabled != true &&
        media?.disableAnimations != true &&
        media?.accessibleNavigation != true &&
        !(environment?.disableAnimations ?? systemFeatures.disableAnimations) &&
        !(environment?.accessibleNavigation ??
            systemFeatures.accessibleNavigation) &&
        TickerMode.valuesOf(context).enabled &&
        (ModalRoute.isCurrentOf(context) ?? true) &&
        (lifecycle == null || lifecycle == AppLifecycleState.resumed);
    if (!animate) {
      return TvMotionSpec._(
        tier: tier,
        animate: false,
        duration: Duration.zero,
        entranceDuration: Duration.zero,
        focusScale: 1,
        entranceOffset: 0,
      );
    }
    final enhanced = tier == DeviceMotionTier.enhanced;
    return TvMotionSpec._(
      tier: tier,
      animate: true,
      duration: Duration(milliseconds: enhanced ? 160 : 120),
      entranceDuration: Duration(milliseconds: enhanced ? 180 : 150),
      focusScale: enhanced ? 1.025 : 1.015,
      entranceOffset: enhanced ? 8 : 6,
    );
  }
}

/// Disable retained Home/tab tickers with [active] when it is offscreen.
/// Covered routes (including the player), background lifecycle and an ancestor
/// TickerMode also disable this subtree. There are no timers or repeating FX.
class TvMotionScope extends StatefulWidget {
  final bool active;
  final Widget child;
  final DeviceResourceBudget? budget;

  const TvMotionScope({
    super.key,
    this.active = true,
    required this.child,
    this.budget,
  });

  @override
  State<TvMotionScope> createState() => _TvMotionScopeState();
}

class _TvMotionScopeState extends State<TvMotionScope>
    with WidgetsBindingObserver {
  bool _resumed = true;
  bool _motionDisabled = false;
  bool _timingsRegistered = false;
  bool _visible = false;
  TvMotionFrameBudget? _frameBudget;
  ModalRoute<dynamic>? _route;
  int? _lastDiagnosticUs;
  int _diagnosticWindow = 0;
  DeviceMotionTier _motionTier = DeviceMotionTier.minimal;
  late final TimingsCallback _timingsCallback = _onFrameTimings;

  @override
  void initState() {
    super.initState();
    final lifecycle = WidgetsBinding.instance.lifecycleState;
    _resumed = lifecycle == null || lifecycle == AppLifecycleState.resumed;
    WidgetsBinding.instance.addObserver(this);
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    final resumed = state == AppLifecycleState.resumed;
    if (!resumed) _stopTimings();
    if (resumed != _resumed && mounted) setState(() => _resumed = resumed);
  }

  @override
  void didChangeAccessibilityFeatures() {
    final features =
        WidgetsBinding.instance.platformDispatcher.accessibilityFeatures;
    if (features.disableAnimations || features.accessibleNavigation) {
      _stopTimings();
    }
    if (mounted) setState(() {});
  }

  @override
  void didChangeMetrics() {
    _stopTimings();
    if (mounted) setState(() {});
  }

  @override
  void didUpdateWidget(covariant TvMotionScope oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!widget.active) _stopTimings();
  }

  void _stopTimings() {
    if (_timingsRegistered) {
      SchedulerBinding.instance.removeTimingsCallback(_timingsCallback);
      _timingsRegistered = false;
    }
    _frameBudget = null;
  }

  void _syncTimings(bool enabled, double refreshRate) {
    if (!enabled) {
      _stopTimings();
      return;
    }
    final hz = TvMotionFrameBudget.resolveRefreshRate(refreshRate);
    if (_timingsRegistered && _frameBudget?.refreshRate == hz) return;
    _stopTimings();
    _frameBudget = TvMotionFrameBudget(
      refreshRate: hz,
      activatedAtUs:
          SchedulerBinding.instance.currentSystemFrameTimeStamp.inMicroseconds,
    );
    SchedulerBinding.instance.addTimingsCallback(_timingsCallback);
    _timingsRegistered = true;
  }

  void _onFrameTimings(List<FrameTiming> timings) {
    final budget = _frameBudget;
    if (!_timingsRegistered ||
        budget == null ||
        !mounted ||
        !widget.active ||
        !_visible ||
        !_resumed ||
        _route?.isCurrent == false ||
        _motionDisabled) {
      return;
    }
    for (final frame in timings) {
      final window = budget.addFrame(
        timestampUs: frame.timestampInMicroseconds(FramePhase.vsyncStart),
        buildUs: frame.buildDuration.inMicroseconds,
        rasterUs: frame.rasterDuration.inMicroseconds,
      );
      if (window == null) continue;
      _diagnosticWindow++;
      if (_tvMotionDiagnostics &&
          (window.disableMotion ||
              _lastDiagnosticUs == null ||
              window.endUs - _lastDiagnosticUs! >= 5000000)) {
        _lastDiagnosticUs = window.endUs;
        Logger.warn(
          'NEXO_QA phase=tv_motion scope=${identityHashCode(this)} '
          'tier=${_motionTier.name} '
          'window=$_diagnosticWindow samples=${window.sampleCount} '
          'hz=${window.refreshRate.toStringAsFixed(2)} '
          'budgetUs=${window.frameBudgetUs.round()} '
          'buildP95Us=${window.buildP95Us} rasterP95Us=${window.rasterP95Us} '
          'slowBuild=${window.slowBuildFrames} '
          'slowRaster=${window.slowRasterFrames} slow=${window.slowFrames} '
          'quarters=${window.slowQuarters} '
          'spanUs=${window.endUs - window.startUs} '
          'disabled=${window.disableMotion}',
        );
      }
      if (window.disableMotion) {
        _stopTimings();
        setState(() => _motionDisabled = true);
        break;
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final inherited =
        context.dependOnInheritedWidgetOfExactType<_TvMotionEnvironment>();
    final features =
        WidgetsBinding.instance.platformDispatcher.accessibilityFeatures;
    final budget =
        widget.budget ?? inherited?.budget ?? DeviceMode.resourceBudget;
    _motionTier = budget.motionTier;
    final media = MediaQuery.maybeOf(context);
    _route = ModalRoute.of(context);
    _visible = widget.active &&
        _resumed &&
        TickerMode.valuesOf(context).enabled &&
        (_route?.isCurrent ?? true);
    final ownsMonitor = _visible &&
        !DeviceMode.isDesktopPlatform &&
        (budget.television || DeviceMode.isTv(context)) &&
        budget.motionTier != DeviceMotionTier.minimal &&
        !features.disableAnimations &&
        !features.accessibleNavigation &&
        media?.disableAnimations != true &&
        media?.accessibleNavigation != true &&
        inherited?.hasPerformanceMonitor != true;
    _syncTimings(
      ownsMonitor && !_motionDisabled && inherited?.performanceDisabled != true,
      View.maybeOf(context)?.display.refreshRate ?? 60,
    );
    return TickerMode(
      enabled: _visible,
      child: _TvMotionEnvironment(
        budget: widget.budget ?? inherited?.budget,
        disableAnimations: features.disableAnimations,
        accessibleNavigation: features.accessibleNavigation,
        hasPerformanceMonitor:
            inherited?.hasPerformanceMonitor == true || ownsMonitor,
        performanceDisabled:
            inherited?.performanceDisabled == true || _motionDisabled,
        child: widget.child,
      ),
    );
  }

  @override
  void dispose() {
    _stopTimings();
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }
}

class _TvMotionEnvironment extends InheritedWidget {
  final DeviceResourceBudget? budget;
  final bool disableAnimations;
  final bool accessibleNavigation;
  final bool hasPerformanceMonitor;
  final bool performanceDisabled;

  const _TvMotionEnvironment({
    required this.budget,
    required this.disableAnimations,
    required this.accessibleNavigation,
    required this.hasPerformanceMonitor,
    required this.performanceDisabled,
    required super.child,
  });

  @override
  bool updateShouldNotify(_TvMotionEnvironment oldWidget) =>
      !identical(budget, oldWidget.budget) ||
      disableAnimations != oldWidget.disableAnimations ||
      accessibleNavigation != oldWidget.accessibleNavigation ||
      hasPerformanceMonitor != oldWidget.hasPerformanceMonitor ||
      performanceDisabled != oldWidget.performanceDisabled;
}

/// One transform-only entrance per mounted instance; the child is cached.
/// Hiding/reducing motion settles immediately and does not replay on return.
class TvEnter extends StatefulWidget {
  final Widget child;
  final bool active;
  final DeviceResourceBudget? budget;

  const TvEnter({
    super.key,
    required this.child,
    this.active = true,
    this.budget,
  });

  @override
  State<TvEnter> createState() => _TvEnterState();
}

class _TvEnterState extends State<TvEnter> with SingleTickerProviderStateMixin {
  late final AnimationController _controller = AnimationController(vsync: this);
  late TvMotionSpec _spec;
  bool _started = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _syncMotion();
  }

  @override
  void didUpdateWidget(covariant TvEnter oldWidget) {
    super.didUpdateWidget(oldWidget);
    _syncMotion();
  }

  void _syncMotion() {
    _spec =
        TvMotionSpec.of(context, budget: widget.budget, active: widget.active);
    _controller.duration = _spec.entranceDuration;
    if (!_spec.animate) {
      _controller.stop();
      _controller.value = 1;
    } else if (!_started) {
      _controller.forward(from: 0);
    }
    _started = true;
  }

  @override
  Widget build(BuildContext context) => AnimatedBuilder(
        animation: _controller,
        child: widget.child,
        builder: (_, child) {
          final value = Curves.easeOutCubic.transform(_controller.value);
          return Transform.translate(
            offset: _spec.animate
                ? Offset(0, _spec.entranceOffset * (1 - value))
                : Offset.zero,
            child: child,
          );
        },
      );

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }
}
