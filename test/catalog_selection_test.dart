import 'dart:math';
import 'package:nexo_player/services/catalog_selection.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('top 30 of 50000 items equals full sort, scores each item just once',
      () {
    final source = List.generate(50000, (i) => i)..shuffle(Random(7));
    final original = source.toList();
    var calls = 0;
    final actual = topCatalogItems(source, limit: 30, score: (item) {
      calls++;
      return item;
    });
    expect(actual, List.generate(30, (i) => 49999 - i));
    expect(calls, source.length);
    expect(source, original);
  });

  test('equal scores retain source order and original object references', () {
    final items = List.generate(100, (i) => {'id': i, 'score': i ~/ 10});
    final result = topCatalogItems(items, limit: 5, score: (e) => e['score']!);
    expect(result.map((e) => e['id']), [90, 91, 92, 93, 94]);
    expect(identical(result.first, items[90]), isTrue);
  });

  test('empty, short and disabled shelves need no full-size allocation', () {
    expect(topCatalogItems<int>([], limit: 30, score: (e) => e), isEmpty);
    expect(topCatalogItems([1, 3, 2], limit: 30, score: (e) => e), [3, 2, 1]);
    expect(
        topCatalogItems([1],
            limit: 0, score: (_) => throw StateError('unused')),
        isEmpty);
    expect(
        topCatalogItems([1],
            limit: -1, score: (_) => throw StateError('unused')),
        isEmpty);
  });
}
