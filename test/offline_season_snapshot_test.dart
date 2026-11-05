import 'dart:async';

import 'package:nexo_player/config/device_mode.dart';
import 'package:nexo_player/models/models.dart';
import 'package:nexo_player/models/offline_download.dart';
import 'package:nexo_player/screens/series_detail_screen.dart';
import 'package:nexo_player/services/api_service.dart';
import 'package:nexo_player/services/offline_download_service.dart';
import 'package:nexo_player/state/app_state.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _HeldDownloads extends ChangeNotifier implements OfflineDownloadService {
  final firstFinished = Completer<void>();
  final calls = <OfflineDownloadItem>[];

  @override
  OfflineDownloadItem? find(String type, String id, {String accountKey = ''}) =>
      null;

  @override
  Future<OfflineDownloadItem> startDownload({
    required String type,
    required String contentId,
    required String title,
    required String imageUrl,
    required String sourceUrl,
    String? parentId,
    String? parentTitle,
    String? seasonTitle,
    String accountKey = '',
    String parentImageUrl = '',
    int? episodeNumber,
    int? seasonNumber,
  }) async {
    final item = OfflineDownloadItem(
        key: '$type|$contentId',
        contentId: contentId,
        type: type,
        title: title,
        imageUrl: imageUrl,
        sourceUrl: sourceUrl,
        localPath: '',
        parentId: parentId,
        parentTitle: parentTitle,
        seasonTitle: seasonTitle,
        accountKey: accountKey,
        parentImageUrl: parentImageUrl,
        episodeNumber: episodeNumber,
        seasonNumber: seasonNumber,
        status: 'completed',
        bytesReceived: 100,
        totalBytes: 100,
        createdAt: DateTime.utc(2026),
        updatedAt: DateTime.utc(2026));
    calls.add(item);
    if (calls.length == 1) await firstFinished.future;
    return item;
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

void main() {
  testWidgets('changing the selector cannot relabel an in-flight season batch',
      (tester) async {
    SharedPreferences.setMockInitialValues({});
    DeviceMode.setUiMode(DeviceUiMode.mobile);
    await tester.binding.setSurfaceSize(const Size(430, 932));
    const account = Account(
        name: 'Prueba',
        baseUrl: 'https://synthetic.invalid',
        username: 'synthetic',
        password: 'synthetic');
    final state = AppState();
    final downloads = _HeldDownloads();
    await tester.runAsync(() => state.addAccount(account));
    state.setAccountCache(
        account,
        'series_info_batch',
        [
          {
            'info': {'plot': 'Sinopsis de prueba'},
            'episodes': {
              for (var season = 1; season <= 2; season++)
                '$season': [
                  for (var episode = 1; episode <= 2; episode++)
                    {
                      'id': '${season}_$episode',
                      'title': 'Capítulo $episode',
                      'episode_num': episode,
                    }
                ]
            }
          }
        ],
        scheduleSave: false);
    addTearDown(() async {
      if (!downloads.firstFinished.isCompleted) {
        downloads.firstFinished.complete();
      }
      state.dispose();
      downloads.dispose();
      DeviceMode.setUiMode(DeviceUiMode.auto);
      await tester.binding.setSurfaceSize(null);
    });
    await tester.pumpWidget(MaterialApp(
        home: SeriesDetailScreen(
      api: ApiService(account),
      appState: state,
      downloads: downloads,
      seriesId: 'batch',
      title: 'Serie de prueba',
      coverUrl: '',
    )));
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.text('Descargar temporada'));
    await tester.tap(find.text('Descargar temporada'));
    await tester.pumpAndSettle();
    expect(downloads.calls, hasLength(2),
        reason:
            'The whole season must be registered before its first transfer finishes');
    expect(downloads.firstFinished.isCompleted, isFalse);
    final selector = find.byKey(const ValueKey('series-season-selector'));
    await tester.ensureVisible(selector);
    await tester.pumpAndSettle();
    await tester.tap(selector);
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('season-option-2')));
    await tester.pumpAndSettle();
    expect(downloads.firstFinished.isCompleted, isFalse);
    downloads.firstFinished.complete();
    await tester.pumpAndSettle();
    expect(downloads.calls, hasLength(2));
    expect(downloads.calls.map((item) => item.seasonTitle),
        everyElement('Temporada 1'));
    expect(downloads.calls.map((item) => item.seasonNumber), everyElement(1));
    expect(downloads.calls.map((item) => item.episodeNumber), [1, 2]);
    expect(downloads.calls.map((item) => item.accountKey),
        everyElement(account.accountKey));
    expect(
        find.text('Temporada 2 · 2 episodios').hitTestable(), findsOneWidget);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox());
  });
}
