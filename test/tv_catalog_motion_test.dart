import 'package:nexo_player/config/device_mode.dart';
import 'package:nexo_player/config/device_resource_budget.dart';
import 'package:nexo_player/theme/app_theme.dart';
import 'package:nexo_player/widgets/common.dart';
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

Widget _host(Widget child,
        {DeviceResourceBudget budget = _balanced,
        bool reduced = false,
        bool accessible = false,
        double pixelRatio = 1,
        bool active = true}) =>
    MaterialApp(
        home: MediaQuery(
            data: MediaQueryData(
                size: const Size(1280, 720),
                devicePixelRatio: pixelRatio,
                disableAnimations: reduced,
                accessibleNavigation: accessible),
            child: TvMotionScope(
                budget: budget, active: active, child: Scaffold(body: child))));

Widget _cardAndChip() => Column(children: [
      SizedBox(
          width: 180,
          height: 280,
          child: ContentCard(title: 'Película', imageUrl: '', onTap: () {})),
      CategoryChip(label: 'Acción', selected: false, onTap: () {}),
    ]);

Finder _surface(Finder owner, Type type) => find.descendant(
    of: owner,
    matching: find.byWidgetPredicate((widget) =>
        widget.runtimeType == type &&
        (widget is Container
            ? widget.transform != null
            : widget is AnimatedContainer && widget.transform != null)));

void main() {
  setUp(() => DeviceMode.setUiMode(DeviceUiMode.tv));
  tearDown(() => DeviceMode.setUiMode(DeviceUiMode.auto));

  testWidgets(
      '1-GiB cards and category chips show focus without animation tickers',
      (tester) async {
    await tester.pumpWidget(_host(_cardAndChip(), budget: _minimal));
    await tester.pumpAndSettle();
    for (final label in ['Película', 'Acción']) {
      Focus.of(tester.element(find.text(label))).requestFocus();
      await tester.pump();
      await tester.pump();
      final owner = label == 'Película'
          ? find.byType(ContentCard)
          : find.byType(CategoryChip);
      expect(
          find.descendant(of: owner, matching: find.byType(AnimatedContainer)),
          findsNothing);
      final surface = tester.widget<Container>(_surface(owner, Container));
      expect(surface.transform!.storage[0], 1);
      expect((surface.decoration! as BoxDecoration).color, AppColors.accentBg);
      expect(tester.binding.transientCallbackCount, 0);
    }
    await tester.pumpWidget(const SizedBox());
    expect(tester.takeException(), isNull);
  }, variant: TargetPlatformVariant.only(TargetPlatform.android));

  testWidgets(
      'balanced TV focus moves finitely and leaves no idle frame ticker',
      (tester) async {
    await tester.pumpWidget(_host(_cardAndChip()));
    await tester.pumpAndSettle();
    Focus.of(tester.element(find.text('Película'))).requestFocus();
    await tester.pump();
    await tester.pump();
    final surface = tester.widget<AnimatedContainer>(
        _surface(find.byType(ContentCard), AnimatedContainer));
    expect(surface.duration, const Duration(milliseconds: 120));
    expect(surface.transform!.storage[0], closeTo(1.015, 0.0001));
    await tester.pump(const Duration(milliseconds: 60));
    expect(tester.binding.transientCallbackCount, greaterThan(0));
    await tester.pump(const Duration(milliseconds: 180));
    expect(tester.binding.transientCallbackCount, 0);
    await tester.pumpWidget(const SizedBox());
  }, variant: TargetPlatformVariant.only(TargetPlatform.android));

  testWidgets(
      'poster layout and decode width stay fixed throughout focus animation',
      (tester) async {
    await tester.pumpWidget(_host(
        SizedBox(
            width: 180,
            height: 280,
            child: ContentCard(
                title: 'Poster estable',
                imageUrl: 'https://synthetic.invalid/focus-width-poster.jpg',
                onTap: () {})),
        pixelRatio: 2));
    await tester.pump();
    final image = find.byType(CachedImage);
    final layout =
        find.descendant(of: image, matching: find.byType(LayoutBuilder));
    final thumbnail = find.descendant(
        of: image,
        matching: find.byWidgetPredicate(
            (widget) => widget.runtimeType.toString() == '_VisibleThumbnail'));
    final before = tester.getSize(image);
    final constraintsBefore =
        tester.renderObject<RenderBox>(layout).constraints;
    final int decodeBefore =
        (tester.widget(thumbnail) as dynamic).memoryWidth as int;
    expect(decodeBefore,
        artworkDecodeWidth(logicalWidth: before.width, devicePixelRatio: 2));
    final surfaceBefore = tester.widget<AnimatedContainer>(
        _surface(find.byType(ContentCard), AnimatedContainer));
    expect(
        ((surfaceBefore.decoration! as BoxDecoration).border! as Border)
            .left
            .width,
        2);
    Focus.of(tester.element(find.text('Poster estable'))).requestFocus();
    await tester.pump();
    await tester.pump();
    for (final elapsed in [30, 30, 80]) {
      await tester.pump(Duration(milliseconds: elapsed));
      expect(tester.getSize(image), before);
      expect(tester.renderObject<RenderBox>(layout).constraints,
          constraintsBefore);
      expect((tester.widget(thumbnail) as dynamic).memoryWidth, decodeBefore);
      final surface = tester.widget<AnimatedContainer>(
          _surface(find.byType(ContentCard), AnimatedContainer));
      expect(
          ((surface.decoration! as BoxDecoration).border! as Border).left.width,
          2);
    }
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(milliseconds: 100));
    expect(tester.takeException(), isNull);
  }, variant: TargetPlatformVariant.only(TargetPlatform.android));

  testWidgets(
      'reduced motion and accessible navigation retain static focus feedback',
      (tester) async {
    for (final accessible in [false, true]) {
      await tester.pumpWidget(
          _host(_cardAndChip(), reduced: !accessible, accessible: accessible));
      await tester.pumpAndSettle();
      Focus.of(tester.element(find.text('Acción'))).requestFocus();
      await tester.pump();
      await tester.pump();
      expect(
          _surface(find.byType(CategoryChip), AnimatedContainer), findsNothing);
      final chip = tester
          .widget<Container>(_surface(find.byType(CategoryChip), Container));
      expect(chip.transform!.storage[0], 1);
      expect((chip.decoration! as BoxDecoration).color, AppColors.accentBg);
      expect(tester.binding.transientCallbackCount, 0);
    }
    await tester.pumpWidget(const SizedBox());
  }, variant: TargetPlatformVariant.only(TargetPlatform.android));

  testWidgets('hidden TV motion scope stops a running card focus transition',
      (tester) async {
    final active = ValueNotifier(true);
    await tester.pumpWidget(ValueListenableBuilder<bool>(
        valueListenable: active,
        builder: (_, value, __) => _host(_cardAndChip(), active: value)));
    await tester.pumpAndSettle();
    Focus.of(tester.element(find.text('Película'))).requestFocus();
    await tester.pump();
    await tester.pump();
    active.value = false;
    await tester.pump();
    expect(_surface(find.byType(ContentCard), AnimatedContainer), findsNothing);
    expect(tester.binding.transientCallbackCount, 0);
    await tester.pumpWidget(const SizedBox());
    active.dispose();
  }, variant: TargetPlatformVariant.only(TargetPlatform.android));

  testWidgets('TV effects keep a large catalog lazy while D-pad focus advances',
      (tester) async {
    await tester.binding.setSurfaceSize(const Size(1280, 720));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.pumpWidget(_host(
        ContentGrid(
            items: List.generate(
                3000,
                (index) => {
                      'stream_id': '$index',
                      'name': 'Película $index',
                      'stream_icon': ''
                    }),
            titleKey: 'name',
            imageKey: 'stream_icon',
            onTap: (_) {}),
        budget: _minimal));
    await tester.pumpAndSettle();
    expect(tester.widgetList(find.byType(ContentCard)).length, lessThan(80));
    Focus.of(tester.element(find.text('Película 0'))).requestFocus();
    await tester.pumpAndSettle();
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
    await tester.pumpAndSettle();
    expect(tester.widgetList(find.byType(ContentCard)).length, lessThan(80));
    expect(tester.binding.transientCallbackCount, 0);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox());
  }, variant: TargetPlatformVariant.only(TargetPlatform.android));
}
