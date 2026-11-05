import 'package:flutter/foundation.dart';

import '../models/offline_download.dart';

class OfflineDownloadService extends ChangeNotifier {
  OfflineDownloadService._();

  static final OfflineDownloadService instance = OfflineDownloadService._();

  bool get isSupported => false;

  List<OfflineDownloadItem> get downloads => const [];

  Future<void> load() async {}

  OfflineDownloadItem? find(String type, String contentId,
          {String accountKey = ''}) =>
      null;

  Future<OfflineDownloadItem> startDownload({
    required String type,
    required String contentId,
    required String title,
    required String imageUrl,
    required String sourceUrl,
    String? parentId,
    String? parentTitle,
    String parentImageUrl = '',
    String? seasonTitle,
    String accountKey = '',
    int? seasonNumber,
    int? episodeNumber,
  }) {
    throw const OfflineDownloadException(
      'Las descargas offline no estan disponibles en web.',
    );
  }

  Future<void> retry(OfflineDownloadItem item) => startDownload(
        type: item.type,
        contentId: item.contentId,
        title: item.title,
        imageUrl: item.imageUrl,
        sourceUrl: item.sourceUrl,
        parentId: item.parentId,
        parentTitle: item.parentTitle,
        parentImageUrl: item.parentImageUrl,
        seasonTitle: item.seasonTitle,
        accountKey: item.accountKey,
        seasonNumber: item.seasonNumber,
        episodeNumber: item.episodeNumber,
      );

  Future<void> delete(OfflineDownloadItem item) async {}

  Future<void> clearAll() async {}

  String? playbackUrl(OfflineDownloadItem item) => null;
}
