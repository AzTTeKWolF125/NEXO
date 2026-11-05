import 'package:nexo_player/widgets/player_buffering_indicator.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  testWidgets('TV buffering overlay settles without a continuous ticker',
      (tester) async {
    await tester.pumpWidget(const MaterialApp(
      home: PlayerBufferingIndicator(reducedMotion: true),
    ));
    await tester.pumpAndSettle();
    expect(find.text('Cargando…'), findsOneWidget);
    expect(find.byType(CircularProgressIndicator), findsNothing);
    expect(tester.binding.transientCallbackCount, 0);
    expect(tester.binding.hasScheduledFrame, isFalse);
  });

  testWidgets('mobile may keep the animated indicator', (tester) async {
    await tester.pumpWidget(const MaterialApp(
      home: PlayerBufferingIndicator(reducedMotion: false),
    ));
    expect(find.byType(CircularProgressIndicator), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
    await tester.pumpAndSettle();
  });
}
