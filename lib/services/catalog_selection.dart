/// Select a small, highest-scored shelf without copying/sorting the catalog.
/// Ties retain source order and scoring happens once per item.
List<T> topCatalogItems<T>(
  Iterable<T> source, {
  required int limit,
  required int Function(T) score,
}) {
  if (limit <= 0) return <T>[];
  final selected = <T>[];
  final scores = <int>[];
  for (final item in source) {
    final value = score(item);
    if (selected.length == limit && value <= scores.last) continue;
    var low = 0;
    var high = scores.length;
    while (low < high) {
      final middle = (low + high) ~/ 2;
      if (value > scores[middle]) {
        high = middle;
      } else {
        low = middle + 1;
      }
    }
    selected.insert(low, item);
    scores.insert(low, value);
    if (selected.length > limit) {
      selected.removeLast();
      scores.removeLast();
    }
  }
  return selected;
}
