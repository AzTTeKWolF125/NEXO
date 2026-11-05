import 'package:nexo_player/widgets/player_episode_shelf.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  List<Map<String, String>> catalog() => List.generate(
      1200,
      (i) => {
            'id': '$i',
            'title': 'Episode $i',
            'seasonKey': '${i ~/ 400 + 1}',
            'episodeNumber': '${i % 400 + 1}',
          });

  testWidgets('DPAD selects offscreen episodes and moves between seasons',
      (tester) async {
    int? selected;
    var exited = false;
    await tester.pumpWidget(MaterialApp(
        home: Scaffold(
            body: SizedBox(
      width: 600,
      height: 140,
      child: PlayerEpisodeShelf(
          playlist: catalog(),
          currentIndex: 798,
          tvUi: true,
          onSelected: (i) => selected = i,
          onExit: () => exited = true,
          onInteraction: () {}),
    ))));
    await tester.pumpAndSettle();
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
    await tester.pumpAndSettle();
    await tester.sendKeyEvent(LogicalKeyboardKey.select);
    expect(selected, 799);
    expect(find.byKey(const ValueKey('episode-card-799')), findsOneWidget);
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
    await tester.pumpAndSettle();
    await tester.sendKeyEvent(LogicalKeyboardKey.select);
    expect(selected, 1199);
    expect(find.byKey(const ValueKey('episode-card-1199')), findsOneWidget);
    await tester.sendKeyEvent(LogicalKeyboardKey.goBack,
        physicalKey: PhysicalKeyboardKey.escape);
    expect(exited, isTrue);
    expect(tester.takeException(), isNull);
  });

  testWidgets('touch activates cards without requiring remote focus',
      (tester) async {
    int? selected;
    await tester.pumpWidget(MaterialApp(
        home: SizedBox(
            width: 360,
            height: 130,
            child: PlayerEpisodeShelf(
                playlist: catalog().take(3).toList(),
                currentIndex: 0,
                tvUi: false,
                onSelected: (i) => selected = i,
                onExit: () {},
                onInteraction: () {}))));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('episode-card-1')));
    expect(selected, 1);
  });
}
