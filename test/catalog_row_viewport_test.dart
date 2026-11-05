import 'package:nexo_player/config/device_mode.dart';
import 'package:nexo_player/widgets/common.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

List<Map<String, Object>> _items(int count) => List.generate(
    count,
    (i) => {
          'stream_id': '$i',
          'name': 'Película $i',
          'stream_icon': '',
          'year': '2026'
        });

Finder _card(int index) => find.byWidgetPredicate(
    (widget) => widget is ContentCard && widget.title == 'Película $index');

void main() {
  testWidgets(
      'TV centers a focused row with real neighbor peeks, never on horizontal moves',
      (tester) async {
    DeviceMode.setUiMode(DeviceUiMode.tv);
    await tester.binding.setSurfaceSize(const Size(1280, 720));
    addTearDown(() async {
      DeviceMode.setUiMode(DeviceUiMode.auto);
      await tester.binding.setSurfaceSize(null);
    });
    await tester.pumpWidget(MaterialApp(
        home: Scaffold(
            body: Column(children: [
      const SizedBox(height: 180),
      Expanded(
          child: ContentGrid(
              items: _items(70),
              titleKey: 'name',
              imageKey: 'stream_icon',
              contentLabel: 'Película',
              onTap: (_) {})),
    ]))));
    await tester.pumpAndSettle();
    Focus.of(tester.element(find.text('Película 0'))).requestFocus();
    await tester.pumpAndSettle();
    final grid = tester.widget<GridView>(find.byType(GridView));
    final columns =
        (grid.gridDelegate as SliverGridDelegateWithFixedCrossAxisCount)
            .crossAxisCount;
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
    await tester.pumpAndSettle();
    final viewport = tester.getRect(find.byType(GridView));
    final focused = tester.getRect(_card(columns));
    expect(focused.center.dy, closeTo(viewport.center.dy, 2));
    for (final index in [0, columns * 2]) {
      final neighbor = tester.getRect(_card(index));
      expect(neighbor.intersect(viewport).height, greaterThan(10));
      expect(neighbor.intersect(viewport).height, lessThan(neighbor.height));
    }
    final offset = grid.controller!.offset;
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
    await tester.pumpAndSettle();
    expect(grid.controller!.offset, closeTo(offset, 0.1));
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox());
  });

  for (final size in [const Size(1280, 720), const Size(1920, 1080)]) {
    testWidgets('wide non-TV grid fits two complete rows at $size',
        (tester) async {
      DeviceMode.setUiMode(DeviceUiMode.mobile);
      await tester.binding.setSurfaceSize(size);
      addTearDown(() async {
        DeviceMode.setUiMode(DeviceUiMode.auto);
        await tester.binding.setSurfaceSize(null);
      });
      await tester.pumpWidget(MaterialApp(
          home: Scaffold(
              body: Column(children: [
        const SizedBox(height: 180),
        Expanded(
            child: ContentGrid(
                items: _items(40),
                titleKey: 'name',
                imageKey: 'stream_icon',
                onTap: (_) {})),
      ]))));
      await tester.pumpAndSettle();
      final grid = tester.widget<GridView>(find.byType(GridView));
      final columns =
          (grid.gridDelegate as SliverGridDelegateWithFixedCrossAxisCount)
              .crossAxisCount;
      final viewport = tester.getRect(find.byType(GridView));
      final secondRow = tester.getRect(_card(columns));
      expect(secondRow.top, greaterThanOrEqualTo(viewport.top));
      expect(secondRow.bottom, lessThanOrEqualTo(viewport.bottom));
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox());
    });
  }
}
