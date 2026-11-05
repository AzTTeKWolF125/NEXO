import 'dart:async';

import 'package:flutter/material.dart';
import '../config/device_mode.dart';
import '../config/platform_ui.dart';
import '../models/models.dart';
import '../services/api_service.dart';
import '../services/catalog_selection.dart';
import '../services/content_refresh_service.dart';
import '../services/continue_watching_launcher.dart';
import '../services/native_continue_watching_service.dart';
import '../services/watch_later_launcher.dart';
import '../state/app_state.dart';
import '../theme/app_theme.dart';
import '../widgets/common.dart';
import '../widgets/account_profile.dart';
import '../widgets/account_editor.dart';
import '../widgets/app_logo.dart';
import '../widgets/desktop_dashboard.dart';
import '../widgets/desktop_effects.dart';
import '../widgets/desktop_shell.dart';
import '../widgets/mobile_chrome.dart';
import '../widgets/mobile_dashboard.dart';
import 'live_tab.dart';
import 'offline_downloads_screen.dart';
import 'vod_tab.dart';
import 'series_tab.dart';
import 'settings_screen.dart';

class DashboardScreen extends StatefulWidget {
  final Account account;
  final AppState state;

  const DashboardScreen({
    super.key,
    required this.account,
    required this.state,
  });

  @override
  State<DashboardScreen> createState() => _DashboardScreenState();
}

class _DashboardScreenState extends State<DashboardScreen> {
  late final List<_DashboardItem> _allItems;
  List<_DashboardItem> get _items => [
        for (final item in _allItems)
          if (item.id != 'downloads' || DeviceMode.supportsOfflineDownloads) item,
      ];
  bool _refreshing = false;
  String? _refreshingScope;
  DateTime? _lastNavigationAt;
  List? _mobileMovieSource;
  List? _mobileSeriesSource;
  List _mobileMovieShelf = const [];
  List _mobileSeriesShelf = const [];

  Account get _currentAccount => widget.state.activeAccount ?? widget.account;

  void _editProfile() =>
      editAccountProfile(context, widget.state, account: _currentAccount);

  List _mobileShelf(String type) {
    final source = widget.state.getAccountCache(
            _currentAccount, type == 'vod' ? 'vod_streams' : 'series',
            allowExpired: true) ??
        const [];
    if (identical(
        source, type == 'vod' ? _mobileMovieSource : _mobileSeriesSource)) {
      return type == 'vod' ? _mobileMovieShelf : _mobileSeriesShelf;
    }
    final shelf =
        topCatalogItems(source.whereType<Map>(), limit: 12, score: (entry) {
      final raw =
          '${entry[type == 'vod' ? 'added' : 'last_modified'] ?? entry['added'] ?? entry['last_modified'] ?? ''}';
      final timestamp = int.tryParse(raw);
      if (timestamp != null) {
        return timestamp < 100000000000 ? timestamp * 1000 : timestamp;
      }
      return DateTime.tryParse(raw)?.millisecondsSinceEpoch ?? 0;
    });
    if (type == 'vod') {
      _mobileMovieSource = source;
      _mobileMovieShelf = shelf;
    } else {
      _mobileSeriesSource = source;
      _mobileSeriesShelf = shelf;
    }
    return shelf;
  }

  Future<void> _openMobilePreview(dynamic entry, String type) async {
    if (entry is! Map) return;
    await WatchLaterLauncher.open(
      context,
      item: WatchLaterItem(
        id: '${entry[type == 'vod' ? 'stream_id' : 'series_id'] ?? ''}',
        title: '${entry['name'] ?? ''}',
        imageUrl: '${entry[type == 'vod' ? 'stream_icon' : 'cover'] ?? ''}',
        type: type,
        accountKey: _currentAccount.accountKey,
        categoryId: '${entry['category_id'] ?? ''}',
        containerExtension: '${entry['container_extension'] ?? ''}',
        addedAt: DateTime.now(),
      ),
      api: ApiService(_currentAccount),
      state: widget.state,
    );
  }

  @override
  void initState() {
    super.initState();
    _allItems = [
      _DashboardItem(
        id: 'live',
        title: 'TV EN DIRECTO',
        subtitleBuilder: () =>
            '${widget.state.getAccountCache(_currentAccount, 'live_streams', allowExpired: true)?.length ?? 0} canales',
        icon: Icons.live_tv_rounded,
        refreshScope: 'live',
        builder: () => LiveTab(account: _currentAccount, state: widget.state),
      ),
      _DashboardItem(
        id: 'vod',
        title: 'CINE',
        subtitleBuilder: () =>
            '${widget.state.getAccountCache(_currentAccount, 'vod_streams', allowExpired: true)?.length ?? 0} peliculas',
        icon: Icons.movie_creation_outlined,
        refreshScope: 'vod',
        builder: () => VodTab(account: _currentAccount, state: widget.state),
      ),
      _DashboardItem(
        id: 'series',
        title: 'SERIES',
        subtitleBuilder: () =>
            '${widget.state.getAccountCache(_currentAccount, 'series', allowExpired: true)?.length ?? 0} series',
        icon: Icons.rocket_launch_outlined,
        refreshScope: 'series',
        builder: () => SeriesTab(account: _currentAccount, state: widget.state),
      ),
      _DashboardItem(
        id: 'downloads',
        title: 'DESCARGAS',
        subtitleBuilder: () => 'Ver sin internet',
        icon: Icons.download_for_offline_outlined,
        builder: () => OfflineDownloadsScreen(appState: widget.state),
      ),
      _DashboardItem(
        id: 'settings',
        title: 'SETTINGS',
        subtitleBuilder: () => 'Auto ${widget.state.autoRefreshLabel}',
        icon: Icons.settings_outlined,
        builder: () => SettingsScreen(state: widget.state),
      ),
    ];
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      ExpiryWarningController.showIfNeeded(context, _currentAccount);
    });

    widget.state.addListener(_handleAppStateChanged);
  }

  @override
  void dispose() {
    widget.state.removeListener(_handleAppStateChanged);
    super.dispose();
  }

  void _handleAppStateChanged() {
    if (mounted) setState(() {});
  }

  void _openItem(int index) {
    final now = DateTime.now();
    if (_lastNavigationAt != null &&
        now.difference(_lastNavigationAt!) <
            const Duration(milliseconds: 450)) {
      return;
    }
    final item = _items[index];
    if (item.id == 'downloads' && !DeviceMode.supportsOfflineDownloads) return;
    _lastNavigationAt = now;
    if (PlatformUi.isDesktop) {
      final target = _MobileSectionShell(
          state: widget.state, activeId: item.id, child: item.builder());
      Navigator.push(context, desktopSectionRoute<void>(context, target));
      return;
    }
    Navigator.push(
      context,
      mobileSectionRoute<void>(
          context,
          _MobileSectionShell(
            state: widget.state,
            activeId: item.id,
            child: item.builder(),
          )),
    );
  }

  void _handleDashboardHorizontalSwipe(DragEndDetails details) {
    if (DeviceMode.isTv(context)) return;
    final velocity = details.primaryVelocity ?? 0;
    // En Flutter una velocidad negativa significa que el dedo termino
    // moviendose de derecha a izquierda: desde Inicio se avanza a TV.
    if (velocity < -420) {
      final liveIndex = _items.indexWhere((item) => item.id == 'live');
      if (liveIndex >= 0) _openItem(liveIndex);
    }
  }

  bool _isRefreshingScope(String? scope) {
    if (scope == null) return false;
    return _refreshingScope == scope ||
        widget.state.isRefreshingContentScope(scope);
  }

  Future<void> _openContinueWatching(WatchedItem item) async {
    await ContinueWatchingLauncher.open(
      context,
      item: item,
      api: ApiService(_currentAccount),
      appState: widget.state,
    );
  }

  Future<void> _removeContinueWatching(WatchedItem item) async {
    await NativeContinueWatchingService.removeFromNative(item);
    await widget.state.removeFromHistory(item);
    if (!mounted) return;
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(
        const SnackBar(content: Text('Quitado de continuar viendo')),
      );
  }

  Future<void> _openWatchLater(WatchLaterItem item) async {
    await WatchLaterLauncher.open(
      context,
      item: item,
      api: ApiService(_currentAccount),
      state: widget.state,
    );
  }

  Future<void> _removeWatchLater(WatchLaterItem item) async {
    await widget.state.removeFromWatchLater(item);
    if (!mounted) return;
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(const SnackBar(content: Text('Quitado de Mi lista')));
  }

  Widget _buildWatchLaterStrip(
    List<WatchLaterItem> items, {
    required bool compact,
  }) {
    if (items.isEmpty) return const SizedBox.shrink();
    return Container(
      width: double.infinity,
      height: compact ? 132 : 104,
      padding: const EdgeInsets.fromLTRB(12, 10, 12, 10),
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(20),
        color: Colors.black.withValues(alpha: 0.42),
        border: Border.all(
          color: AppColors.accent.withValues(alpha: 0.55),
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Text(
            'Mi lista',
            style: TextStyle(
              color: Colors.white,
              fontSize: 14,
              fontWeight: FontWeight.w800,
            ),
          ),
          const SizedBox(height: 8),
          Expanded(
            child: ListView.separated(
              scrollDirection: Axis.horizontal,
              itemCount: items.length,
              separatorBuilder: (_, __) => const SizedBox(width: 10),
              itemBuilder: (_, index) {
                final item = items[index];
                return TopNavigationSurface(
                  key:
                      ValueKey('dashboard-watch-later-${item.type}-${item.id}'),
                  tooltip: 'Abrir ${item.title}',
                  onPressed: () => _openWatchLater(item),
                  onLongPress: () => _removeWatchLater(item),
                  builder: (context, focused) => Container(
                    width: compact ? 188 : 220,
                    padding: const EdgeInsets.all(7),
                    decoration: BoxDecoration(
                      color:
                          focused ? AppColors.accent : const Color(0xFF101827),
                      borderRadius: BorderRadius.circular(12),
                      border: Border.all(
                          color: focused ? Colors.white : Colors.white12,
                          width: focused ? 2.5 : 0.8),
                    ),
                    child: Row(
                      children: [
                        ClipRRect(
                          borderRadius: BorderRadius.circular(8),
                          child: SizedBox(
                            width: compact ? 44 : 48,
                            height: double.infinity,
                            child: CachedImage(
                              url: item.imageUrl,
                              fit: BoxFit.cover,
                            ),
                          ),
                        ),
                        const SizedBox(width: 8),
                        Expanded(
                          child: Text(
                            item.title,
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              color: focused ? AppColors.bg : Colors.white,
                              fontSize: 11.5,
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                        ),
                        Icon(
                          Icons.bookmark_rounded,
                          color: focused ? AppColors.bg : AppColors.accent,
                          size: 18,
                        ),
                      ],
                    ),
                  ),
                );
              },
            ),
          ),
        ],
      ),
    );
  }

  Future<void> _refreshContent(String scope) async {
    if (_refreshing) return;
    setState(() {
      _refreshing = true;
      _refreshingScope = scope;
    });

    try {
      final result = switch (scope) {
        'live' => await ContentRefreshService.refreshLive(
            account: _currentAccount,
            state: widget.state,
            manual: true,
            onProgress: (message) {
              if (!mounted) return;
              setState(() {});
            },
          ),
        'vod' => await ContentRefreshService.refreshVod(
            account: _currentAccount,
            state: widget.state,
            manual: true,
            onProgress: (message) {
              if (!mounted) return;
              setState(() {});
            },
          ),
        _ => await ContentRefreshService.refreshSeries(
            account: _currentAccount,
            state: widget.state,
            manual: true,
            onProgress: (message) {
              if (!mounted) return;
              setState(() {});
            },
          ),
      };
      final label = switch (scope) {
        'live' => '${result.liveStreams} canales',
        'vod' => '${result.vodStreams} peliculas',
        _ => '${result.series} series',
      };

      if (!mounted) return;
      ScaffoldMessenger.of(context)
        ..hideCurrentSnackBar()
        ..showSnackBar(
          SnackBar(content: Text('Contenido actualizado: $label')),
        );
    } catch (error) {
      if (!mounted) return;
      ScaffoldMessenger.of(context)
        ..hideCurrentSnackBar()
        ..showSnackBar(
          SnackBar(content: Text('No se pudo actualizar el contenido: $error')),
        );
    } finally {
      if (mounted) {
        setState(() {
          _refreshing = false;
          _refreshingScope = null;
        });
      }
    }
  }

  String _two(int n) => n.toString().padLeft(2, '0');

  String _formatDateTime(DateTime dt) {
    return '${_two(dt.day)}/${_two(dt.month)}/${dt.year} ${_two(dt.hour)}:${_two(dt.minute)}';
  }

  String _expiryLabel(Account account) {
    final expiry = account.expiresAt;
    if (expiry == null) return 'Sin fecha de caducidad reportada';

    final now = DateTime.now();
    if (expiry.isBefore(now)) {
      return 'Cuenta vencida: ${_formatDateTime(expiry)}';
    }

    final diff = expiry.difference(now);
    if (diff.inDays >= 1) {
      return 'Caduca el ${_formatDateTime(expiry)} (${diff.inDays} dias)';
    }
    if (diff.inHours >= 1) {
      return 'Caduca el ${_formatDateTime(expiry)} (${diff.inHours} horas)';
    }
    final minutes = diff.inMinutes.clamp(0, 59);
    return 'Caduca el ${_formatDateTime(expiry)} ($minutes min)';
  }

  String _accountMiniLabel(Account account) {
    return accountRemainingShort(account);
  }

  Color _accountMiniColor(Account account) {
    return accountRemainingColor(account);
  }

  Widget _buildAccountExpiryFooter({required bool compact}) {
    final account = _currentAccount;
    final expired = account.expiresAt != null &&
        account.expiresAt!.isBefore(DateTime.now());

    return Container(
      width: double.infinity,
      padding: EdgeInsets.all(compact ? 14 : 16),
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(18),
        color: Colors.black.withValues(alpha: 0.38),
        border: Border.all(
          color: expired
              ? AppColors.error.withValues(alpha: 0.85)
              : AppColors.accent.withValues(alpha: 0.68),
          width: 1.1,
        ),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Container(
            width: compact ? 38 : 42,
            height: compact ? 38 : 42,
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              color: expired
                  ? AppColors.error.withValues(alpha: 0.16)
                  : AppColors.accent.withValues(alpha: 0.14),
            ),
            child: Icon(
              expired ? Icons.error_outline : Icons.event_available_outlined,
              color: expired ? AppColors.error : AppColors.accent,
              size: compact ? 18 : 20,
            ),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'Estado de la cuenta',
                  style: TextStyle(
                    color: Colors.white,
                    fontSize: compact ? 13 : 14,
                    fontWeight: FontWeight.w800,
                  ),
                ),
                const SizedBox(height: 4),
                Text(
                  account.name,
                  style: TextStyle(
                    color: Colors.white.withValues(alpha: 0.82),
                    fontSize: compact ? 11.5 : 12.5,
                    fontWeight: FontWeight.w600,
                  ),
                ),
                const SizedBox(height: 6),
                Text(
                  widget.state.activeSessionMessage ?? _expiryLabel(account),
                  style: TextStyle(
                    color: expired ? AppColors.error : Colors.white70,
                    fontSize: compact ? 11.5 : 12,
                    fontWeight: FontWeight.w600,
                    height: 1.35,
                  ),
                ),
                const SizedBox(height: 5),
                Text(
                  lastUpdateShort(
                    widget.state.lastContentRefreshForActiveAccount,
                  ),
                  style: TextStyle(
                    color: AppColors.textSecondary,
                    fontSize: compact ? 10.8 : 11.5,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    if (PlatformUi.isDesktop) {
      final recents = [
        ...widget.state.recentByType('vod'),
        ...widget.state.recentByType('series'),
      ]..sort((a, b) => b.watchedAt.compareTo(a.watchedAt));
      return DesktopShell(
        account: _currentAccount,
        onEditProfile: _editProfile,
        activeId: 'home',
        onNavigate: (id) {
          final index = _items.indexWhere((item) => item.id == id);
          if (index >= 0) _openItem(index);
        },
        child: DesktopDashboard(
          account: _currentAccount,
          sections: [
            for (var index = 0; index < 3; index++)
              DesktopDashboardSection(
                id: _items[index].id,
                title: const ['TV en directo', 'Películas', 'Series'][index],
                subtitle: _items[index].subtitle,
                icon: _items[index].icon,
                onOpen: () => _openItem(index),
                refreshing: _isRefreshingScope(_items[index].refreshScope),
                onRefresh: _isRefreshingScope(_items[index].refreshScope)
                    ? null
                    : () => _refreshContent(_items[index].refreshScope!),
              )
          ],
          recents: recents,
          watchLater: widget.state.watchLaterFor(_currentAccount),
          onContinue: _openContinueWatching,
          onRemoveContinue: _removeContinueWatching,
          onWatchLater: _openWatchLater,
          onRemoveWatchLater: _removeWatchLater,
          onSettings: () => _openItem(4),
          onEditProfile: _editProfile,
          updateLabel:
              lastUpdateShort(widget.state.lastContentRefreshForActiveAccount),
        ),
      );
    }
    if (MobileUi.isActive(context)) {
      final recents = [
        ...widget.state.recentByType('vod'),
        ...widget.state.recentByType('series'),
      ]..sort((a, b) => b.watchedAt.compareTo(a.watchedAt));
      return MobileDashboard(
        account: _currentAccount,
        sections: [
          for (var index = 0; index < 3; index++)
            MobileHomeSection(
              id: _items[index].id,
              title: const ['TV en directo', 'Películas', 'Series'][index],
              subtitle:
                  _items[index].subtitle.replaceAll('peliculas', 'películas'),
              icon: _items[index].icon,
              onOpen: () => _openItem(index),
              refreshing: _isRefreshingScope(_items[index].refreshScope),
              onRefresh: _isRefreshingScope(_items[index].refreshScope)
                  ? null
                  : () => _refreshContent(_items[index].refreshScope!),
            ),
        ],
        recents: recents,
        onHorizontalDragEnd: _handleDashboardHorizontalSwipe,
        movies: _mobileShelf('vod'),
        series: _mobileShelf('series'),
        movieFavoriteIds: widget.state.favoritesFor(_currentAccount, 'vod'),
        seriesFavoriteIds: widget.state.favoritesFor(_currentAccount, 'series'),
        onOpenMovie: (item) => _openMobilePreview(item, 'vod'),
        onOpenSeries: (item) => _openMobilePreview(item, 'series'),
        onFavoriteMovie: (item) => widget.state
            .toggleFavorite(_currentAccount, 'vod', '${item['stream_id']}'),
        onFavoriteSeries: (item) => widget.state
            .toggleFavorite(_currentAccount, 'series', '${item['series_id']}'),
        watchLater: widget.state.watchLaterFor(_currentAccount),
        onNavigate: (id) {
          final index = _items.indexWhere((item) => item.id == id);
          if (index >= 0) _openItem(index);
        },
        onContinue: _openContinueWatching,
        onRemoveContinue: _removeContinueWatching,
        onWatchLater: _openWatchLater,
        onRemoveWatchLater: _removeWatchLater,
        onEditProfile: _editProfile,
        updateLabel:
            lastUpdateShort(widget.state.lastContentRefreshForActiveAccount),
        sessionMessage: widget.state.activeSessionMessage,
      );
    }
    final size = MediaQuery.of(context).size;
    final isWide = size.width >= 900;
    final isPortrait = size.height > size.width;
    final isTv = widget.state.uiMode == 'tv' ||
        (widget.state.uiMode == 'auto' && DeviceMode.isTv(context));

    final recents = [
      ...widget.state.recentByType('vod'),
      ...widget.state.recentByType('series'),
    ]..sort((a, b) => b.watchedAt.compareTo(a.watchedAt));
    final watchLater = widget.state.watchLaterFor(_currentAccount);

    if (!isWide || isPortrait) {
      return Scaffold(
        backgroundColor: AppColors.bg,
        body: Container(
          color: AppColors.bg,
          child: SafeArea(
            child: GestureDetector(
              behavior: HitTestBehavior.translucent,
              onHorizontalDragEnd: _handleDashboardHorizontalSwipe,
              child: SingleChildScrollView(
                padding: const EdgeInsets.all(12),
                child: Column(
                  children: [
                    _buildTopBarCompact(),
                    const SizedBox(height: 10),
                    ...List.generate(_items.length, (i) {
                      final item = _items[i];
                      return Padding(
                        padding: const EdgeInsets.only(bottom: 10),
                        child: GestureDetector(
                          onTap: () => _openItem(i),
                          child: Container(
                            height: 68,
                            decoration: BoxDecoration(
                              borderRadius: BorderRadius.circular(16),
                              color: Colors.black.withValues(alpha: 0.42),
                              border: Border.all(
                                color: AppColors.accent,
                                width: 1.2,
                              ),
                              boxShadow: [
                                BoxShadow(
                                  color:
                                      AppColors.accent.withValues(alpha: 0.18),
                                  blurRadius: 14,
                                ),
                              ],
                            ),
                            child: Row(
                              children: [
                                const SizedBox(width: 14),
                                Icon(
                                  item.icon,
                                  color: AppColors.accent,
                                  size: 20,
                                ),
                                const SizedBox(width: 12),
                                Expanded(
                                  child: Column(
                                    mainAxisSize: MainAxisSize.min,
                                    crossAxisAlignment:
                                        CrossAxisAlignment.start,
                                    children: [
                                      Text(
                                        item.title,
                                        style: const TextStyle(
                                          color: Colors.white,
                                          fontSize: 16,
                                          fontWeight: FontWeight.w700,
                                        ),
                                      ),
                                      const SizedBox(height: 4),
                                      Text(
                                        item.subtitle,
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                        style: const TextStyle(
                                          color: Colors.white70,
                                          fontSize: 11,
                                          fontWeight: FontWeight.w600,
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                                if (item.refreshScope != null) ...[
                                  _DashboardRefreshIcon(
                                    refreshing: _isRefreshingScope(
                                      item.refreshScope,
                                    ),
                                    longPressOnly: isTv,
                                    onTap: _isRefreshingScope(item.refreshScope)
                                        ? null
                                        : () => _refreshContent(
                                              item.refreshScope!,
                                            ),
                                  ),
                                  const SizedBox(width: 8),
                                ],
                                const SizedBox(width: 12),
                              ],
                            ),
                          ),
                        ),
                      );
                    }),
                    if (recents.isNotEmpty) ...[
                      const SizedBox(height: 10),
                      Container(
                        width: double.infinity,
                        padding: const EdgeInsets.all(16),
                        decoration: BoxDecoration(
                          borderRadius: BorderRadius.circular(22),
                          color: Colors.black.withValues(alpha: 0.42),
                          border: Border.all(
                            color: AppColors.accent.withValues(alpha: 0.65),
                            width: 1.1,
                          ),
                        ),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            const Text(
                              'Continuar viendo',
                              style: TextStyle(
                                color: Colors.white,
                                fontSize: 16,
                                fontWeight: FontWeight.w700,
                              ),
                            ),
                            const SizedBox(height: 12),
                            ...recents.take(4).map((item) {
                              return Padding(
                                padding: const EdgeInsets.only(bottom: 10),
                                child: GestureDetector(
                                  onTap: () => _openContinueWatching(item),
                                  onLongPress: () =>
                                      _removeContinueWatching(item),
                                  child: Row(
                                    children: [
                                      ClipRRect(
                                        borderRadius: BorderRadius.circular(10),
                                        child: SizedBox(
                                          width: 70,
                                          height: 52,
                                          child: item.imageUrl.trim().isNotEmpty
                                              ? CachedImage(
                                                  url: item.imageUrl,
                                                  fit: BoxFit.cover,
                                                )
                                              : Container(
                                                  color: const Color(
                                                    0xFF0E162A,
                                                  ),
                                                ),
                                        ),
                                      ),
                                      const SizedBox(width: 10),
                                      Expanded(
                                        child: Column(
                                          crossAxisAlignment:
                                              CrossAxisAlignment.start,
                                          children: [
                                            Text(
                                              item.title,
                                              maxLines: 2,
                                              overflow: TextOverflow.ellipsis,
                                              style: const TextStyle(
                                                color: Colors.white,
                                                fontSize: 13,
                                              ),
                                            ),
                                            const SizedBox(height: 6),
                                            ClipRRect(
                                              borderRadius:
                                                  BorderRadius.circular(3),
                                              child: LinearProgressIndicator(
                                                value: item.progress,
                                                minHeight: 4,
                                                backgroundColor: Colors.white24,
                                                valueColor:
                                                    const AlwaysStoppedAnimation(
                                                  AppColors.accent,
                                                ),
                                              ),
                                            ),
                                          ],
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                              );
                            }),
                          ],
                        ),
                      ),
                    ],
                    if (watchLater.isNotEmpty) ...[
                      const SizedBox(height: 10),
                      _buildWatchLaterStrip(watchLater, compact: true),
                    ],
                    const SizedBox(height: 14),
                    _buildAccountExpiryFooter(compact: true),
                  ],
                ),
              ),
            ),
          ),
        ),
      );
    }

    return Scaffold(
      backgroundColor: AppColors.bg,
      body: Container(
        color: AppColors.bg,
        child: SafeArea(
          child: Row(
            children: [
              Expanded(
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(20, 12, 20, 12),
                  child: Column(
                    children: [
                      _buildTopBarWide(),
                      const SizedBox(height: 12),
                      Expanded(
                        child: Row(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Expanded(
                              flex: 6,
                              child: Column(
                                children: List.generate(_items.length, (i) {
                                  final item = _items[i];
                                  return Expanded(
                                    child: Padding(
                                      padding: EdgeInsets.only(
                                        bottom: i == _items.length - 1 ? 0 : 14,
                                      ),
                                      child: GestureDetector(
                                        onTap: () => _openItem(i),
                                        child: Container(
                                          decoration: BoxDecoration(
                                            borderRadius: BorderRadius.circular(
                                              22,
                                            ),
                                            color: Colors.black.withValues(
                                              alpha: 0.42,
                                            ),
                                            border: Border.all(
                                              color: AppColors.accent,
                                              width: 1.2,
                                            ),
                                            boxShadow: [
                                              BoxShadow(
                                                color: AppColors.accent
                                                    .withValues(alpha: 0.18),
                                                blurRadius: 14,
                                              ),
                                            ],
                                          ),
                                          child: Row(
                                            children: [
                                              const SizedBox(width: 24),
                                              Expanded(
                                                child: Column(
                                                  mainAxisSize:
                                                      MainAxisSize.min,
                                                  crossAxisAlignment:
                                                      CrossAxisAlignment.start,
                                                  children: [
                                                    Text(
                                                      item.title,
                                                      style: const TextStyle(
                                                        color: Colors.white,
                                                        fontSize: 26,
                                                        fontWeight:
                                                            FontWeight.w700,
                                                      ),
                                                    ),
                                                    const SizedBox(height: 4),
                                                    Text(
                                                      item.subtitle,
                                                      maxLines: 1,
                                                      overflow:
                                                          TextOverflow.ellipsis,
                                                      style: const TextStyle(
                                                        color: Colors.white70,
                                                        fontSize: 13,
                                                        fontWeight:
                                                            FontWeight.w600,
                                                      ),
                                                    ),
                                                  ],
                                                ),
                                              ),
                                              Container(
                                                width: 48,
                                                height: 48,
                                                margin: const EdgeInsets.only(
                                                  right: 24,
                                                ),
                                                decoration: BoxDecoration(
                                                  shape: BoxShape.circle,
                                                  color: Colors.black
                                                      .withValues(alpha: 0.35),
                                                  border: Border.all(
                                                    color: AppColors.accent,
                                                    width: 1.6,
                                                  ),
                                                ),
                                                child: Icon(
                                                  item.icon,
                                                  color: AppColors.accent,
                                                  size: 23,
                                                ),
                                              ),
                                              if (item.refreshScope !=
                                                  null) ...[
                                                const SizedBox(width: 14),
                                                Padding(
                                                  padding:
                                                      const EdgeInsets.only(
                                                    right: 20,
                                                  ),
                                                  child: _DashboardRefreshIcon(
                                                    refreshing:
                                                        _isRefreshingScope(
                                                      item.refreshScope,
                                                    ),
                                                    longPressOnly: isTv,
                                                    onTap: _isRefreshingScope(
                                                      item.refreshScope,
                                                    )
                                                        ? null
                                                        : () => _refreshContent(
                                                              item.refreshScope!,
                                                            ),
                                                  ),
                                                ),
                                              ],
                                            ],
                                          ),
                                        ),
                                      ),
                                    ),
                                  );
                                }),
                              ),
                            ),
                            const SizedBox(width: 18),
                            Expanded(
                              flex: 4,
                              child: Container(
                                decoration: BoxDecoration(
                                  borderRadius: BorderRadius.circular(24),
                                  color: Colors.black.withValues(alpha: 0.42),
                                  border: Border.all(
                                    color:
                                        AppColors.accent.withValues(alpha: 0.8),
                                    width: 1.2,
                                  ),
                                ),
                                child: recents.isEmpty
                                    ? const Center(
                                        child: Text(
                                          'Sin contenido reciente',
                                          style: TextStyle(
                                            color: Colors.white60,
                                          ),
                                        ),
                                      )
                                    : Padding(
                                        padding: const EdgeInsets.all(16),
                                        child: ListView(
                                          children: recents.take(6).map((item) {
                                            return Padding(
                                              padding: const EdgeInsets.only(
                                                bottom: 12,
                                              ),
                                              child: GestureDetector(
                                                onTap: () =>
                                                    _openContinueWatching(item),
                                                onLongPress: () =>
                                                    _removeContinueWatching(
                                                  item,
                                                ),
                                                child: Row(
                                                  children: [
                                                    ClipRRect(
                                                      borderRadius:
                                                          BorderRadius.circular(
                                                        10,
                                                      ),
                                                      child: SizedBox(
                                                        width: 76,
                                                        height: 56,
                                                        child: item.imageUrl
                                                                .trim()
                                                                .isNotEmpty
                                                            ? CachedImage(
                                                                url: item
                                                                    .imageUrl,
                                                                fit: BoxFit
                                                                    .cover,
                                                              )
                                                            : Container(
                                                                color:
                                                                    const Color(
                                                                  0xFF0E162A,
                                                                ),
                                                              ),
                                                      ),
                                                    ),
                                                    const SizedBox(width: 10),
                                                    Expanded(
                                                      child: Column(
                                                        crossAxisAlignment:
                                                            CrossAxisAlignment
                                                                .start,
                                                        children: [
                                                          Text(
                                                            item.title,
                                                            maxLines: 2,
                                                            overflow:
                                                                TextOverflow
                                                                    .ellipsis,
                                                            style:
                                                                const TextStyle(
                                                              color:
                                                                  Colors.white,
                                                              fontSize: 13,
                                                            ),
                                                          ),
                                                          const SizedBox(
                                                            height: 6,
                                                          ),
                                                          ClipRRect(
                                                            borderRadius:
                                                                BorderRadius
                                                                    .circular(
                                                              3,
                                                            ),
                                                            child:
                                                                LinearProgressIndicator(
                                                              value:
                                                                  item.progress,
                                                              minHeight: 4,
                                                              backgroundColor:
                                                                  Colors
                                                                      .white24,
                                                              valueColor:
                                                                  const AlwaysStoppedAnimation(
                                                                AppColors
                                                                    .accent,
                                                              ),
                                                            ),
                                                          ),
                                                        ],
                                                      ),
                                                    ),
                                                  ],
                                                ),
                                              ),
                                            );
                                          }).toList(),
                                        ),
                                      ),
                              ),
                            ),
                          ],
                        ),
                      ),
                      if (watchLater.isNotEmpty) ...[
                        const SizedBox(height: 12),
                        _buildWatchLaterStrip(watchLater, compact: false),
                      ],
                      const SizedBox(height: 12),
                      _buildAccountExpiryFooter(compact: false),
                    ],
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildTopBarCompact() {
    return Row(
      children: [
        Expanded(
          child: Row(
            children: [
              Flexible(
                child: FittedBox(
                  fit: BoxFit.scaleDown,
                  alignment: Alignment.centerLeft,
                  child: Row(
                    children: const [
                      AppLogo(size: 30),
                      SizedBox(width: 6),
                      Text(
                        'NEXO',
                        style: TextStyle(
                          color: Colors.white,
                          fontSize: 26,
                          fontWeight: FontWeight.w900,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ],
          ),
        ),
        const SizedBox(width: 8),
        Column(
          crossAxisAlignment: CrossAxisAlignment.end,
          children: [
            const _DashboardClock(
              style: TextStyle(
                color: Colors.white,
                fontSize: 14,
                fontWeight: FontWeight.w700,
              ),
            ),
            const SizedBox(height: 5),
            TopNavigationSurface(
              tooltip: 'Editar perfil · ${_accountMiniLabel(_currentAccount)}',
              onPressed: _editProfile,
              builder: (context, focused) => Container(
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 5),
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(999),
                  color: focused
                      ? AppColors.accent
                      : _accountMiniColor(
                          _currentAccount,
                        ).withValues(alpha: 0.12),
                  border: Border.all(
                    color: focused
                        ? Colors.white
                        : _accountMiniColor(
                            _currentAccount,
                          ).withValues(alpha: 0.72),
                    width: focused ? 2.5 : 0.8,
                  ),
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    AccountAvatar(account: _currentAccount, size: 28),
                    const SizedBox(width: 4),
                    AccountExpiryBadge(account: _currentAccount, compact: true),
                  ],
                ),
              ),
            ),
          ],
        ),
      ],
    );
  }

  Widget _buildTopBarWide() {
    return Row(
      children: [
        const Row(
          children: [
            AppLogo(size: 36),
            SizedBox(width: 8),
            Text(
              'NEXO',
              style: TextStyle(
                color: Colors.white,
                fontSize: 30,
                fontWeight: FontWeight.w900,
                letterSpacing: 1.4,
              ),
            ),
          ],
        ),
        const Spacer(),
        Column(
          crossAxisAlignment: CrossAxisAlignment.end,
          children: [
            const _DashboardClock(
              style: TextStyle(
                color: Colors.white,
                fontSize: 18,
                fontWeight: FontWeight.w700,
              ),
            ),
            const SizedBox(height: 6),
            TextButton.icon(
                onPressed: _editProfile,
                icon: AccountAvatar(account: _currentAccount, size: 28),
                label: AccountExpiryBadge(
                    account: _currentAccount, compact: true)),
          ],
        ),
      ],
    );
  }
}

// Reloj del top bar aislado en su propio widget: solo este texto se
// reconstruye cada segundo en lugar de todo el dashboard (grillas, tabs
// activos, etc.), lo que evitaba un hitch por segundo en TVs de gama baja.
class _DashboardClock extends StatefulWidget {
  final TextStyle style;

  const _DashboardClock({required this.style});

  @override
  State<_DashboardClock> createState() => _DashboardClockState();
}

class _DashboardClockState extends State<_DashboardClock> {
  Timer? _timer;
  late String _label = _formatNow();

  static String _formatNow() {
    final now = TimeOfDay.now();
    final hour12 = now.hourOfPeriod == 0 ? 12 : now.hourOfPeriod;
    final minute = now.minute.toString().padLeft(2, '0');
    final period = now.period == DayPeriod.am ? 'AM' : 'PM';
    return '$hour12:$minute $period';
  }

  @override
  void initState() {
    super.initState();
    _timer = Timer.periodic(const Duration(seconds: 1), (_) {
      final next = _formatNow();
      if (mounted && next != _label) setState(() => _label = next);
    });
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return RepaintBoundary(child: Text(_label, style: widget.style));
  }
}

class _DashboardItem {
  final String id;
  final String title;
  final String Function() subtitleBuilder;
  final IconData icon;
  final Widget Function() builder;
  final String? refreshScope;

  _DashboardItem({
    required this.id,
    required this.title,
    required this.subtitleBuilder,
    required this.icon,
    required this.builder,
    this.refreshScope,
  });

  String get subtitle => subtitleBuilder();
}

class _DashboardRefreshIcon extends StatelessWidget {
  final bool refreshing;
  final bool longPressOnly;
  final VoidCallback? onTap;

  const _DashboardRefreshIcon({
    required this.refreshing,
    this.longPressOnly = false,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: longPressOnly ? null : onTap,
      onLongPress: longPressOnly ? onTap : null,
      child: Container(
        width: 36,
        height: 36,
        decoration: BoxDecoration(
          color: Colors.black.withValues(alpha: 0.34),
          shape: BoxShape.circle,
          border: Border.all(
            color: AppColors.accent.withValues(alpha: 0.72),
            width: 1.2,
          ),
        ),
        child: Icon(
          refreshing ? Icons.sync_rounded : Icons.refresh_rounded,
          color: AppColors.accent,
          size: 18,
        ),
      ),
    );
  }
}

class _MobileSectionShell extends StatelessWidget {
  static const _swipeOrder = <String>[
    'home',
    'live',
    'vod',
    'series',
    'settings',
  ];

  final AppState state;
  final String activeId;
  final Widget child;

  const _MobileSectionShell({
    required this.state,
    required this.activeId,
    required this.child,
  });

  Account? get _account => state.activeAccount;

  Widget _target(String id, Account account) {
    return switch (id) {
      'live' => LiveTab(account: account, state: state),
      'vod' => VodTab(account: account, state: state),
      'series' => SeriesTab(account: account, state: state),
      'downloads' => OfflineDownloadsScreen(appState: state),
      'settings' => SettingsScreen(state: state),
      _ => DashboardScreen(account: account, state: state),
    };
  }

  void _open(BuildContext context, String id) {
    if (id == 'downloads' && !DeviceMode.supportsOfflineDownloads) return;
    final account = _account;
    if (account == null) return;

    if (id == 'home') {
      Navigator.popUntil(context, (route) => route.isFirst);
      return;
    }

    if (PlatformUi.isDesktop) {
      Navigator.pushReplacement(
          context,
          desktopSectionRoute<void>(
              context,
              _MobileSectionShell(
                  state: state, activeId: id, child: _target(id, account))));
      return;
    }

    Navigator.pushReplacement(
      context,
      mobileSectionRoute<void>(
          context,
          _MobileSectionShell(
            state: state,
            activeId: id,
            child: _target(id, account),
          )),
    );
  }

  void _handleHorizontalSwipe(BuildContext context, DragEndDetails details) {
    if (DeviceMode.isTv(context)) return;
    final velocity = details.primaryVelocity ?? 0;
    if (velocity.abs() < 420) return;

    final current = _swipeOrder.indexOf(activeId);
    if (current < 0) return;
    final target = velocity < 0 ? current + 1 : current - 1;
    if (target < 0 || target >= _swipeOrder.length) return;
    _open(context, _swipeOrder[target]);
  }

  @override
  Widget build(BuildContext context) {
    final account = _account;
    if (account == null) return child;
    if (PlatformUi.isDesktop) {
      return DesktopShell(
          account: account,
          onEditProfile: () =>
              editAccountProfile(context, state, account: account),
          activeId: activeId,
          onNavigate: (id) => _open(context, id),
          child: child);
    }
    if (MobileUi.isActive(context)) {
      return Scaffold(
        key: const ValueKey('mobile-section-shell'),
        backgroundColor: AppColors.bg,
        body: GestureDetector(
          behavior: HitTestBehavior.translucent,
          onHorizontalDragEnd: (details) =>
              _handleHorizontalSwipe(context, details),
          child: child,
        ),
        bottomNavigationBar: MobileNavigationBar(
          activeId: activeId,
          onNavigate: (id) {
            if (id != activeId) _open(context, id);
          },
          onMore: () => showMobileNavigationMenu(
            context,
            onDownloads: () => _open(context, 'downloads'),
            onSettings: () => _open(context, 'settings'),
            onProfile: () =>
                editAccountProfile(context, state, account: account),
          ),
        ),
      );
    }
    return GestureDetector(
      behavior: HitTestBehavior.translucent,
      onHorizontalDragEnd: (details) =>
          _handleHorizontalSwipe(context, details),
      child: Stack(
        children: [
          Padding(
            padding: EdgeInsets.only(
              bottom: MediaQuery.of(context).padding.bottom + 70,
            ),
            child: child,
          ),
          Positioned(
            left: 0,
            right: 0,
            bottom: MediaQuery.of(context).padding.bottom + 8,
            child: Center(
              child: Container(
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 7),
                decoration: BoxDecoration(
                  color: Colors.black.withValues(alpha: 0.68),
                  borderRadius: BorderRadius.circular(999),
                  border: Border.all(
                    color: AppColors.border.withValues(alpha: 0.75),
                    width: 0.8,
                  ),
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    _MobileNavButton(
                      icon: Icons.home_rounded,
                      label: 'Inicio',
                      active: activeId == 'home',
                      onTap: () => _open(context, 'home'),
                    ),
                    _MobileNavButton(
                      icon: Icons.live_tv_rounded,
                      label: 'TV en directo',
                      active: activeId == 'live',
                      onTap: () => _open(context, 'live'),
                    ),
                    _MobileNavButton(
                      icon: Icons.movie_rounded,
                      label: 'Películas',
                      active: activeId == 'vod',
                      onTap: () => _open(context, 'vod'),
                    ),
                    _MobileNavButton(
                      icon: Icons.video_library_rounded,
                      label: 'Series',
                      active: activeId == 'series',
                      onTap: () => _open(context, 'series'),
                    ),
                    if (DeviceMode.supportsOfflineDownloads)
                      _MobileNavButton(
                        icon: Icons.download_for_offline_rounded,
                        label: 'Descargas',
                        active: activeId == 'downloads',
                        onTap: () => _open(context, 'downloads'),
                      ),
                    _MobileNavButton(
                      icon: Icons.settings_rounded,
                      label: 'Ajustes',
                      active: activeId == 'settings',
                      onTap: () => _open(context, 'settings'),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _MobileNavButton extends StatelessWidget {
  final IconData icon;
  final bool active;
  final String label;
  final VoidCallback onTap;

  const _MobileNavButton({
    required this.icon,
    required this.label,
    required this.active,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return Semantics(
        button: true,
        label: label,
        selected: active,
        child: Tooltip(
            message: label,
            child: GestureDetector(
              behavior: HitTestBehavior.opaque,
              onTap: onTap,
              child: AnimatedContainer(
                duration: const Duration(milliseconds: 120),
                width: 44,
                height: 44,
                margin: const EdgeInsets.symmetric(horizontal: 2),
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  color: active ? AppColors.accent : Colors.transparent,
                  border: Border.all(
                    color: active ? Colors.white : Colors.transparent,
                    width: active ? 1.2 : 0,
                  ),
                ),
                child: Icon(
                  icon,
                  color: active ? Colors.black : AppColors.textSecondary,
                  size: 19,
                ),
              ),
            )));
  }
}
