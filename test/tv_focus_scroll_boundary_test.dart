import 'package:nexo_player/widgets/tv_controls.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  testWidgets('an unhandled TV arrow reaches the page scroll handler',
      (tester) async {
    var pageScrollRequests = 0;
    await tester.pumpWidget(MaterialApp(
        home: Scaffold(
      body: Focus(
        canRequestFocus: false,
        onKeyEvent: (_, event) {
          if (event is KeyDownEvent &&
              event.logicalKey == LogicalKeyboardKey.arrowDown) {
            pageScrollRequests++;
            return KeyEventResult.handled;
          }
          return KeyEventResult.ignored;
        },
        child: const Center(
            child: SizedBox(
                width: 200,
                child: TvFocusButton(
                    label: 'Única acción', onPressed: _noop, autofocus: true))),
      ),
    )));
    await tester.pumpAndSettle();
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
    await tester.pumpAndSettle();
    expect(pageScrollRequests, 1);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox());
  });
}

void _noop() {}
