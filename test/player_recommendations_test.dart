import 'package:nexo_player/widgets/player_recommendations.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  final catalog = List.generate(
      61,
      (i) => <String, String>{
            'title': 'Movie $i',
            'rating': '8.5',
          });

  testWidgets('remote reaches all 60 cards, selects, and can cancel',
      (tester) async {
    final focus = FocusNode();
    addTearDown(focus.dispose);
    int? selected;
    var interactions = 0;
    var cancelled = false;
    await tester.pumpWidget(MaterialApp(
        home: Scaffold(
            body: SizedBox(
      height: 260,
      width: 700,
      child: PlayerRecommendations(
          playlist: catalog,
          currentIndex: 0,
          tvUi: true,
          isSeries: false,
          preEnd: true,
          countdown: 0,
          focusNode: focus,
          onInteraction: () => interactions++,
          onCancel: () => cancelled = true,
          onSelected: (i) => selected = i),
    ))));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('recommendation-card-60')), findsNothing);
    for (var i = 0; i < 59; i++) {
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
      await tester.pump();
    }
    await tester.pumpAndSettle();
    expect(
        find.byKey(const ValueKey('recommendation-card-60')), findsOneWidget);
    expect(find.text('60 / 60'), findsOneWidget);
    await tester.sendKeyEvent(LogicalKeyboardKey.select);
    expect(selected, 60);
    expect(interactions, 59);
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
    await tester.sendKeyEvent(LogicalKeyboardKey.select);
    expect(cancelled, isTrue);
    expect(tester.takeException(), isNull);
  });

  for (final size in const [Size(320, 568), Size(568, 320), Size(960, 540)]) {
    testWidgets('bottom panel fits $size and touch opens a card',
        (tester) async {
      tester.view.physicalSize = size;
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final focus = FocusNode();
      addTearDown(focus.dispose);
      int? selected;
      await tester.pumpWidget(MaterialApp(
          home: Scaffold(
              body: Stack(children: [
        Positioned(
            left: 10,
            right: 10,
            bottom: 10,
            height: PlayerRecommendations.panelHeight(size),
            child: PlayerRecommendations(
                playlist: catalog,
                currentIndex: 0,
                tvUi: false,
                isSeries: false,
                preEnd: false,
                countdown: 8,
                focusNode: focus,
                onInteraction: () {},
                onCancel: () {},
                onSelected: (i) => selected = i)),
      ]))));
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      await tester.tap(find.byKey(const ValueKey('recommendation-card-1')));
      expect(selected, 1);
      expect(tester.getTopLeft(find.byType(PlayerRecommendations)).dy,
          greaterThan(0));
    });
  }
}
