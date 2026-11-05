import 'dart:async';

import 'package:flutter/material.dart';

import '../models/models.dart';
import '../screens/player_screen.dart';
import '../screens/series_detail_screen.dart';
import '../screens/vod_detail_screen.dart';
import '../state/app_state.dart';
import '../utils/logger.dart';
import 'api_service.dart';
import 'recommendation_service.dart';

class ContinueWatchingLauncher {
  ContinueWatchingLauncher._();

  static final _pendingLaunches = Expando<Map<String, Object>>();

  static Future<void> open(
    BuildContext context, {
    required WatchedItem item,
    required ApiService api,
    required AppState appState,
  }) async {
    if (!context.mounted) return;
    final navigator = Navigator.of(context);
    final pending = _pendingLaunches[navigator] ??= <String, Object>{};
    final key = '${api.account.launcherAccountId}:${item.type}:${item.id}';
    if (pending.containsKey(key)) return;
    final ticket = Object();
    pending[key] = ticket;
    void release() {
      if (identical(pending[key], ticket)) pending.remove(key);
    }

    try {
      await _open(context,
          item: item, api: api, appState: appState, onLaunchCancelled: release);
    } catch (error, stack) {
      Logger.error('Continue Watching launch failed: $error\n$stack');
      if (context.mounted && identical(pending[key], ticket)) {
        ScaffoldMessenger.maybeOf(context)?.showSnackBar(const SnackBar(
          content: Text('No se pudo abrir el contenido. Intenta de nuevo.'),
        ));
      }
    } finally {
      release();
    }
  }

  static Future<void> _open(
    BuildContext context, {
    required WatchedItem item,
    required ApiService api,
    required AppState appState,
    required VoidCallback onLaunchCancelled,
  }) async {
    if (item.type == 'live') {
      final candidates = api.liveCandidates(item.id);
      if (!context.mounted) return;
      await Navigator.push(
        context,
        MaterialPageRoute(
          builder: (_) => PlayerScreen(
            title: item.title,
            primaryUrl:
                candidates.isNotEmpty ? candidates.first : item.streamUrl,
            fallbackUrl: candidates.length > 1 ? candidates[1] : null,
            isLive: true,
            itemId: item.id,
            itemType: 'live',
            appState: appState,
          ),
        ),
      );
      return;
    }

    if (item.type == 'series') {
      await _openSeries(context,
          item: item,
          api: api,
          appState: appState,
          onLaunchCancelled: onLaunchCancelled);
      return;
    }

    if (item.type == 'vod' && item.streamUrl.trim().isNotEmpty) {
      final playlist = RecommendationService.buildMoviePlaylistFromHistory(
        item: item,
        api: api,
        state: appState,
      );
      final currentIndex = playlist.indexWhere(
        (entry) => entry['id'] == item.id,
      );
      if (!context.mounted) return;
      await Navigator.push(
        context,
        MaterialPageRoute(
          builder: (_) => PlayerScreen(
            title: item.title,
            primaryUrl: item.streamUrl,
            isLive: false,
            itemId: item.id,
            itemType: 'vod',
            appState: appState,
            resumePositionSeconds: item.progressSeconds,
            playlist: playlist.isEmpty
                ? [
                    {
                      'id': item.id,
                      'title': item.title,
                      'url': item.streamUrl,
                      'imageUrl': item.imageUrl,
                    },
                  ]
                : playlist,
            playlistIndex: currentIndex < 0 ? 0 : currentIndex,
          ),
        ),
      );
      return;
    }

    if (!context.mounted) return;
    await Navigator.push(
      context,
      MaterialPageRoute(
        builder: (_) => VodDetailScreen(
          item: {
            'stream_id': item.id,
            'name': item.title,
            'stream_icon': item.imageUrl,
          },
          api: api,
          appState: appState,
          initialContinueItem: item,
        ),
      ),
    );
  }

  static Future<void> _openSeries(
    BuildContext context, {
    required WatchedItem item,
    required ApiService api,
    required AppState appState,
    required VoidCallback onLaunchCancelled,
  }) async {
    final seriesId = item.parentId ?? item.id;
    if (!context.mounted) return;
    final loading = _ContinueLoading.show(
      context,
      'Cargando episodio...',
      onLaunchCancelled,
    );

    Map<String, dynamic>? info;
    try {
      final cacheKey = 'series_info_$seriesId';
      final cached = appState.getAccountCache(
        api.account,
        cacheKey,
        allowExpired: true,
      );
      if (cached != null && cached.isNotEmpty && cached.first is Map) {
        info = Map<String, dynamic>.from(cached.first as Map);
      }
      if (info == null ||
          !appState.isAccountCacheFresh(api.account, cacheKey)) {
        final fresh = await api.getSeriesInfo(seriesId);
        if (fresh != null) {
          info = fresh;
          appState.setAccountCache(api.account, cacheKey, [fresh]);
          unawaited(appState.flushPersistentCache().catchError((Object error) {
            Logger.warn('Continue Watching cache persistence failed: $error');
          }));
        }
      }
    } finally {
      loading.close();
    }

    if (!context.mounted || loading.cancelled) return;

    final episodes = info?['episodes'] as Map?;
    if (episodes != null) {
      final playlist = _buildSeriesPlaylist(
        api: api,
        appState: appState,
        episodes: episodes,
        seriesId: seriesId,
        seriesTitle: item.parentTitle?.trim().isNotEmpty == true
            ? item.parentTitle!
            : item.title,
        fallbackCover: item.imageUrl,
      );
      final index = playlist.indexWhere((entry) => entry['id'] == item.id);
      if (index >= 0) {
        final selected = playlist[index];
        await Navigator.push(
          context,
          MaterialPageRoute(
            builder: (_) => PlayerScreen(
              title: selected['title'] ?? item.title,
              primaryUrl: selected['url'] ?? item.streamUrl,
              isLive: false,
              itemId: selected['id'] ?? item.id,
              itemType: 'series',
              appState: appState,
              resumePositionSeconds: item.progressSeconds,
              playlist: playlist,
              playlistIndex: index,
            ),
          ),
        );
        return;
      }
    }

    if (item.streamUrl.trim().isNotEmpty) {
      await Navigator.push(
        context,
        MaterialPageRoute(
          builder: (_) => PlayerScreen(
            title: item.title,
            primaryUrl: item.streamUrl,
            isLive: false,
            itemId: item.id,
            itemType: 'series',
            appState: appState,
            resumePositionSeconds: item.progressSeconds,
            playlist: [
              {
                'id': item.id,
                'title': item.title,
                'url': item.streamUrl,
                'imageUrl': item.imageUrl,
                if (item.parentId != null) 'parentId': item.parentId!,
                if (item.parentTitle != null) 'parentTitle': item.parentTitle!,
              },
            ],
          ),
        ),
      );
      return;
    }

    await Navigator.push(
      context,
      MaterialPageRoute(
        builder: (_) => SeriesDetailScreen(
          api: api,
          appState: appState,
          seriesId: seriesId,
          title: item.parentTitle?.trim().isNotEmpty == true
              ? item.parentTitle!
              : item.title,
          coverUrl: item.imageUrl,
        ),
      ),
    );
  }

  static List<String> _sortedSeasonKeys(Map episodes) {
    final keys = episodes.keys.map((key) => '$key').toList();
    keys.sort((a, b) {
      final aNum = int.tryParse(a);
      final bNum = int.tryParse(b);
      if (aNum != null && bNum != null) return aNum.compareTo(bNum);
      if (aNum != null) return -1;
      if (bNum != null) return 1;
      return a.compareTo(b);
    });
    return keys;
  }

  static List<Map<String, String>> _buildSeriesPlaylist({
    required ApiService api,
    required AppState appState,
    required Map episodes,
    required String seriesId,
    required String seriesTitle,
    required String fallbackCover,
  }) {
    final playlist = <Map<String, String>>[];
    for (final seasonKey in _sortedSeasonKeys(episodes)) {
      final seasonEpisodes = episodes[seasonKey] as List? ?? const [];
      for (final ep in seasonEpisodes) {
        final epId = ep['id'];
        final ext = (ep['container_extension'] ?? 'mp4').toString();
        final epTitle = ep['title']?.toString() ?? 'Episodio $epId';
        final epNum = ep['episode_num']?.toString() ?? '';
        final still = ep['info']?['movie_image']?.toString() ?? fallbackCover;
        final saved = appState.getContinueWatching('$epId', 'series');

        playlist.add({
          'id': '$epId',
          'title': '$seriesTitle · $epTitle',
          'url': api.seriesUrl(epId, ext),
          'imageUrl': still,
          'parentId': seriesId,
          'parentTitle': seriesTitle,
          'seasonKey': seasonKey,
          'seasonTitle': 'Temporada $seasonKey',
          'episodeTitle': epTitle,
          if (saved != null && saved.parentId == seriesId)
            'resumeSeconds': '${saved.progressSeconds}',
          if (epNum.isNotEmpty) 'episodeNumber': epNum,
        });
      }
    }
    return playlist;
  }
}

/// Owns exactly the loading route it created. A delayed API reply must not pop
/// a different page after the viewer has already dismissed this dialog.
class _ContinueLoading {
  final NavigatorState navigator;
  final DialogRoute<void> route;
  final VoidCallback onCancelled;
  bool _closedByOwner = false;
  bool _cancelled = false;

  _ContinueLoading(this.navigator, this.route, this.onCancelled);

  bool get cancelled => _cancelled;

  static _ContinueLoading show(
      BuildContext context, String message, VoidCallback onCancelled) {
    final navigator = Navigator.of(context, rootNavigator: true);
    final route = DialogRoute<void>(
      context: context,
      barrierDismissible: false,
      builder: (_) => AlertDialog(
        backgroundColor: const Color(0xFF111111),
        content: Row(mainAxisSize: MainAxisSize.min, children: [
          const SizedBox(
            width: 24,
            height: 24,
            child: CircularProgressIndicator(strokeWidth: 2.4),
          ),
          const SizedBox(width: 14),
          Flexible(
            child: Text(message, style: const TextStyle(color: Colors.white)),
          ),
        ]),
      ),
    );
    final loading = _ContinueLoading(navigator, route, onCancelled);
    unawaited(navigator.push(route).then((_) {
      if (!loading._closedByOwner) loading._cancel();
    }));
    return loading;
  }

  void _cancel() {
    if (_cancelled) return;
    _cancelled = true;
    onCancelled();
  }

  void close() {
    if (!navigator.mounted || !route.isActive) {
      if (!_closedByOwner) _cancel();
      return;
    }
    if (!route.isCurrent) _cancel();
    _closedByOwner = true;
    navigator.removeRoute(route);
  }
}
