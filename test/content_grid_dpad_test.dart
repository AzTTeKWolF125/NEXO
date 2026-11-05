import 'package:nexo_player/config/device_mode.dart';
import 'package:nexo_player/widgets/common.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  testWidgets('TV can return through every previous row of a large lazy grid',
      (tester) async {
    DeviceMode.setUiMode(DeviceUiMode.tv);
    await tester.binding.setSurfaceSize(const Size(960, 540));
    addTearDown(() async {
      DeviceMode.setUiMode(DeviceUiMode.auto);
      await tester.binding.setSurfaceSize(null);
    });
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: Column(children: [
          TextButton(onPressed: () {}, child: const Text('Header')),
          Expanded(
            child: ContentGrid(
              items: List.generate(500,
                  (i) => {'stream_id': '$i', 'name': 'Movie $i', 'image': ''}),
              titleKey: 'name',
              imageKey: 'image',
              onTap: (_) {},
            ),
          ),
        ]),
      ),
    ));
    await tester.pumpAndSettle();
    Focus.of(tester.element(find.text('Movie 0'))).requestFocus();
    await tester.pumpAndSettle();
    int focusedIndex() {
      final card = FocusManager.instance.primaryFocus?.context
          ?.findAncestorWidgetOfExactType<ContentCard>();
      return int.tryParse(card?.title.replaceFirst('Movie ', '') ?? '') ?? -1;
    }

    for (var i = 0; i < 30; i++) {
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
      await tester.pump(const Duration(milliseconds: 45));
    }
    final bottom = focusedIndex();
    expect(bottom, greaterThan(100));
    var previous = bottom;
    for (var i = 0; i < 30; i++) {
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowUp);
      await tester.pump(const Duration(milliseconds: 45));
      final current = focusedIndex();
      expect(current, greaterThanOrEqualTo(0),
          reason: 'Focus left the grid before reaching the first row');
      expect(current, lessThan(previous));
      previous = current;
      if (current < 8) break;
    }
    expect(previous, lessThan(8));
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox());
  });
}
