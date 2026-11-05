import 'dart:convert';

import 'package:nexo_player/models/offline_download.dart';
import 'package:flutter_test/flutter_test.dart';

OfflineDownloadItem _item(String id, int order, int day) => OfflineDownloadItem(
    key: id,
    contentId: id,
    type: 'series',
    title: 'Episode $id',
    imageUrl: '',
    sourceUrl: 'https://example.invalid/$id.mp4',
    localPath: '',
    status: 'queued',
    bytesReceived: 0,
    totalBytes: 0,
    createdAt: DateTime.utc(2026, 1, day),
    updatedAt: DateTime.utc(2026, 1, day),
    queueOrder: order,
    accountKey: 'synthetic-account',
    parentId: 'series-1',
    parentTitle: 'Series',
    parentImageUrl: 'https://example.invalid/series.jpg',
    seasonNumber: 2,
    episodeNumber: day);

void main() {
  test('mixed legacy and sequenced records sort consistently after migration',
      () {
    final a = _item('new-one', 1, 3);
    final b = _item('new-two', 2, 1);
    final c = _item('legacy', 0, 2);
    for (final permutation in [
      [a, b, c],
      [a, c, b],
      [b, a, c],
      [b, c, a],
      [c, a, b],
      [c, b, a]
    ]) {
      final sorted = permutation.toList()..sort(compareOfflineDownloadArrival);
      expect(sorted.map((e) => e.key), ['legacy', 'new-one', 'new-two']);
    }
  });

  test('progress and storage round-trip retain queue and series identity', () {
    final original = _item('episode', 7, 3);
    final progress = original.copyWith(
        status: 'downloading',
        bytesReceived: 80,
        totalBytes: 100,
        updatedAt: DateTime.utc(2027),
        error: 'old failure');
    final restored = OfflineDownloadItem.fromJson(Map<String, dynamic>.from(
        jsonDecode(jsonEncode(progress.toJson())) as Map));
    expect(restored.queueOrder, 7);
    expect(restored.createdAt, original.createdAt);
    expect(restored.accountKey, original.accountKey);
    expect(restored.parentId, 'series-1');
    expect(restored.parentImageUrl, original.parentImageUrl);
    expect(restored.seasonNumber, 2);
    expect(restored.episodeNumber, 3);
    expect(restored.progress, 0.8);
    expect(restored.copyWith(status: 'queued', clearError: true).error, isNull);
    expect(restored.copyWith(status: 'queued').progressLabel, 'En cola');
  });
}
