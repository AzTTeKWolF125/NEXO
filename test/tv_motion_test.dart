import 'package:nexo_player/config/device_resource_budget.dart';
import 'package:nexo_player/widgets/tv_motion.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

const balanced = DeviceResourceBudget(
  lowResource: true,
  television: true,
  totalMemoryBytes: 1900000000,
  processors: 4,
);
const enhanced = DeviceResourceBudget(
  lowResource: false,
  television: true,
  totalMemoryBytes: 4 * 1024 * 1024 * 1024,
  processors: 4,
);
const minimal = DeviceResourceBudget(
  lowResource: true,
  television: true,
  totalMemoryBytes: 1024 * 1024 * 1024,
  processors: 2,
);

Widget _host(Widget child,
        {bool reduced = false,
        bool accessible = false,
        bool ticker = true,
        bool active = true,
        DeviceResourceBudget? budget}) =>
    MaterialApp(
      home: MediaQuery(
        data: MediaQueryData(
            disableAnimations: reduced, accessibleNavigation: accessible),
        child: TickerMode(
          enabled: ticker,
          child: TvMotionScope(active: active, budget: budget, child: child),
        ),
      ),
    );

Offset _entryOffset(WidgetTester tester) {
  final transform = tester.widget<Transform>(find.descendant(
      of: find.byType(TvEnter), matching: find.byType(Transform)));
  return Offset(
      transform.transform.storage[12], transform.transform.storage[13]);
}

void main() {
  tearDown(() {
    debugDefaultTargetPlatformOverride = null;
  });

  testWidgets('1-GiB/two-core style is static and schedules no entry frames',
      (tester) async {
    late TvMotionSpec spec;
    await tester.pumpWidget(_host(Builder(builder: (context) {
      spec = TvMotionSpec.of(context, budget: minimal);
      return const TvEnter(budget: minimal, child: Text('TV'));
    })));
    expect(spec.animate, isFalse);
    expect(spec.duration, Duration.zero);
    expect(spec.focusScale, 1);
    expect(_entryOffset(tester), Offset.zero);
    expect(tester.binding.transientCallbackCount, 0);
    expect(find.byType(Opacity), findsNothing);
  });

  testWidgets('balanced and enhanced transitions are short and finite',
      (tester) async {
    for (final budget in [balanced, enhanced]) {
      late TvMotionSpec spec;
      await tester.pumpWidget(_host(Builder(builder: (context) {
        spec = TvMotionSpec.of(context, budget: budget);
        return TvEnter(
            key: ValueKey(budget), budget: budget, child: const Text('TV'));
      })));
      expect(spec.animate, isTrue);
      expect(spec.duration.inMilliseconds, inInclusiveRange(120, 160));
      expect(spec.entranceDuration.inMilliseconds, inInclusiveRange(150, 180));
      expect(_entryOffset(tester).dy, greaterThan(0));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 200));
      expect(_entryOffset(tester), Offset.zero);
      expect(tester.binding.transientCallbackCount, 0);
    }
  });

  testWidgets('reduced motion and accessible navigation bypass all transforms',
      (tester) async {
    for (final accessible in [false, true]) {
      late TvMotionSpec spec;
      await tester.pumpWidget(_host(Builder(builder: (context) {
        spec = TvMotionSpec.of(context, budget: enhanced);
        return const TvEnter(budget: enhanced, child: Text('TV'));
      }), reduced: !accessible, accessible: accessible));
      expect(spec.animate, isFalse);
      expect(spec.focusScale, 1);
      expect(spec.duration, Duration.zero);
      expect(_entryOffset(tester), Offset.zero);
      expect(tester.binding.transientCallbackCount, 0);
    }
  });

  testWidgets('inherited device budget changes settle existing card effects',
      (tester) async {
    late TvMotionSpec spec;
    final content = Builder(builder: (context) {
      spec = TvMotionSpec.of(context);
      return const TvEnter(child: Text('TV'));
    });
    await tester.pumpWidget(_host(content, budget: balanced));
    expect(spec.tier, DeviceMotionTier.balanced);
    expect(spec.animate, isTrue);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 25));
    await tester.pumpWidget(_host(content, budget: minimal));
    expect(spec.tier, DeviceMotionTier.minimal);
    expect(spec.animate, isFalse);
    expect(_entryOffset(tester), Offset.zero);
    expect(tester.binding.transientCallbackCount, 0);
  });

  testWidgets('system disableAnimations cancels an entrance even with MQ false',
      (tester) async {
    const entry = TvEnter(budget: enhanced, child: Text('TV'));
    try {
      await tester.pumpWidget(_host(entry));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 30));
      expect(_entryOffset(tester).dy, greaterThan(0));
      tester.binding.platformDispatcher.accessibilityFeaturesTestValue =
          const FakeAccessibilityFeatures(disableAnimations: true);
      await tester.pump();
      expect(_entryOffset(tester), Offset.zero);
      expect(tester.binding.transientCallbackCount, 0);
      tester.binding.platformDispatcher.clearAccessibilityFeaturesTestValue();
      await tester.pump();
      expect(_entryOffset(tester), Offset.zero);
      expect(tester.binding.transientCallbackCount, 0);
    } finally {
      await tester.pumpWidget(const SizedBox());
      tester.binding.platformDispatcher.clearAccessibilityFeaturesTestValue();
    }
  });

  testWidgets('turning reduced motion on mid-entrance cancels without replay',
      (tester) async {
    const entry = TvEnter(budget: enhanced, child: Text('TV'));
    await tester.pumpWidget(_host(entry));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 30));
    expect(_entryOffset(tester).dy, greaterThan(0));
    await tester.pumpWidget(_host(entry, reduced: true));
    expect(_entryOffset(tester), Offset.zero);
    expect(tester.binding.transientCallbackCount, 0);
    await tester.pumpWidget(_host(entry));
    expect(_entryOffset(tester), Offset.zero);
    expect(tester.binding.transientCallbackCount, 0);
  });

  testWidgets('hidden tab or ancestor TickerMode settles and never replays',
      (tester) async {
    for (final ancestorOff in [false, true]) {
      const entry = TvEnter(budget: enhanced, child: Text('TV'));
      await tester.pumpWidget(_host(entry));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 35));
      expect(_entryOffset(tester).dy, greaterThan(0));
      await tester
          .pumpWidget(_host(entry, active: ancestorOff, ticker: !ancestorOff));
      expect(_entryOffset(tester), Offset.zero);
      expect(tester.binding.transientCallbackCount, 0);
      await tester.pumpWidget(_host(entry));
      expect(_entryOffset(tester), Offset.zero);
      expect(tester.binding.transientCallbackCount, 0);
      await tester.pumpWidget(const SizedBox());
    }
  });

  testWidgets('covering Home with player route disables its retained tickers',
      (tester) async {
    final navigator = GlobalKey<NavigatorState>();
    var enabled = true;
    await tester.pumpWidget(MaterialApp(
      navigatorKey: navigator,
      home: TvMotionScope(child: Builder(builder: (context) {
        enabled = TickerMode.valuesOf(context).enabled;
        return const TvEnter(budget: enhanced, child: Text('Home'));
      })),
    ));
    await tester.pump();
    expect(enabled, isTrue);
    navigator.currentState!.push(PageRouteBuilder<void>(
      transitionDuration: Duration.zero,
      pageBuilder: (_, __, ___) => const Scaffold(body: Text('Player')),
    ));
    await tester.pump();
    expect(enabled, isFalse);
    await tester.pump();
    expect(tester.binding.transientCallbackCount, 0);
    navigator.currentState!.pop();
    await tester.pump();
    expect(enabled, isTrue);
    expect(_entryOffset(tester), Offset.zero);
  });

  testWidgets('background lifecycle stops entry without a delayed replay',
      (tester) async {
    await tester
        .pumpWidget(_host(const TvEnter(budget: enhanced, child: Text('TV'))));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 30));
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    await tester.pump();
    expect(_entryOffset(tester), Offset.zero);
    expect(tester.binding.transientCallbackCount, 0);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await tester.pump();
    expect(_entryOffset(tester), Offset.zero);
    expect(tester.binding.transientCallbackCount, 0);
  });

  testWidgets('entrance keeps the same child state while frames animate',
      (tester) async {
    var childBuilds = 0;
    final child = Builder(builder: (_) {
      childBuilds++;
      return const Text('Cached child');
    });
    await tester.pumpWidget(_host(TvEnter(budget: enhanced, child: child)));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 50));
    await tester.pump(const Duration(milliseconds: 200));
    expect(childBuilds, 1);
    expect(find.text('Cached child'), findsOneWidget);
    expect(tester.binding.transientCallbackCount, 0);
  });

  testWidgets('TV effects do not enable desktop motion paths', (tester) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.windows;
    try {
      late TvMotionSpec spec;
      await tester.pumpWidget(_host(Builder(builder: (context) {
        spec = TvMotionSpec.of(context, budget: enhanced);
        return const Text('Desktop');
      })));
      expect(spec.animate, isFalse);
      expect(spec.duration, Duration.zero);
      await tester.pumpWidget(const SizedBox());
    } finally {
      debugDefaultTargetPlatformOverride = null;
    }
  });
}
