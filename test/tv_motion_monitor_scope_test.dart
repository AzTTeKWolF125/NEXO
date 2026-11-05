import 'dart:async';

import 'package:nexo_player/config/device_resource_budget.dart';
import 'package:nexo_player/widgets/tv_motion.dart';
import 'package:flutter/material.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter_test/flutter_test.dart';

const _balanced = DeviceResourceBudget(
    lowResource: true,
    television: true,
    totalMemoryBytes: 1900000000,
    processors: 4);
const _minimal = DeviceResourceBudget(
    lowResource: true,
    television: true,
    totalMemoryBytes: 1024 * 1024 * 1024,
    processors: 2);

/// Observe public Scheduler registration, including duplicate registrations.
/// The real SDK dispatcher still delivers every injected FrameTiming batch.
class _TrackingBinding extends AutomatedTestWidgetsFlutterBinding {
  static final Map<TimingsCallback, int> registrations = {};
  int get timingListenerCount => registrations.values.fold(0, (a, b) => a + b);
  @override
  void addTimingsCallback(TimingsCallback callback) {
    registrations.update(callback, (value) => value + 1, ifAbsent: () => 1);
    super.addTimingsCallback(callback);
  }

  @override
  void removeTimingsCallback(TimingsCallback callback) {
    final value = registrations[callback];
    if (value == 1) {
      registrations.remove(callback);
    } else if (value != null) {
      registrations[callback] = value - 1;
    }
    super.removeTimingsCallback(callback);
  }
}

FrameTiming _frame(int start, {bool slow = false}) => FrameTiming(
    vsyncStart: start,
    buildStart: start + 100,
    buildFinish: start + 4100,
    rasterStart: start + 4200,
    rasterFinish: start + (slow ? 34200 : 8200),
    rasterFinishWallTime: start + (slow ? 34200 : 8200));

void _pressure(_TrackingBinding binding) {
  final seed = binding.currentSystemFrameTimeStamp.inMicroseconds + 1;
  binding.platformDispatcher.onReportTimings?.call([_frame(seed)]);
  binding.platformDispatcher.onReportTimings?.call([
    for (var i = 0; i < 24; ++i)
      _frame(seed + 2000000 + i * 16667,
          slow: const {0, 1, 6, 7, 12, 13}.contains(i)),
  ]);
}

Widget _host(Widget child,
        {bool active = true,
        bool reduced = false,
        DeviceResourceBudget budget = _balanced,
        GlobalKey<NavigatorState>? navigator}) =>
    MaterialApp(
        navigatorKey: navigator,
        home: MediaQuery(
            data: MediaQueryData(disableAnimations: reduced),
            child:
                TvMotionScope(active: active, budget: budget, child: child)));

void main() {
  final binding = _TrackingBinding();
  final coreListeners = binding.timingListenerCount;
  final variant = TargetPlatformVariant.only(TargetPlatform.android);

  testWidgets(
      'real timings latch adaptive motion once and nested scopes share one monitor',
      (tester) async {
    final active = ValueNotifier(true);
    late TvMotionSpec spec;
    await tester.pumpWidget(ValueListenableBuilder<bool>(
        valueListenable: active,
        builder: (_, value, __) =>
            _host(TvMotionScope(child: Builder(builder: (context) {
              spec = TvMotionSpec.of(context);
              return const Text('Catalog');
            })), active: value)));
    await tester.pumpAndSettle();
    expect(spec.animate, isTrue);
    expect(binding.timingListenerCount, coreListeners + 1);
    _pressure(binding);
    await tester.pump();
    expect(spec.animate, isFalse);
    expect(binding.timingListenerCount, coreListeners);
    active.value = false;
    await tester.pump();
    active.value = true;
    await tester.pump();
    expect(spec.animate, isFalse); // Latched for this mounted screen.
    expect(binding.timingListenerCount, coreListeners);
    await tester.pumpWidget(const SizedBox());
    active.dispose();
    expect(tester.takeException(), isNull);
  }, variant: variant);

  testWidgets(
      'hidden reduced and minimal scopes do not process or latch pressure',
      (tester) async {
    for (final mode in ['hidden', 'reduced', 'minimal']) {
      final enabled = ValueNotifier(false);
      late TvMotionSpec spec;
      await tester.pumpWidget(ValueListenableBuilder<bool>(
          valueListenable: enabled,
          builder: (_, value, __) => _host(Builder(builder: (context) {
                spec = TvMotionSpec.of(context);
                return Text(mode);
              }),
                  active: mode != 'hidden' || value,
                  reduced: mode == 'reduced' && !value,
                  budget: mode == 'minimal' && !value ? _minimal : _balanced)));
      await tester.pumpAndSettle();
      expect(spec.animate, isFalse);
      expect(binding.timingListenerCount, coreListeners);
      _pressure(binding);
      await tester.pump();
      enabled.value = true;
      await tester.pump();
      expect(spec.animate, isTrue, reason: mode);
      expect(binding.timingListenerCount, coreListeners + 1);
      await tester.pumpWidget(const SizedBox());
      enabled.dispose();
      expect(binding.timingListenerCount, coreListeners);
    }
    expect(tester.takeException(), isNull);
  }, variant: variant);

  testWidgets(
      'covered player route and paused lifecycle cannot poison the catalog monitor',
      (tester) async {
    final navigator = GlobalKey<NavigatorState>();
    late TvMotionSpec spec;
    await tester.pumpWidget(_host(Builder(builder: (context) {
      spec = TvMotionSpec.of(context);
      return const Text('Catalog');
    }), navigator: navigator));
    await tester.pumpAndSettle();
    expect(binding.timingListenerCount, coreListeners + 1);
    unawaited(navigator.currentState!.push(PageRouteBuilder<void>(
        transitionDuration: Duration.zero,
        reverseTransitionDuration: Duration.zero,
        pageBuilder: (_, __, ___) => const Scaffold(body: Text('PLAYER')))));
    await tester.pumpAndSettle();
    expect(binding.timingListenerCount, coreListeners);
    _pressure(binding);
    await tester.pump();
    navigator.currentState!.pop();
    await tester.pumpAndSettle();
    expect(spec.animate, isTrue);
    expect(binding.timingListenerCount, coreListeners + 1);
    binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
    await tester.pump();
    expect(binding.timingListenerCount, coreListeners);
    _pressure(binding);
    await tester.pump();
    binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await tester.pump();
    expect(spec.animate, isTrue);
    expect(binding.timingListenerCount, coreListeners + 1);
    await tester.pumpWidget(const SizedBox());
    expect(binding.timingListenerCount, coreListeners);
    expect(tester.takeException(), isNull);
  }, variant: variant);

  testWidgets('disposing removes only its own Scheduler listener',
      (tester) async {
    var externalReports = 0;
    void external(List<FrameTiming> frames) {
      externalReports += frames.length;
    }

    binding.addTimingsCallback(external);
    await tester.pumpWidget(_host(const Text('Catalog')));
    await tester.pumpAndSettle();
    expect(binding.timingListenerCount, coreListeners + 2);
    await tester.pumpWidget(const SizedBox());
    expect(binding.timingListenerCount, coreListeners + 1);
    _pressure(binding);
    expect(externalReports, 25);
    binding.removeTimingsCallback(external);
    expect(binding.timingListenerCount, coreListeners);
    expect(tester.takeException(), isNull);
  }, variant: variant);
}
