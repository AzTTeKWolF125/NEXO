import 'package:flutter/material.dart';

import '../config/device_mode.dart';
import '../models/offline_download.dart';
import '../services/offline_download_service.dart';
import '../state/app_state.dart';
import '../theme/app_theme.dart';
import '../widgets/common.dart';
import '../widgets/tv_controls.dart';
import '../widgets/mobile_chrome.dart';
import 'player_screen.dart';

String _downloadSeriesKey(OfflineDownloadItem item) {
  final scope = item.accountKey.trim().isEmpty ? 'legacy' : item.accountKey;
  final parentId = item.parentId?.trim() ?? '';
  if (parentId.isNotEmpty) return '$scope|series:$parentId';
  final title = item.parentTitle?.trim().toLowerCase() ?? '';
  if (title.isNotEmpty) return '$scope|title:$title';
  return '$scope|item:${item.key}';
}

String offlineSeriesArtworkUrl(Iterable<OfflineDownloadItem> items) {
  for (final item in items) {
    if (item.parentImageUrl.trim().isNotEmpty) return item.parentImageUrl;
  }
  for (final item in items) {
    if (item.imageUrl.trim().isNotEmpty) return item.imageUrl;
  }
  return '';
}

class OfflineDownloadsScreen extends StatefulWidget {
  final AppState appState;
  final OfflineDownloadService? downloads;

  const OfflineDownloadsScreen(
      {super.key, required this.appState, this.downloads});

  @override
  State<OfflineDownloadsScreen> createState() => _OfflineDownloadsScreenState();
}

class _OfflineDownloadsScreenState extends State<OfflineDownloadsScreen> {
  late final OfflineDownloadService _downloads;
  late final Future<void> _loadFuture;

  @override
  void initState() {
    super.initState();
    _downloads = widget.downloads ?? OfflineDownloadService.instance;
    _loadFuture = DeviceMode.supportsOfflineDownloads
        ? _downloads.load()
        : Future<void>.value();
  }

  void _showSnack(String message) {
    if (!mounted) return;
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(message)));
  }

  void _play(OfflineDownloadItem item) {
    if (!DeviceMode.supportsOfflineDownloads) return;
    final url = _downloads.playbackUrl(item);
    if (url == null) {
      _showSnack('Esta descarga todavia no esta lista');
      return;
    }

    Navigator.push(
      context,
      MaterialPageRoute(
        builder: (_) => PlayerScreen(
          title: item.title,
          primaryUrl: url,
          isLive: false,
          itemId: item.contentId,
          itemType: item.type,
          appState: widget.appState,
          playlist: [
            {
              'id': item.contentId,
              'title': item.title,
              'url': url,
              'imageUrl': item.imageUrl,
              if (item.parentId != null) 'parentId': item.parentId!,
              if (item.parentTitle != null) 'parentTitle': item.parentTitle!,
            },
          ],
        ),
      ),
    );
  }

  Future<void> _retry(OfflineDownloadItem item) async {
    if (!DeviceMode.supportsOfflineDownloads) return;
    try {
      await _downloads.retry(item);
      _showSnack('Descarga lista');
    } on OfflineDownloadException catch (e) {
      _showSnack(e.message);
    } on UnsupportedError catch (e) {
      _showSnack(e.message ?? 'Este formato aun no se puede descargar');
    } catch (_) {
      _showSnack('No se pudo descargar este contenido');
    }
  }

  Future<void> _delete(OfflineDownloadItem item) async {
    await _downloads.delete(item);
    _showSnack('Descarga eliminada');
  }

  Widget _buildGroupedDownloads(List<OfflineDownloadItem> items) {
    final movies = items.where((item) => item.type != 'series').toList()
      ..sort(compareOfflineDownloadArrival);
    final seriesGroups = _buildSeriesGroups(items);

    final sections = <Widget>[];
    var hasAutofocus = false;

    void addItems(String title, List<OfflineDownloadItem> groupItems) {
      if (groupItems.isEmpty) return;

      sections.add(_DownloadSectionHeader(
        title: title,
        subtitle: _sectionSubtitle(groupItems),
      ));

      for (final item in groupItems) {
        sections.add(
          Padding(
            key: ValueKey('download-item-${item.key}'),
            padding: const EdgeInsets.only(bottom: 12),
            child: _DownloadTile(
              item: item,
              autofocus: !hasAutofocus,
              onPlay: item.isCompleted ? () => _play(item) : null,
              onRetry: item.isFailed ? () => _retry(item) : null,
              onDelete: () => _delete(item),
            ),
          ),
        );
        hasAutofocus = true;
      }
    }

    addItems('Películas', movies);

    if (seriesGroups.isNotEmpty) {
      final totalEpisodes = seriesGroups.fold<int>(
        0,
        (sum, group) => sum + group.items.length,
      );

      sections.add(
        _DownloadSectionHeader(
          title: 'Series',
          subtitle: '${seriesGroups.length} series - $totalEpisodes episodios',
        ),
      );

      for (final group in seriesGroups) {
        sections.add(
          Padding(
            key: ValueKey('download-series-${group.key}'),
            padding: const EdgeInsets.only(bottom: 12),
            child: _SeriesFolderTile(
              group: group,
              autofocus: !hasAutofocus,
              onOpen: () => _openSeriesGroup(group),
            ),
          ),
        );
        hasAutofocus = true;
      }
    }

    return ListView(
      key: const PageStorageKey('offline-downloads'),
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 24),
      children: sections,
    );
  }

  List<_SeriesDownloadGroup> _buildSeriesGroups(
      List<OfflineDownloadItem> items) {
    final grouped = <String, List<OfflineDownloadItem>>{};

    for (final item in items.where((entry) => entry.type == 'series')) {
      final key = _downloadSeriesKey(item);
      grouped.putIfAbsent(key, () => []).add(item);
    }

    final groups = grouped.entries.map((entry) {
      final groupItems = List<OfflineDownloadItem>.from(entry.value)
        ..sort(compareOfflineDownloadArrival);
      final title = _seriesTitle(groupItems.first);

      return _SeriesDownloadGroup(
        key: entry.key,
        title: title,
        imageUrl: offlineSeriesArtworkUrl(groupItems),
        items: groupItems,
      );
    }).toList();

    groups.sort(
        (a, b) => compareOfflineDownloadArrival(a.items.first, b.items.first));
    return groups;
  }

  String _seriesTitle(OfflineDownloadItem item) {
    final parentTitle = item.parentTitle?.trim();
    if (parentTitle != null && parentTitle.isNotEmpty) {
      return parentTitle;
    }
    return 'Serie';
  }

  void _openSeriesGroup(_SeriesDownloadGroup group) {
    if (!DeviceMode.supportsOfflineDownloads) return;
    Navigator.push(
      context,
      MaterialPageRoute(
        builder: (_) => _SeriesDownloadsGroupScreen(
          appState: widget.appState,
          downloads: _downloads,
          seriesKey: group.key,
          title: group.title,
        ),
      ),
    );
  }

  String _sectionSubtitle(List<OfflineDownloadItem> items) {
    final completed = items.where((item) => item.isCompleted).length;
    final downloading = items.where((item) => item.isDownloading).length;
    final queued = items.where((item) => item.isQueued).length;
    final failed = items.where((item) => item.isFailed).length;
    final parts = <String>['$completed listos'];
    if (downloading > 0) parts.add('$downloading descargando');
    if (queued > 0) parts.add('$queued en cola');
    if (failed > 0) parts.add('$failed con error');
    return '${items.length} elementos - ${parts.join(' - ')}';
  }

  @override
  Widget build(BuildContext context) {
    if (!DeviceMode.supportsOfflineDownloads) {
      return const _OfflineUnavailableScreen();
    }
    return MobileChromeScope(
        child: Scaffold(
      backgroundColor: AppColors.bg,
      appBar: AppBar(
        title: const Text('Descargas'),
        leading: const SafeBackButton(),
      ),
      body: MobileCanvas(
          child: FutureBuilder<void>(
        future: _loadFuture,
        builder: (context, snapshot) {
          if (snapshot.connectionState != ConnectionState.done) {
            return const Center(child: CircularProgressIndicator());
          }

          if (!_downloads.isSupported) {
            return const _EmptyDownloadsMessage(
              icon: Icons.web_asset_off_rounded,
              title: 'Modo offline no disponible',
              message:
                  'Las descargas locales no estan disponibles en esta plataforma.',
            );
          }

          return AnimatedBuilder(
            animation: _downloads,
            builder: (context, _) {
              final items = _downloads.downloads;

              if (items.isEmpty) {
                return const _EmptyDownloadsMessage(
                  icon: Icons.download_for_offline_outlined,
                  title: 'Sin descargas',
                  message:
                      'Descarga peliculas o episodios para verlos sin internet.',
                );
              }

              return _buildGroupedDownloads(items);
            },
          );
        },
      )),
    ));
  }
}

class _OfflineUnavailableScreen extends StatelessWidget {
  const _OfflineUnavailableScreen();

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      key: const ValueKey('offline-downloads-unavailable'),
      backgroundColor: AppColors.bg,
      appBar: AppBar(
        title: const Text('Tu contenido'),
        leading: const SafeBackButton(),
      ),
      body: Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const Icon(Icons.devices_rounded,
                  color: AppColors.accent, size: 44),
              const SizedBox(height: 16),
              const Text('Descargas solo en móviles y computadoras',
                  textAlign: TextAlign.center,
                  style: TextStyle(
                      color: AppColors.textPrimary,
                      fontSize: 22,
                      fontWeight: FontWeight.w700)),
              const SizedBox(height: 12),
              const Text('En tu televisor puedes reproducir el catálogo online.',
                  textAlign: TextAlign.center,
                  style: TextStyle(
                      color: AppColors.textSecondary, fontSize: 16)),
              const SizedBox(height: 24),
              TvFocusButton(
                autofocus: true,
                icon: Icons.arrow_back_rounded,
                label: 'Volver',
                onPressed: () => Navigator.maybePop(context),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _EmptyDownloadsMessage extends StatelessWidget {
  final IconData icon;
  final String title;
  final String message;

  const _EmptyDownloadsMessage({
    required this.icon,
    required this.title,
    required this.message,
  });

  @override
  Widget build(BuildContext context) {
    return Center(
      child: Padding(
        padding: const EdgeInsets.all(28),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(icon, color: AppColors.accent, size: 54),
            const SizedBox(height: 16),
            Text(
              title,
              textAlign: TextAlign.center,
              style: const TextStyle(
                color: AppColors.textPrimary,
                fontSize: 18,
                fontWeight: FontWeight.w800,
              ),
            ),
            const SizedBox(height: 8),
            Text(
              message,
              textAlign: TextAlign.center,
              style: const TextStyle(
                color: AppColors.textSecondary,
                fontSize: 14,
                height: 1.4,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _DownloadSectionHeader extends StatelessWidget {
  final String title;
  final String subtitle;

  const _DownloadSectionHeader({
    required this.title,
    required this.subtitle,
  });

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(2, 14, 2, 10),
      child: Row(
        children: [
          Container(
            width: 34,
            height: 34,
            decoration: BoxDecoration(
              color: AppColors.accentBg,
              borderRadius: BorderRadius.circular(11),
              border: Border.all(color: AppColors.accent, width: 0.8),
            ),
            child: const Icon(
              Icons.folder_special_outlined,
              color: AppColors.accent,
              size: 19,
            ),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  title,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    color: AppColors.textPrimary,
                    fontSize: 16,
                    fontWeight: FontWeight.w900,
                  ),
                ),
                const SizedBox(height: 2),
                Text(
                  subtitle,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    color: MobileUi.isActive(context)
                        ? AppColors.textSecondary
                        : AppColors.textHint,
                    fontSize: 12,
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _SeriesDownloadGroup {
  final String key;
  final String title;
  final String imageUrl;
  final List<OfflineDownloadItem> items;

  const _SeriesDownloadGroup({
    required this.key,
    required this.title,
    required this.imageUrl,
    required this.items,
  });
}

class _SeriesFolderTile extends StatelessWidget {
  final _SeriesDownloadGroup group;
  final bool autofocus;
  final VoidCallback onOpen;

  const _SeriesFolderTile({
    required this.group,
    required this.autofocus,
    required this.onOpen,
  });

  String get _subtitle {
    final completed = group.items.where((item) => item.isCompleted).length;
    final downloading = group.items.where((item) => item.isDownloading).length;
    final queued = group.items.where((item) => item.isQueued).length;
    final failed = group.items.where((item) => item.isFailed).length;
    final parts = <String>[
      '${group.items.length} episodios',
      '$completed listos'
    ];
    if (downloading > 0) parts.add('$downloading descargando');
    if (queued > 0) parts.add('$queued en cola');
    if (failed > 0) parts.add('$failed con error');
    return parts.join(' - ');
  }

  bool get _knownTotal =>
      group.items.every((item) => item.totalBytes > 0 || item.isCompleted);

  double get _progress {
    if (!_knownTotal) {
      return group.items.where((item) => item.isCompleted).length /
          group.items.length;
    }
    var total = 0;
    var received = 0;
    for (final item in group.items) {
      final bytes = item.totalBytes > 0 ? item.totalBytes : 1;
      total += bytes;
      received += item.isCompleted ? bytes : item.bytesReceived.clamp(0, bytes);
    }
    return total == 0 ? 0 : (received / total).clamp(0.0, 1.0);
  }

  @override
  Widget build(BuildContext context) {
    return TvFocusableAction(
      autofocus: autofocus,
      ensureVisible: true,
      onPressed: onOpen,
      builder: (context, focused) {
        return AnimatedContainer(
          duration: const Duration(milliseconds: 140),
          padding: const EdgeInsets.all(12),
          decoration: BoxDecoration(
            color: focused ? AppColors.cardHover : AppColors.card,
            borderRadius: BorderRadius.circular(18),
            border: Border.all(
              color: focused ? Colors.white : AppColors.border,
              width: focused ? 2.4 : 0.7,
            ),
            boxShadow: focused
                ? [
                    BoxShadow(
                      color: Colors.white.withValues(alpha: 0.18),
                      blurRadius: 16,
                      spreadRadius: 1,
                    ),
                  ]
                : null,
          ),
          child: Row(
            children: [
              ClipRRect(
                borderRadius: BorderRadius.circular(12),
                child: group.imageUrl.trim().isNotEmpty
                    ? CachedImage(
                        url: group.imageUrl,
                        width: 82,
                        height: 116,
                        fit: BoxFit.cover,
                      )
                    : Container(
                        width: 82,
                        height: 116,
                        color: AppColors.surface,
                        child: const Icon(
                          Icons.folder_special_outlined,
                          color: AppColors.accent,
                          size: 34,
                        ),
                      ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      group.title,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        color: AppColors.textPrimary,
                        fontSize: 16,
                        fontWeight: FontWeight.w900,
                      ),
                    ),
                    const SizedBox(height: 6),
                    Text(
                      _subtitle,
                      maxLines: 3,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        color: AppColors.textSecondary,
                        fontSize: 12.5,
                        height: 1.4,
                      ),
                    ),
                    const SizedBox(height: 10),
                    LinearProgressIndicator(
                      value: _progress,
                      minHeight: 4,
                      backgroundColor: Colors.white12,
                      valueColor:
                          const AlwaysStoppedAnimation(AppColors.accent),
                      semanticsLabel: 'Progreso de ${group.title}',
                    ),
                    const SizedBox(height: 6),
                    Text(
                      _knownTotal
                          ? '${(_progress * 100).floor()}% descargado'
                          : '${group.items.where((item) => item.isCompleted).length} de ${group.items.length} episodios listos',
                      style: const TextStyle(
                          color: AppColors.accent, fontSize: 13),
                    ),
                    const SizedBox(height: 10),
                    Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 10,
                        vertical: 6,
                      ),
                      decoration: BoxDecoration(
                        color: AppColors.accentBg,
                        borderRadius: BorderRadius.circular(999),
                        border: Border.all(
                          color: AppColors.accent.withValues(alpha: 0.45),
                          width: 0.8,
                        ),
                      ),
                      child: const Text(
                        'Abrir serie',
                        style: TextStyle(
                          color: AppColors.accent,
                          fontSize: 12,
                          fontWeight: FontWeight.w800,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 12),
              Icon(
                Icons.chevron_right_rounded,
                color: focused ? Colors.white : AppColors.textHint,
                size: 26,
              ),
            ],
          ),
        );
      },
    );
  }
}

class _DownloadTile extends StatelessWidget {
  final OfflineDownloadItem item;
  final bool autofocus;
  final VoidCallback? onPlay;
  final VoidCallback? onRetry;
  final VoidCallback onDelete;

  const _DownloadTile({
    required this.item,
    required this.autofocus,
    required this.onPlay,
    required this.onRetry,
    required this.onDelete,
  });

  @override
  Widget build(BuildContext context) {
    return TvFocusableAction(
      autofocus: autofocus,
      enabled: onPlay != null,
      ensureVisible: true,
      onPressed: onPlay ?? () {},
      builder: (context, focused) {
        return AnimatedContainer(
          duration: const Duration(milliseconds: 140),
          padding: const EdgeInsets.all(12),
          decoration: BoxDecoration(
            color: focused ? AppColors.cardHover : AppColors.card,
            borderRadius: BorderRadius.circular(18),
            border: Border.all(
              color: focused ? Colors.white : AppColors.border,
              width: focused ? 2.4 : 0.7,
            ),
          ),
          child: Row(
            children: [
              ClipRRect(
                borderRadius: BorderRadius.circular(12),
                child: SizedBox(
                  width: 82,
                  height: 116,
                  child: CachedImage(
                    url: item.imageUrl,
                    width: 82,
                    height: 116,
                    fit: BoxFit.cover,
                  ),
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      item.title,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        color: AppColors.textPrimary,
                        fontSize: 15,
                        fontWeight: FontWeight.w800,
                      ),
                    ),
                    const SizedBox(height: 6),
                    Text(
                      item.type == 'series'
                          ? 'Episodio offline'
                          : 'Pelicula offline',
                      style: TextStyle(
                        color: MobileUi.isActive(context)
                            ? AppColors.textSecondary
                            : AppColors.textHint,
                        fontSize: 12,
                      ),
                    ),
                    const SizedBox(height: 10),
                    LinearProgressIndicator(
                      value: item.progress,
                      minHeight: 5,
                      backgroundColor: Colors.white12,
                      valueColor: AlwaysStoppedAnimation(
                        item.isFailed ? AppColors.warning : AppColors.accent,
                      ),
                    ),
                    const SizedBox(height: 8),
                    Text(
                      _statusLabel,
                      maxLines: 3,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        color: item.isFailed
                            ? AppColors.warning
                            : AppColors.textSecondary,
                        fontSize: 12,
                      ),
                    ),
                    const SizedBox(height: 10),
                    Wrap(
                      spacing: 8,
                      runSpacing: 8,
                      children: [
                        if (onPlay != null)
                          _SmallActionButton(
                            key: ValueKey('download-play-${item.key}'),
                            icon: Icons.play_arrow_rounded,
                            label: 'Ver',
                            onPressed: onPlay,
                            primary: true,
                          ),
                        if (onRetry != null)
                          _SmallActionButton(
                            key: ValueKey('download-retry-${item.key}'),
                            icon: Icons.refresh_rounded,
                            label: 'Reintentar',
                            onPressed: onRetry,
                          ),
                        _SmallActionButton(
                          key: ValueKey('download-delete-${item.key}'),
                          icon: Icons.delete_outline_rounded,
                          label: 'Borrar',
                          onPressed: onDelete,
                          danger: true,
                        ),
                      ],
                    ),
                  ],
                ),
              ),
            ],
          ),
        );
      },
    );
  }

  String get _statusLabel {
    if (item.isCompleted) return 'Disponible sin internet';
    if (item.isDownloading) return 'Descargando ${item.progressLabel}';
    if (item.isFailed) {
      final error = item.error?.trim() ?? '';
      return error.isEmpty ? 'Error de descarga' : error;
    }
    return item.progressLabel;
  }
}

class _SmallActionButton extends StatelessWidget {
  final IconData icon;
  final String label;
  final VoidCallback? onPressed;
  final bool primary;
  final bool danger;

  const _SmallActionButton({
    super.key,
    required this.icon,
    required this.label,
    required this.onPressed,
    this.primary = false,
    this.danger = false,
  });

  @override
  Widget build(BuildContext context) {
    final color = danger ? AppColors.warning : AppColors.accent;
    return SizedBox(
      height: 36,
      child: TvFocusButton(
        onPressed: onPressed,
        icon: icon,
        label: label,
        filled: primary,
        accentColor: color,
        height: 36,
        padding: const EdgeInsets.symmetric(horizontal: 12),
      ),
    );
  }
}

class _SeriesDownloadsGroupScreen extends StatefulWidget {
  final AppState appState;
  final OfflineDownloadService downloads;
  final String seriesKey;
  final String title;

  const _SeriesDownloadsGroupScreen({
    required this.appState,
    required this.downloads,
    required this.seriesKey,
    required this.title,
  });

  @override
  State<_SeriesDownloadsGroupScreen> createState() =>
      _SeriesDownloadsGroupScreenState();
}

class _SeriesDownloadsGroupScreenState
    extends State<_SeriesDownloadsGroupScreen> {
  OfflineDownloadService get _downloads => widget.downloads;

  void _showSnack(String message) {
    if (!mounted) return;
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(message)));
  }

  String _seasonTitle(OfflineDownloadItem item) {
    if (item.seasonNumber != null) return 'Temporada ${item.seasonNumber}';
    final season = item.seasonTitle?.trim();
    if (season != null && season.isNotEmpty) {
      return season;
    }
    return 'Temporada';
  }

  int _seasonOrder(String title) {
    final match = RegExp(r'(\d+)').firstMatch(title);
    return int.tryParse(match?.group(1) ?? '') ?? 9999;
  }

  List<OfflineDownloadItem> _seriesItems() {
    final items = _downloads.downloads
        .where(
          (item) =>
              item.type == 'series' &&
              _downloadSeriesKey(item) == widget.seriesKey,
        )
        .toList();
    items.sort(compareOfflineDownloadArrival);
    return items;
  }

  String _sectionSubtitle(List<OfflineDownloadItem> items) {
    final completed = items.where((item) => item.isCompleted).length;
    final downloading = items.where((item) => item.isDownloading).length;
    final queued = items.where((item) => item.isQueued).length;
    final failed = items.where((item) => item.isFailed).length;
    final parts = <String>['$completed listos'];
    if (downloading > 0) parts.add('$downloading descargando');
    if (queued > 0) parts.add('$queued en cola');
    if (failed > 0) parts.add('$failed con error');
    return '${items.length} episodios - ${parts.join(' - ')}';
  }

  void _play(OfflineDownloadItem item) {
    if (!DeviceMode.supportsOfflineDownloads) return;
    final url = _downloads.playbackUrl(item);
    if (url == null) {
      _showSnack('Esta descarga todavia no esta lista');
      return;
    }

    Navigator.push(
      context,
      MaterialPageRoute(
        builder: (_) => PlayerScreen(
          title: item.title,
          primaryUrl: url,
          isLive: false,
          itemId: item.contentId,
          itemType: item.type,
          appState: widget.appState,
          playlist: [
            {
              'id': item.contentId,
              'title': item.title,
              'url': url,
              'imageUrl': item.imageUrl,
              if (item.parentId != null) 'parentId': item.parentId!,
              if (item.parentTitle != null) 'parentTitle': item.parentTitle!,
            },
          ],
        ),
      ),
    );
  }

  Future<void> _retry(OfflineDownloadItem item) async {
    if (!DeviceMode.supportsOfflineDownloads) return;
    try {
      await _downloads.retry(item);
      _showSnack('Descarga lista');
    } on OfflineDownloadException catch (e) {
      _showSnack(e.message);
    } on UnsupportedError catch (e) {
      _showSnack(e.message ?? 'Este formato aun no se puede descargar');
    } catch (_) {
      _showSnack('No se pudo descargar este episodio');
    }
  }

  Future<void> _delete(OfflineDownloadItem item) async {
    await _downloads.delete(item);
    _showSnack('Descarga eliminada');
    if (!mounted) return;
    if (_seriesItems().isEmpty) {
      Navigator.pop(context);
    }
  }

  Widget _buildSeriesDownloads(List<OfflineDownloadItem> items) {
    final grouped = <String, List<OfflineDownloadItem>>{};

    for (final item in items) {
      final season = _seasonTitle(item);
      grouped.putIfAbsent(season, () => []).add(item);
    }

    final seasons = grouped.entries.toList()
      ..sort((a, b) {
        final byOrder = _seasonOrder(a.key).compareTo(_seasonOrder(b.key));
        if (byOrder != 0) return byOrder;
        return a.key.toLowerCase().compareTo(b.key.toLowerCase());
      });

    final sections = <Widget>[];
    var hasAutofocus = false;

    for (final entry in seasons) {
      final seasonItems = List<OfflineDownloadItem>.from(entry.value)
        ..sort(compareOfflineDownloadArrival);

      sections.add(
        _DownloadSectionHeader(
          title: entry.key,
          subtitle: _sectionSubtitle(seasonItems),
        ),
      );

      for (final item in seasonItems) {
        sections.add(
          Padding(
            key: ValueKey('download-item-${item.key}'),
            padding: const EdgeInsets.only(bottom: 12),
            child: _DownloadTile(
              item: item,
              autofocus: !hasAutofocus,
              onPlay: item.isCompleted ? () => _play(item) : null,
              onRetry: item.isFailed ? () => _retry(item) : null,
              onDelete: () => _delete(item),
            ),
          ),
        );
        hasAutofocus = true;
      }
    }

    return ListView(
      key: PageStorageKey('offline-series-${widget.seriesKey}'),
      padding: const EdgeInsets.fromLTRB(16, 12, 16, 24),
      children: sections,
    );
  }

  @override
  Widget build(BuildContext context) {
    if (!DeviceMode.supportsOfflineDownloads) {
      return const _OfflineUnavailableScreen();
    }
    return MobileChromeScope(
        child: Scaffold(
      backgroundColor: AppColors.bg,
      appBar: AppBar(
        title: Text(widget.title),
        leading: const SafeBackButton(),
      ),
      body: MobileCanvas(
          child: AnimatedBuilder(
        animation: _downloads,
        builder: (context, _) {
          final items = _seriesItems();

          if (items.isEmpty) {
            return const _EmptyDownloadsMessage(
              icon: Icons.folder_off_outlined,
              title: 'Serie vacia',
              message: 'Ya no quedan episodios descargados en esta serie.',
            );
          }

          return _buildSeriesDownloads(items);
        },
      )),
    ));
  }
}
