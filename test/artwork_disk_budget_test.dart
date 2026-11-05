import 'dart:io';

import 'package:nexo_player/services/artwork_disk_budget.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('large original posters evict older files by bytes, not just count',
      () async {
    final directory = await Directory.systemTemp.createTemp('nexo-artwork-');
    addTearDown(() => directory.delete(recursive: true));
    final files = <String, File>{};
    for (final name in ['old', 'middle', 'new']) {
      files[name] = await File('${directory.path}/$name.jpg')
          .writeAsBytes(List.filled(1024, 7));
    }
    final budget = ArtworkDiskBudget(
      maximumBytes: 2048,
      maximumEntries: 100,
      readEntries: () async => [
        for (final entry in files.entries)
          if (await entry.value.exists())
            ArtworkCacheEntry(
                entry.key,
                await entry.value.length(),
                DateTime.utc(
                    2026, 1, files.keys.toList().indexOf(entry.key) + 1)),
      ],
      removeEntry: (key) => files[key]!.delete().then((_) {}),
    );
    final result = await budget.enforce();
    expect(result.deletedEntries, 1);
    expect(result.remainingBytes, 2048);
    expect(await files['old']!.exists(), isFalse);
    expect(await files['new']!.exists(), isTrue);
    final again = await budget.enforce();
    expect(again.deletedEntries, 0);
    expect(again.remainingEntries, 2);
  });

  test('a failed deletion remains accounted for in the disk budget', () async {
    final result = await ArtworkDiskBudget(
      maximumBytes: 0,
      maximumEntries: 0,
      readEntries: () async => [
        ArtworkCacheEntry('locked', 8192, DateTime.utc(2026)),
      ],
      removeEntry: (_) async => throw const FileSystemException('Locked'),
    ).enforce();
    expect(result.failedEntries, 1);
    expect(result.deletedEntries, 0);
    expect(result.remainingBytes, 8192);
    expect(result.remainingEntries, 1);
  });
}
