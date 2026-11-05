import 'dart:async';

class ArtworkCacheEntry {
  const ArtworkCacheEntry(this.key, this.bytes, this.touched);
  final String key;
  final int bytes;
  final DateTime touched;
}

class ArtworkCachePruneResult {
  const ArtworkCachePruneResult({
    required this.remainingBytes,
    required this.remainingEntries,
    required this.deletedEntries,
    required this.failedEntries,
  });
  final int remainingBytes;
  final int remainingEntries;
  final int deletedEntries;
  final int failedEntries;
}

/// Serial, asynchronous LRU maintenance. Image display does not wait for a
/// directory scan, and both bytes and object count bound the settled cache.
class ArtworkDiskBudget {
  ArtworkDiskBudget({
    required this.maximumBytes,
    required this.maximumEntries,
    required this.readEntries,
    required this.removeEntry,
  });
  final int maximumBytes;
  final int maximumEntries;
  final Future<List<ArtworkCacheEntry>> Function() readEntries;
  final Future<void> Function(String key) removeEntry;
  Future<void> _tail = Future<void>.value();

  Future<ArtworkCachePruneResult> enforce() {
    final operation = _tail.then((_) async {
      final entries = await readEntries();
      var bytes = entries.fold<int>(0, (total, item) => total + item.bytes);
      var remaining = entries.length;
      var deleted = 0;
      var failed = 0;
      entries.sort((a, b) => a.touched.compareTo(b.touched));
      for (final entry in entries) {
        if (bytes <= maximumBytes && remaining <= maximumEntries) break;
        try {
          await removeEntry(entry.key);
          bytes -= entry.bytes;
          remaining--;
          deleted++;
        } catch (_) {
          // A locked file is accounted for, not reported as successfully freed.
          failed++;
        }
      }
      return ArtworkCachePruneResult(
          remainingBytes: bytes,
          remainingEntries: remaining,
          deletedEntries: deleted,
          failedEntries: failed);
    });
    _tail = operation.then<void>((_) {}, onError: (Object _, StackTrace __) {});
    return operation;
  }
}
