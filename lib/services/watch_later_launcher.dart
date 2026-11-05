import 'package:flutter/material.dart';

import '../models/models.dart';
import '../screens/series_detail_screen.dart';
import '../screens/vod_detail_screen.dart';
import '../state/app_state.dart';
import 'api_service.dart';

class WatchLaterLauncher {
  WatchLaterLauncher._();

  static Future<void> open(
    BuildContext context, {
    required WatchLaterItem item,
    required ApiService api,
    required AppState state,
  }) async {
    if (item.type == 'series') {
      final catalog =
          state.getAccountCache(api.account, 'series', allowExpired: true) ??
              const [];
      final match = _findById(catalog, item.id, 'series_id');
      if (!context.mounted) return;
      await Navigator.push(
        context,
        MaterialPageRoute(
          builder: (_) => SeriesDetailScreen(
            api: api,
            appState: state,
            seriesId: item.id,
            title: '${match?['name'] ?? item.title}',
            coverUrl: '${match?['cover'] ?? item.imageUrl}',
          ),
        ),
      );
      return;
    }

    final catalog =
        state.getAccountCache(api.account, 'vod_streams', allowExpired: true) ??
            const [];
    final match = _findById(catalog, item.id, 'stream_id');
    if (!context.mounted) return;
    await Navigator.push(
      context,
      MaterialPageRoute(
        builder: (_) => VodDetailScreen(
          item: match ??
              <String, dynamic>{
                'stream_id': item.id,
                'name': item.title,
                'stream_icon': item.imageUrl,
                'category_id': item.categoryId,
                'container_extension': item.containerExtension,
              },
          api: api,
          appState: state,
        ),
      ),
    );
  }

  static Map? _findById(List catalog, String id, String key) {
    for (final entry in catalog) {
      if (entry is Map && '${entry[key] ?? ''}' == id) return entry;
    }
    return null;
  }
}
