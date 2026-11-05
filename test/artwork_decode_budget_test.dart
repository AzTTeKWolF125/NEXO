import 'package:nexo_player/widgets/common.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  testWidgets(
      'a mounted catalog card acquires its image loader on the first frame',
      (tester) async {
    await tester.pumpWidget(MaterialApp(
        home: Scaffold(
            body: SizedBox(
      width: 160,
      height: 300,
      child: ContentCard(
          title: 'Prueba',
          imageUrl: 'https://synthetic.invalid/first-frame-poster.jpg',
          onTap: () {}),
    ))));
    expect(find.byType(CachedImage), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(milliseconds: 100));
    expect(tester.takeException(), isNull);
  });
  test('cards decode displayed physical pixels instead of a fixed tiny image',
      () {
    expect(artworkDecodeWidth(logicalWidth: 150, devicePixelRatio: 2), 300);
    expect(artworkDecodeWidth(logicalWidth: 210, devicePixelRatio: 2), 420);
    expect(artworkDecodeWidth(logicalWidth: 500, devicePixelRatio: 3), 640);
  });
  test('poster and backdrop budgets remain bounded on low-memory hardware', () {
    expect(
        artworkDecodeWidth(
            logicalWidth: 500,
            devicePixelRatio: 3,
            role: ArtworkRole.poster,
            lowResource: true),
        420);
    expect(
        artworkDecodeWidth(
            logicalWidth: 900,
            devicePixelRatio: 2,
            role: ArtworkRole.backdrop,
            lowResource: true),
        960);
    expect(
        artworkDecodeWidth(
            logicalWidth: 1920,
            devicePixelRatio: 1,
            role: ArtworkRole.backdrop),
        1280);
  });
  test('invalid or unbounded dimensions cannot overflow decode sizing', () {
    expect(
        artworkDecodeWidth(
            logicalWidth: double.infinity, devicePixelRatio: double.nan),
        240);
    expect(artworkDecodeWidth(logicalWidth: 0, devicePixelRatio: 0), 240);
  });
}
