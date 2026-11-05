import 'package:nexo_player/config/device_mode.dart';
import 'package:nexo_player/config/device_resource_budget.dart';
import 'package:nexo_player/widgets/tv_focus_card.dart';
import 'package:nexo_player/widgets/tv_motion.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

const _minimal = DeviceResourceBudget(
    lowResource: true,
    television: true,
    totalMemoryBytes: 1024 * 1024 * 1024,
    processors: 2);
const _balanced = DeviceResourceBudget(
    lowResource: true,
    television: true,
    totalMemoryBytes: 1900000000,
    processors: 4);

Widget _host(
        {required VoidCallback open,
        required VoidCallback refresh,
        DeviceResourceBudget budget = _minimal,
        bool reduced = false,
        double textScale = 1}) =>
    MaterialApp(
      home: MediaQuery(
        data: MediaQueryData(
            size: const Size(960, 540),
            disableAnimations: reduced,
            textScaler: TextScaler.linear(textScale)),
        child: TvMotionScope(
            budget: budget,
            child: Scaffold(
              body: Padding(
                  padding: const EdgeInsets.all(24),
                  child: Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Expanded(
                            child: TvCatalogNavigationCard(
                                title: 'TV en directo',
                                subtitle: '120 canales',
                                icon: Icons.live_tv,
                                autofocus: true,
                                onPressed: open,
                                onRefresh: refresh)),
                        const SizedBox(width: 14),
                        Expanded(
                            child: TvCatalogNavigationCard(
                                title: 'Películas',
                                subtitle: '900 títulos',
                                icon: Icons.movie,
                                onPressed: open)),
                        const SizedBox(width: 14),
                        Expanded(
                            child: TvCatalogNavigationCard(
                                title: 'Series',
                                subtitle: '200 series',
                                icon: Icons.video_library,
                                onPressed: open)),
                      ])),
            )),
      ),
    );

TvCatalogFocusSurface _surface(WidgetTester tester, int card) =>
    tester.widget<TvCatalogFocusSurface>(find.descendant(
        of: find.byType(TvCatalogNavigationCard).at(card),
        matching: find.byType(TvCatalogFocusSurface)));

void main() {
  setUp(() => DeviceMode.setUiMode(DeviceUiMode.tv));
  tearDown(() => DeviceMode.setUiMode(DeviceUiMode.auto));

  testWidgets(
      'TV main cards remain aligned, focusable and functional on 1-GiB hardware',
      (tester) async {
    await tester.binding.setSurfaceSize(const Size(960, 540));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    var opened = 0;
    var refreshed = 0;
    await tester
        .pumpWidget(_host(open: () => opened++, refresh: () => refreshed++));
    await tester.pumpAndSettle();
    final cards = find.byType(TvCatalogNavigationCard);
    final first = tester.getRect(cards.at(0));
    for (var index = 1; index < 3; index++) {
      final rect = tester.getRect(cards.at(index));
      expect(rect.top, first.top);
      expect(rect.height, first.height);
      expect(rect.bottom, lessThan(540));
    }
    expect(find.byType(AnimatedContainer), findsNothing);
    expect(_surface(tester, 0).focused, isTrue);
    expect((_surface(tester, 0).decoration.border! as Border).top.color,
        Colors.white);
    await tester.sendKeyDownEvent(LogicalKeyboardKey.select);
    await tester.pump(const Duration(milliseconds: 900));
    await tester.sendKeyUpEvent(LogicalKeyboardKey.select);
    expect(refreshed, 1);
    expect(opened, 0);
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
    await tester.pumpAndSettle();
    expect(_surface(tester, 1).focused, isTrue);
    await tester.sendKeyEvent(LogicalKeyboardKey.select);
    expect(opened, 1);
    expect(tester.binding.transientCallbackCount, 0);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox());
  }, variant: TargetPlatformVariant.only(TargetPlatform.android));

  testWidgets(
      'reduced motion removes TV catalog transitions while preserving focus',
      (tester) async {
    await tester.binding.setSurfaceSize(const Size(960, 540));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    Widget mount(bool reduced) =>
        _host(open: () {}, refresh: () {}, budget: _balanced, reduced: reduced);
    await tester.pumpWidget(mount(false));
    await tester.pumpAndSettle();
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
    await tester.pump();
    expect(find.byType(AnimatedContainer), findsNWidgets(3));
    await tester.pumpWidget(mount(true));
    await tester.pumpAndSettle();
    expect(find.byType(AnimatedContainer), findsNothing);
    expect(_surface(tester, 1).focused, isTrue);
    expect((_surface(tester, 1).decoration.border! as Border).top.color,
        Colors.white);
    expect(tester.binding.transientCallbackCount, 0);
    await tester.pumpWidget(const SizedBox());
    expect(tester.takeException(), isNull);
  }, variant: TargetPlatformVariant.only(TargetPlatform.android));

  testWidgets(
      'TV catalog navigation remains readable without overflow at 200 percent text',
      (tester) async {
    await tester.binding.setSurfaceSize(const Size(960, 540));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.pumpWidget(_host(open: () {}, refresh: () {}, textScale: 2));
    await tester.pumpAndSettle();
    for (final label in ['TV en directo', 'Películas', 'Series']) {
      expect(find.text(label).hitTestable(), findsOneWidget);
    }
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox());
  }, variant: TargetPlatformVariant.only(TargetPlatform.android));
}
