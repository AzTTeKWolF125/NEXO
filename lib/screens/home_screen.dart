import 'dart:async';
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import '../config/device_mode.dart';
import '../models/models.dart';
import '../services/api_service.dart';
import '../services/app_cache_service.dart';
import '../services/content_refresh_service.dart';
import '../services/continue_watching_launcher.dart';
import '../services/native_continue_watching_service.dart';
import '../services/watch_later_launcher.dart';
import '../state/app_state.dart';
import '../theme/app_theme.dart';
import '../widgets/common.dart';
import '../widgets/account_profile.dart';
import '../widgets/account_editor.dart';
import '../widgets/tv_controls.dart';
import '../widgets/tv_focus_card.dart';
import '../widgets/tv_motion.dart';
import '../widgets/mobile_chrome.dart';
import 'dashboard_screen.dart';
import 'live_tab.dart';
import 'offline_downloads_screen.dart';
import 'vod_tab.dart';
import 'series_tab.dart';
import 'settings_screen.dart';
import 'account_selection_screen.dart';
import 'login_screen.dart';
import 'local_files_screen.dart';

class HomeScreen extends StatelessWidget {
  const HomeScreen({super.key});

  @override
  Widget build(BuildContext context) {
    return Consumer<AppState>(
      builder: (context, state, _) {
        if (state.activeAccount == null) {
          if (state.accounts.isNotEmpty) return const AccountSelectionScreen();
          return const LoginScreen();
        }
        if (state.activeAccount!.isLocal) {
          return LocalFilesScreen(appState: state);
        }
        if (MobileUi.isActive(context)) {
          return DashboardScreen(account: state.activeAccount!, state: state);
        }
        return _HomeContent(state: state);
      },
    );
  }
}

class _HomeContent extends StatefulWidget {
  final AppState state;
  const _HomeContent({required this.state});

  @override
  State<_HomeContent> createState() => _HomeContentState();
}

class _HomeContentState extends State<_HomeContent> {
  final _cards = <_CardDef>[];
  bool _refreshing = false;
  bool _clearingCache = false;
  bool _continueExpanded = true;
  bool _watchLaterExpanded = true;
  String? _refreshingScope;
  DateTime? _lastNavigationAt;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      final account = widget.state.activeAccount;
      if (account != null) {
        ExpiryWarningController.showIfNeeded(context, account);
      }
    });
  }

  void _push(Widget screen, {String activeId = 'home'}) {
    final now = DateTime.now();
    if (_lastNavigationAt != null &&
        now.difference(_lastNavigationAt!) <
            const Duration(milliseconds: 450)) {
      return;
    }
    _lastNavigationAt = now;
    final target = DeviceMode.isTv(context)
        ? _TvSectionShell(
            state: widget.state,
            activeId: activeId,
            child: screen,
          )
        : screen;
    Navigator.push(
      context,
      PageRouteBuilder<void>(
        transitionDuration: Duration.zero,
        reverseTransitionDuration: Duration.zero,
        pageBuilder: (_, __, ___) => target,
      ),
    );
  }

  void _openContentSection({
    required String scope,
    required Widget screen,
    required String activeId,
  }) {
    // Refresh ownership is deduplicated by the service. Navigation stays
    // available immediately, showing cached data or the section skeleton.
    _push(screen, activeId: activeId);
  }

  Future<void> _openContinueWatchingItem(
    WatchedItem item,
    AppState state,
    Account account,
  ) async {
    await ContinueWatchingLauncher.open(
      context,
      item: item,
      api: ApiService(account),
      appState: state,
    );
  }

  Future<void> _openWatchLaterItem(
    WatchLaterItem item,
    AppState state,
    Account account,
  ) async {
    await WatchLaterLauncher.open(
      context,
      item: item,
      api: ApiService(account),
      state: state,
    );
  }

  Future<void> _removeWatchLaterItem(
    WatchLaterItem item,
    AppState state,
  ) async {
    await state.removeFromWatchLater(item);
    if (mounted) _showSnack('Quitado de Mi lista');
  }

  Future<void> _refreshContentScope(String scope) async {
    if (_refreshing || widget.state.activeAccount == null) return;
    final account = widget.state.activeAccount!;
    setState(() {
      _refreshing = true;
      _refreshingScope = scope;
    });

    try {
      final result = switch (scope) {
        'live' => await ContentRefreshService.refreshLive(
            account: account,
            state: widget.state,
            manual: true,
            onProgress: (message) {
              if (!mounted) return;
              setState(() {});
            },
          ),
        'vod' => await ContentRefreshService.refreshVod(
            account: account,
            state: widget.state,
            manual: true,
            onProgress: (message) {
              if (!mounted) return;
              setState(() {});
            },
          ),
        _ => await ContentRefreshService.refreshSeries(
            account: account,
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
      _showSnack('Contenido actualizado: $label');
    } catch (error) {
      _showSnack('No se pudo actualizar el contenido: $error');
    } finally {
      if (mounted) {
        setState(() {
          _refreshing = false;
          _refreshingScope = null;
        });
      }
    }
  }

  Future<void> _clearAppCache() async {
    if (_clearingCache) return;
    setState(() => _clearingCache = true);

    try {
      final result = await AppCacheService.clearAppCache();
      await widget.state.markCacheCleaned();
      if (!mounted) return;

      final failureNote =
          result.failedEntries > 0 ? ' Algunos archivos estaban en uso.' : '';
      _showSnack(
        'Cache limpiado: ${result.freedLabel} en ${result.deletedFiles} archivos.$failureNote',
      );
    } catch (_) {
      _showSnack('No se pudo limpiar el cache de la app');
    } finally {
      if (mounted) setState(() => _clearingCache = false);
    }
  }

  void _showSnack(String message) {
    if (!mounted) return;
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(message)));
  }

  Future<void> _showDashboardContinueActions(
    WatchedItem item,
    AppState state,
    Account account,
  ) async {
    final type = item.type == 'series' ? 'series' : 'vod';
    final favoriteId =
        item.type == 'series' ? (item.parentId ?? item.id) : item.id;
    final favoriteLabel = item.type == 'series' ? 'serie' : 'pelicula';

    final action = await showModalBottomSheet<String>(
      context: context,
      backgroundColor: AppColors.surface,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(22)),
      ),
      builder: (sheetContext) {
        return SafeArea(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(16, 14, 16, 18),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Container(
                  width: 42,
                  height: 4,
                  decoration: BoxDecoration(
                    color: AppColors.border,
                    borderRadius: BorderRadius.circular(4),
                  ),
                ),
                const SizedBox(height: 14),
                ListTile(
                  leading: const Icon(
                    Icons.favorite_border_rounded,
                    color: AppColors.accent,
                  ),
                  title: Text(
                    'Agregar $favoriteLabel a favoritos',
                    style: const TextStyle(color: AppColors.textPrimary),
                  ),
                  onTap: () => Navigator.pop(sheetContext, 'favorite'),
                ),
                ListTile(
                  leading: const Icon(
                    Icons.playlist_remove_rounded,
                    color: AppColors.warning,
                  ),
                  title: const Text(
                    'Quitar de continuar viendo',
                    style: TextStyle(color: AppColors.textPrimary),
                  ),
                  onTap: () => Navigator.pop(sheetContext, 'remove'),
                ),
              ],
            ),
          ),
        );
      },
    );

    if (!mounted || action == null) return;

    if (action == 'remove') {
      await NativeContinueWatchingService.removeFromNative(item);
      await state.removeFromHistory(item);
      if (!mounted) return;
      _showSnack('Quitado de continuar viendo');
      return;
    }

    if (action == 'favorite' && favoriteId.isNotEmpty) {
      final wasFavorite =
          state.favoritesFor(account, type).contains(favoriteId);
      await state.toggleFavorite(account, type, favoriteId);
      if (!mounted) return;
      _showSnack(
        wasFavorite ? 'Eliminado de favoritos' : 'Agregado a favoritos',
      );
    }
  }

  String _two(int value) => value.toString().padLeft(2, '0');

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
    return 'Caduca el ${_formatDateTime(expiry)} (${diff.inMinutes.clamp(0, 59)} min)';
  }

  Widget _buildAccountExpirySection(
    Account account,
    bool isWide,
    bool isTv, {
    double? topPadding,
  }) {
    final expired = account.expiresAt != null &&
        account.expiresAt!.isBefore(DateTime.now());

    return SliverToBoxAdapter(
      child: Padding(
        padding: EdgeInsets.fromLTRB(
          isWide ? 28 : 20,
          topPadding ?? 26,
          isWide ? 28 : 20,
          0,
        ),
        child: Container(
          padding: EdgeInsets.all(isTv ? 18 : 16),
          decoration: BoxDecoration(
            color: AppColors.card,
            borderRadius: BorderRadius.circular(20),
            border: Border.all(
              color: expired
                  ? AppColors.error.withValues(alpha: 0.78)
                  : AppColors.accent.withValues(alpha: 0.68),
              width: 1.0,
            ),
          ),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Container(
                width: isTv ? 44 : 40,
                height: isTv ? 44 : 40,
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  color: expired
                      ? AppColors.error.withValues(alpha: 0.16)
                      : AppColors.accentBg,
                ),
                child: Icon(
                  expired
                      ? Icons.error_outline_rounded
                      : Icons.event_available_rounded,
                  color: expired ? AppColors.error : AppColors.accent,
                  size: isTv ? 22 : 20,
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
                        color: AppColors.textPrimary,
                        fontSize: isTv ? 15 : 14,
                        fontWeight: FontWeight.w800,
                      ),
                    ),
                    const SizedBox(height: 4),
                    Text(
                      account.name,
                      style: TextStyle(
                        color: AppColors.textSecondary,
                        fontSize: isTv ? 13 : 12,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    const SizedBox(height: 6),
                    Text(
                      widget.state.activeSessionMessage ??
                          _expiryLabel(account),
                      style: TextStyle(
                        color: expired ? AppColors.error : AppColors.textHint,
                        fontSize: isTv ? 12.5 : 11.5,
                        fontWeight: FontWeight.w700,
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
                        fontSize: isTv ? 11.5 : 10.8,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final state = widget.state;
    final account = state.activeAccount!;
    final size = MediaQuery.of(context).size;
    final isWide = size.width >= 720;
    final isTv = DeviceMode.isTv(context);
    final liveRefreshing =
        _refreshingScope == 'live' || state.isRefreshingContentScope('live');
    final vodRefreshing =
        _refreshingScope == 'vod' || state.isRefreshingContentScope('vod');
    final seriesRefreshing = _refreshingScope == 'series' ||
        state.isRefreshingContentScope('series');

    _cards
      ..clear()
      ..addAll([
        _CardDef(
          label: 'LIVE TV',
          sublabel:
              '${state.getAccountCache(account, 'live_streams', allowExpired: true)?.length ?? 0} canales',
          icon: Icons.live_tv_rounded,
          colors: const [Color(0xFF65164E), Color(0xFFF238C8)],
          onTap: () => _openContentSection(
            scope: 'live',
            screen: LiveTab(account: account, state: state),
            activeId: 'live',
          ),
          onRefresh: () => _refreshContentScope('live'),
          refreshing: liveRefreshing,
          refreshLabel: state.contentRefreshMessageFor('live'),
        ),
        _CardDef(
          label: 'PELICULAS',
          sublabel:
              '${state.getAccountCache(account, 'vod_streams', allowExpired: true)?.length ?? 0} peliculas',
          icon: Icons.movie_rounded,
          colors: const [Color(0xFF4A1C8C), Color(0xFFA855F7)],
          onTap: () => _openContentSection(
            scope: 'vod',
            screen: VodTab(account: account, state: state),
            activeId: 'vod',
          ),
          onRefresh: () => _refreshContentScope('vod'),
          refreshing: vodRefreshing,
          refreshLabel: state.contentRefreshMessageFor('vod'),
        ),
        _CardDef(
          label: 'SERIES',
          sublabel:
              '${state.getAccountCache(account, 'series', allowExpired: true)?.length ?? 0} series',
          icon: Icons.video_library_rounded,
          colors: const [Color(0xFF52165F), Color(0xFFD946EF)],
          onTap: () => _openContentSection(
            scope: 'series',
            screen: SeriesTab(account: account, state: state),
            activeId: 'series',
          ),
          onRefresh: () => _refreshContentScope('series'),
          refreshing: seriesRefreshing,
          refreshLabel: state.contentRefreshMessageFor('series'),
        ),
        if (DeviceMode.supportsOfflineDownloads)
          _CardDef(
            label: 'DESCARGAS',
            sublabel: 'Ver sin internet',
            icon: Icons.download_for_offline_rounded,
            colors: const [Color(0xFF5A1B72), Color(0xFFFF4DCE)],
            onTap: () => _push(
              OfflineDownloadsScreen(appState: state),
              activeId: 'downloads',
            ),
          ),
        _CardDef(
          label: 'SETTINGS',
          sublabel: 'Auto ${state.autoRefreshLabel}',
          icon: Icons.manage_accounts_rounded,
          colors: const [Color(0xFF21142F), Color(0xFF6B3BA4)],
          onTap: () =>
              _push(SettingsScreen(state: state), activeId: 'settings'),
        ),
      ]);

    if (isTv) {
      return _buildTvDashboard(state: state, account: account);
    }

    return FocusTraversalGroup(
      child: Scaffold(
        backgroundColor: AppColors.bg,
        body: Container(
          color: AppColors.bg,
          child: CustomScrollView(
            slivers: [
              SliverToBoxAdapter(
                child: SafeArea(
                  child: Padding(
                    padding: EdgeInsets.fromLTRB(
                      isWide ? 28 : 20,
                      16,
                      isWide ? 28 : 20,
                      0,
                    ),
                    child: Row(
                      children: [
                        Expanded(
                          child: Row(
                            children: [
                              Container(
                                width: isTv ? 54 : 44,
                                height: isTv ? 54 : 44,
                                decoration: BoxDecoration(
                                  borderRadius: BorderRadius.circular(14),
                                  gradient: const LinearGradient(
                                    colors: [
                                      AppColors.gradient1,
                                      AppColors.gradient2,
                                    ],
                                  ),
                                  boxShadow: [
                                    BoxShadow(
                                      color: AppColors.gradient2.withValues(
                                        alpha: 0.35,
                                      ),
                                      blurRadius: 16,
                                      spreadRadius: 1,
                                    ),
                                  ],
                                ),
                                child: Padding(
                                  padding: const EdgeInsets.all(6),
                                  child: ClipRRect(
                                    borderRadius: BorderRadius.circular(10),
                                    child: Image.asset(
                                      'nexoLogoApp.png',
                                      fit: BoxFit.cover,
                                      errorBuilder: (_, __, ___) => const Icon(
                                        Icons.play_circle_fill_rounded,
                                        color: Colors.white,
                                        size: 28,
                                      ),
                                    ),
                                  ),
                                ),
                              ),
                              const SizedBox(width: 14),
                              Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  ShaderMask(
                                    shaderCallback: (b) => const LinearGradient(
                                      colors: [
                                        AppColors.gradient1,
                                        AppColors.gradient2,
                                      ],
                                    ).createShader(b),
                                    child: Text(
                                      'NEXO',
                                      style: TextStyle(
                                        color: Colors.white,
                                        fontSize: isTv ? 26 : 22,
                                        fontWeight: FontWeight.w900,
                                        letterSpacing: 1.4,
                                      ),
                                    ),
                                  ),
                                  const SizedBox(height: 3),
                                  Text(
                                    'Contenido en línea',
                                    style: TextStyle(
                                      color: AppColors.textHint,
                                      fontSize: isTv ? 13 : 11,
                                      letterSpacing: 0.8,
                                    ),
                                  ),
                                ],
                              ),
                            ],
                          ),
                        ),
                        _AccountPill(state: state),
                      ],
                    ),
                  ),
                ),
              ),
              SliverToBoxAdapter(
                child: Padding(
                  padding: EdgeInsets.fromLTRB(
                    isWide ? 28 : 20,
                    14,
                    isWide ? 28 : 20,
                    22,
                  ),
                  child: Text(
                    'Hola, ${account.name}',
                    style: TextStyle(
                      color: AppColors.textSecondary,
                      fontSize: isTv ? 17 : 15,
                    ),
                  ),
                ),
              ),
              if (isTv)
                _buildAccountExpirySection(
                  account,
                  isWide,
                  isTv,
                  topPadding: 0,
                ),
              SliverPadding(
                padding: EdgeInsets.symmetric(horizontal: isWide ? 24 : 16),
                sliver: SliverGrid(
                  delegate: SliverChildBuilderDelegate(
                    (_, i) => _NavCard(
                      def: _cards[i],
                      isTv: isTv,
                      autofocus: i == 0,
                      onTap: _cards[i].onTap,
                    ),
                    childCount: _cards.length,
                  ),
                  gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
                    crossAxisCount: isWide ? 4 : 2,
                    crossAxisSpacing: isWide ? 16 : 12,
                    mainAxisSpacing: isWide ? 16 : 12,
                    childAspectRatio: isWide ? 1.18 : 1.02,
                  ),
                ),
              ),
              ..._buildContinueWatching(state, account, isWide),
              ..._buildWatchLater(state, account, isWide),
              if (!isTv) _buildAccountExpirySection(account, isWide, isTv),
              const SliverToBoxAdapter(child: SizedBox(height: 30)),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildTvDashboard({
    required AppState state,
    required Account account,
  }) {
    final liveList = state.getAccountCache(
      account,
      'live_streams',
      allowExpired: true,
    );
    final vodList = state.getAccountCache(
      account,
      'vod_streams',
      allowExpired: true,
    );
    final seriesList = state.getAccountCache(
      account,
      'series',
      allowExpired: true,
    );
    final liveCount = liveList?.length ?? 0;
    final vodCount = vodList?.length ?? 0;
    final seriesCount = seriesList?.length ?? 0;
    final liveRefreshing =
        _refreshingScope == 'live' || state.isRefreshingContentScope('live');
    final vodRefreshing =
        _refreshingScope == 'vod' || state.isRefreshingContentScope('vod');
    final seriesRefreshing = _refreshingScope == 'series' ||
        state.isRefreshingContentScope('series');
    final recents = [
      ...state.recentByType('vod'),
      ...state.recentByType('series'),
    ]..sort((a, b) => b.watchedAt.compareTo(a.watchedAt));
    final watchLater = state.watchLaterFor(account);

    return TvMotionScope(
        child: FocusTraversalGroup(
      child: Scaffold(
        backgroundColor: AppColors.bg,
        body: Container(
          color: AppColors.bg,
          child: SafeArea(
            child: Row(
              children: [
                _TvSideRail(
                  activeId: 'home',
                  onHome: () {},
                  onLive: () => _push(
                    LiveTab(account: account, state: state),
                    activeId: 'live',
                  ),
                  onVod: () => _push(
                    VodTab(account: account, state: state),
                    activeId: 'vod',
                  ),
                  onSeries: () => _push(
                    SeriesTab(account: account, state: state),
                    activeId: 'series',
                  ),
                  onSettings: () =>
                      _push(SettingsScreen(state: state), activeId: 'settings'),
                ),
                Expanded(
                  child: Column(
                    children: [
                      Padding(
                        padding: const EdgeInsets.fromLTRB(24, 16, 24, 0),
                        child: KeyedSubtree(
                          key: const ValueKey('tv-home-header'),
                          child: _TvHeader(
                            account: account,
                            onEditProfile: () => editAccountProfile(
                                context, state,
                                account: account),
                            lastUpdateLabel: lastUpdateShort(
                              state.lastContentRefreshForActiveAccount,
                            ),
                          ),
                        ),
                      ),
                      Expanded(
                        child: CustomScrollView(
                          key: const ValueKey('tv-home-content'),
                          cacheExtent:
                              DeviceMode.isLowResourceDevice ? 260 : 700,
                          slivers: [
                            SliverPadding(
                              padding: const EdgeInsets.fromLTRB(24, 18, 24, 0),
                              sliver: SliverToBoxAdapter(
                                child: TvEnter(
                                  child: Row(
                                    crossAxisAlignment:
                                        CrossAxisAlignment.start,
                                    children: [
                                      Expanded(
                                        child: TvCatalogNavigationCard(
                                          key: const ValueKey(
                                              'tv-home-section-live'),
                                          title: 'TV en directo',
                                          subtitle: '$liveCount canales',
                                          icon: Icons.live_tv_rounded,
                                          autofocus: true,
                                          refreshing: liveRefreshing,
                                          refreshLabel: state
                                              .contentRefreshMessageFor('live'),
                                          onRefresh: () =>
                                              _refreshContentScope('live'),
                                          onPressed: () => _openContentSection(
                                            scope: 'live',
                                            screen: LiveTab(
                                                account: account, state: state),
                                            activeId: 'live',
                                          ),
                                        ),
                                      ),
                                      const SizedBox(width: 14),
                                      Expanded(
                                        child: TvCatalogNavigationCard(
                                          key: const ValueKey(
                                              'tv-home-section-vod'),
                                          title: 'Películas',
                                          subtitle: '$vodCount títulos',
                                          icon: Icons.movie_creation_outlined,
                                          refreshing: vodRefreshing,
                                          refreshLabel: state
                                              .contentRefreshMessageFor('vod'),
                                          onRefresh: () =>
                                              _refreshContentScope('vod'),
                                          onPressed: () => _openContentSection(
                                            scope: 'vod',
                                            screen: VodTab(
                                                account: account, state: state),
                                            activeId: 'vod',
                                          ),
                                        ),
                                      ),
                                      const SizedBox(width: 14),
                                      Expanded(
                                        child: TvCatalogNavigationCard(
                                          key: const ValueKey(
                                              'tv-home-section-series'),
                                          title: 'Series',
                                          subtitle: '$seriesCount series',
                                          icon: Icons.video_library_outlined,
                                          refreshing: seriesRefreshing,
                                          refreshLabel:
                                              state.contentRefreshMessageFor(
                                                  'series'),
                                          onRefresh: () =>
                                              _refreshContentScope('series'),
                                          onPressed: () => _openContentSection(
                                            scope: 'series',
                                            screen: SeriesTab(
                                                account: account, state: state),
                                            activeId: 'series',
                                          ),
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                              ),
                            ),
                            SliverPadding(
                              padding: const EdgeInsets.fromLTRB(24, 14, 24, 0),
                              sliver: SliverToBoxAdapter(
                                child: Row(children: [
                                  Expanded(
                                    child: _TvMiniTile(
                                      title: _clearingCache
                                          ? 'Limpiando caché'
                                          : 'Liberar caché',
                                      subtitle: _clearingCache
                                          ? 'En proceso'
                                          : 'Administrar almacenamiento',
                                      icon: _clearingCache
                                          ? Icons.hourglass_top_rounded
                                          : Icons.cleaning_services_rounded,
                                      onTap: _clearingCache
                                          ? () {}
                                          : _clearAppCache,
                                    ),
                                  ),
                                  const SizedBox(width: 14),
                                  Expanded(
                                    child: _TvMiniTile(
                                      title: 'Ajustes',
                                      subtitle:
                                          'Actualización ${state.autoRefreshLabel}',
                                      icon: Icons.tune_rounded,
                                      onTap: () => _push(
                                          SettingsScreen(state: state),
                                          activeId: 'settings'),
                                    ),
                                  ),
                                ]),
                              ),
                            ),
                            SliverPadding(
                              padding: const EdgeInsets.fromLTRB(24, 22, 24, 0),
                              sliver: SliverToBoxAdapter(
                                child: _TvSectionTitle(
                                  title: 'Continuar viendo',
                                  trailing: '${recents.length}',
                                  expanded: _continueExpanded,
                                  onToggle: () {
                                    setState(
                                      () => _continueExpanded =
                                          !_continueExpanded,
                                    );
                                  },
                                ),
                              ),
                            ),
                            if (!_continueExpanded)
                              const SliverToBoxAdapter(child: SizedBox.shrink())
                            else if (recents.isEmpty)
                              const SliverPadding(
                                padding: EdgeInsets.fromLTRB(24, 12, 24, 0),
                                sliver: SliverToBoxAdapter(
                                    child: _TvEmptyContinue()),
                              )
                            else
                              SliverToBoxAdapter(
                                child: SizedBox(
                                  height: 118,
                                  child: ListView.builder(
                                    scrollDirection: Axis.horizontal,
                                    padding: const EdgeInsets.fromLTRB(
                                        24, 12, 24, 0),
                                    cacheExtent: DeviceMode.isLowResourceDevice
                                        ? 180
                                        : 520,
                                    itemCount: recents.length > 16
                                        ? 16
                                        : recents.length,
                                    itemBuilder: (_, index) {
                                      final item = recents[index];
                                      return Padding(
                                        padding:
                                            const EdgeInsets.only(right: 14),
                                        child: SizedBox(
                                          width: 270,
                                          child: _ContinueWatchingCard(
                                            item: item,
                                            isTv: true,
                                            onTap: () =>
                                                _openContinueWatchingItem(
                                              item,
                                              state,
                                              account,
                                            ),
                                            onLongPress: () =>
                                                _showDashboardContinueActions(
                                              item,
                                              state,
                                              account,
                                            ),
                                          ),
                                        ),
                                      );
                                    },
                                  ),
                                ),
                              ),
                            SliverPadding(
                              padding: const EdgeInsets.fromLTRB(24, 22, 24, 0),
                              sliver: SliverToBoxAdapter(
                                child: _TvSectionTitle(
                                  title: 'Mi lista',
                                  trailing: '${watchLater.length}',
                                  expanded: _watchLaterExpanded,
                                  onToggle: () => setState(
                                    () => _watchLaterExpanded =
                                        !_watchLaterExpanded,
                                  ),
                                ),
                              ),
                            ),
                            if (_watchLaterExpanded && watchLater.isNotEmpty)
                              SliverToBoxAdapter(
                                child: SizedBox(
                                  height: 126,
                                  child: ListView.builder(
                                    key: const PageStorageKey(
                                        'watch-later-strip'),
                                    scrollDirection: Axis.horizontal,
                                    padding: const EdgeInsets.fromLTRB(
                                        24, 12, 24, 0),
                                    cacheExtent: DeviceMode.isLowResourceDevice
                                        ? 180
                                        : 520,
                                    itemCount: watchLater.length,
                                    itemBuilder: (_, index) {
                                      final item = watchLater[index];
                                      return Padding(
                                        key: ValueKey(
                                            'watch-later-cell-${item.type}-${item.id}'),
                                        padding:
                                            const EdgeInsets.only(right: 14),
                                        child: SizedBox(
                                          width: 270,
                                          child: _WatchLaterCard(
                                            key: ValueKey(
                                                'watch-later-${item.type}-${item.id}'),
                                            item: item,
                                            isTv: true,
                                            onTap: () => _openWatchLaterItem(
                                              item,
                                              state,
                                              account,
                                            ),
                                            onLongPress: () =>
                                                _removeWatchLaterItem(
                                                    item, state),
                                          ),
                                        ),
                                      );
                                    },
                                  ),
                                ),
                              ),
                            const SliverToBoxAdapter(
                                child: SizedBox(height: 34)),
                          ],
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    ));
  }

  List<Widget> _buildContinueWatching(AppState state, account, bool isWide) {
    final vodRecents = state.recentByType('vod');
    final seriesRecents = state.recentByType('series');
    final isTv = DeviceMode.isTv(context);

    final all = [...vodRecents, ...seriesRecents]
      ..sort((a, b) => b.watchedAt.compareTo(a.watchedAt));

    if (all.isEmpty) return [];

    return [
      SliverToBoxAdapter(
        child: Padding(
          padding: EdgeInsets.fromLTRB(
            isWide ? 28 : 20,
            28,
            isWide ? 28 : 20,
            12,
          ),
          child: Row(
            children: [
              Container(
                width: 3,
                height: 18,
                decoration: BoxDecoration(
                  color: AppColors.accent,
                  borderRadius: BorderRadius.circular(2),
                ),
              ),
              const SizedBox(width: 10),
              const Expanded(
                child: Text(
                  'Continuar viendo',
                  style: TextStyle(
                    color: AppColors.textPrimary,
                    fontSize: 16,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ),
              const SizedBox(width: 10),
              _ContinueToggleButton(
                expanded: _continueExpanded,
                onTap: () {
                  setState(() => _continueExpanded = !_continueExpanded);
                },
                isTv: isTv,
              ),
            ],
          ),
        ),
      ),
      if (_continueExpanded)
        SliverToBoxAdapter(
          child: SizedBox(
            height: isTv ? 94 : 188,
            child: ListView.builder(
              scrollDirection: Axis.horizontal,
              padding: EdgeInsets.symmetric(horizontal: isWide ? 24 : 16),
              itemCount: all.length,
              cacheExtent: DeviceMode.isLowResourceDevice ? 180 : 500,
              itemBuilder: (_, i) {
                final item = all[i];
                return Padding(
                  padding: const EdgeInsets.only(right: 12),
                  child: SizedBox(
                    width: isTv ? 248 : 132,
                    child: _ContinueWatchingCard(
                      item: item,
                      isTv: isTv,
                      autofocus: i == 0,
                      onTap: () =>
                          _openContinueWatchingItem(item, state, account),
                      onLongPress: () =>
                          _showDashboardContinueActions(item, state, account),
                    ),
                  ),
                );
              },
            ),
          ),
        ),
    ];
  }

  List<Widget> _buildWatchLater(AppState state, Account account, bool isWide) {
    final items = state.watchLaterFor(account);
    if (items.isEmpty) return const [];
    final isTv = DeviceMode.isTv(context);
    return [
      SliverToBoxAdapter(
        child: Padding(
          padding: EdgeInsets.fromLTRB(
            isWide ? 28 : 20,
            28,
            isWide ? 28 : 20,
            12,
          ),
          child: Row(
            children: [
              Container(
                width: 3,
                height: 18,
                decoration: BoxDecoration(
                  color: AppColors.gradient2,
                  borderRadius: BorderRadius.circular(2),
                ),
              ),
              const SizedBox(width: 10),
              const Expanded(
                child: Text(
                  'Mi lista',
                  style: TextStyle(
                    color: AppColors.textPrimary,
                    fontSize: 16,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ),
              _ContinueToggleButton(
                expanded: _watchLaterExpanded,
                onTap: () =>
                    setState(() => _watchLaterExpanded = !_watchLaterExpanded),
                isTv: isTv,
              ),
            ],
          ),
        ),
      ),
      if (_watchLaterExpanded)
        SliverToBoxAdapter(
          child: SizedBox(
            height: isTv ? 106 : 188,
            child: ListView.builder(
              key: const PageStorageKey('watch-later-strip'),
              scrollDirection: Axis.horizontal,
              padding: EdgeInsets.symmetric(horizontal: isWide ? 24 : 16),
              itemCount: items.length,
              cacheExtent: DeviceMode.isLowResourceDevice ? 180 : 500,
              itemBuilder: (_, index) {
                final item = items[index];
                return Padding(
                  key: ValueKey('watch-later-cell-${item.type}-${item.id}'),
                  padding: const EdgeInsets.only(right: 12),
                  child: SizedBox(
                    width: isTv ? 248 : 132,
                    child: _WatchLaterCard(
                      key: ValueKey('watch-later-${item.type}-${item.id}'),
                      item: item,
                      isTv: isTv,
                      onTap: () => _openWatchLaterItem(item, state, account),
                      onLongPress: () => _removeWatchLaterItem(item, state),
                    ),
                  ),
                );
              },
            ),
          ),
        ),
    ];
  }
}

class _TvSideRail extends StatelessWidget {
  final VoidCallback? onHome;
  final VoidCallback onLive;
  final VoidCallback onVod;
  final VoidCallback onSeries;
  final VoidCallback onSettings;
  final bool compact;
  final String activeId;

  const _TvSideRail(
      {this.onHome,
      required this.onLive,
      required this.onVod,
      required this.onSeries,
      required this.onSettings,
      this.compact = false,
      this.activeId = 'home'});

  @override
  Widget build(BuildContext context) {
    final compact =
        this.compact || MediaQuery.textScalerOf(context).scale(14) > 19;
    return Container(
      key: const ValueKey('tv-navigation-rail'),
      width: compact ? 64 : 160,
      margin: EdgeInsets.fromLTRB(compact ? 10 : 14, 12, 0, 12),
      decoration: BoxDecoration(
        gradient: const LinearGradient(
            begin: Alignment.topCenter,
            end: Alignment.bottomCenter,
            colors: [Color(0xFF111E2B), Color(0xFF0B121C)]),
        borderRadius: BorderRadius.circular(18),
        border: Border.all(color: AppColors.accent.withValues(alpha: 0.16)),
      ),
      child: Column(children: [
        Padding(
          padding:
              EdgeInsets.symmetric(horizontal: compact ? 14 : 12, vertical: 16),
          child: Row(mainAxisAlignment: MainAxisAlignment.center, children: [
            ClipRRect(
                borderRadius: BorderRadius.circular(10),
                child: SizedBox(
                    width: 34,
                    height: 34,
                    child: Image.asset('nexoLogoApp.png',
                        fit: BoxFit.cover,
                        semanticLabel: 'NEXO',
                        errorBuilder: (_, __, ___) => const Icon(
                            Icons.play_circle_fill_rounded,
                            color: AppColors.accent,
                            size: 30)))),
            if (!compact) ...[
              const SizedBox(width: 8),
              const Expanded(
                  child: Text('NEXO',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                          fontSize: 17,
                          fontWeight: FontWeight.w900,
                          letterSpacing: 0.4))),
            ],
          ]),
        ),
        Expanded(
            child: SingleChildScrollView(
          key: const PageStorageKey('tv-navigation-rail-scroll'),
          padding: const EdgeInsets.only(top: 4),
          child: Column(children: [
            _TvRailButton(
                icon: Icons.space_dashboard_rounded,
                label: 'Inicio',
                compact: compact,
                active: activeId == 'home',
                onTap: onHome ?? () {}),
            const SizedBox(height: 8),
            _TvRailButton(
                icon: Icons.live_tv_rounded,
                label: 'En directo',
                compact: compact,
                active: activeId == 'live',
                onTap: onLive),
            _TvRailButton(
                icon: Icons.movie_creation_outlined,
                label: 'Películas',
                compact: compact,
                active: activeId == 'vod',
                onTap: onVod),
            _TvRailButton(
                icon: Icons.video_library_outlined,
                label: 'Series',
                compact: compact,
                active: activeId == 'series',
                onTap: onSeries),
          ]),
        )),
        Padding(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
            child: Container(
                height: 1, color: AppColors.accent.withValues(alpha: 0.14))),
        _TvRailButton(
            icon: Icons.tune_rounded,
            label: 'Ajustes',
            compact: compact,
            active: activeId == 'settings',
            onTap: onSettings),
        const SizedBox(height: 10),
      ]),
    );
  }
}

class _TvSectionShell extends StatelessWidget {
  final AppState state;
  final Widget child;
  final String activeId;

  const _TvSectionShell({
    required this.state,
    required this.child,
    required this.activeId,
  });

  static DateTime? _lastRouteReplacementAt;

  void _replace(BuildContext context, Widget next, String nextActiveId) {
    final now = DateTime.now();
    if (_lastRouteReplacementAt != null &&
        now.difference(_lastRouteReplacementAt!) <
            const Duration(milliseconds: 400)) {
      return;
    }
    _lastRouteReplacementAt = now;
    Navigator.pushReplacement(
      context,
      PageRouteBuilder<void>(
        transitionDuration: Duration.zero,
        reverseTransitionDuration: Duration.zero,
        pageBuilder: (_, __, ___) =>
            _TvSectionShell(state: state, activeId: nextActiveId, child: next),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final account = state.activeAccount;
    if (account == null) return child;

    return TvMotionScope(
        child: Scaffold(
      backgroundColor: AppColors.bg,
      body: SafeArea(
        child: Row(
          children: [
            _TvSideRail(
              compact: true,
              activeId: activeId,
              onHome: () => Navigator.pop(context),
              onLive: () => _replace(
                context,
                LiveTab(account: account, state: state),
                'live',
              ),
              onVod: () => _replace(
                context,
                VodTab(account: account, state: state),
                'vod',
              ),
              onSeries: () => _replace(
                context,
                SeriesTab(account: account, state: state),
                'series',
              ),
              onSettings: () =>
                  _replace(context, SettingsScreen(state: state), 'settings'),
            ),
            Expanded(
                child: Container(
              margin: const EdgeInsets.fromLTRB(12, 8, 14, 8),
              foregroundDecoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(16),
                  border: Border.all(
                      color: AppColors.accent.withValues(alpha: 0.12))),
              child: child,
            )),
          ],
        ),
      ),
    ));
  }
}

class _TvRailButton extends StatelessWidget {
  final IconData icon;
  final String label;
  final VoidCallback onTap;
  final bool compact;
  final bool active;
  const _TvRailButton(
      {required this.icon,
      required this.label,
      required this.onTap,
      this.compact = false,
      this.active = false});

  @override
  Widget build(BuildContext context) {
    final color = active ? AppColors.accent : AppColors.textSecondary;
    return Padding(
      padding: EdgeInsets.symmetric(horizontal: compact ? 7 : 10, vertical: 4),
      child: Semantics(
          button: true,
          label: compact ? label : null,
          child: Tooltip(
            message: label,
            child: TvFocusableAction(
                ensureVisible: true,
                onPressed: onTap,
                builder: (context, focused) => TvCatalogFocusSurface(
                      focused: focused,
                      height: compact ? 46 : 48,
                      padding:
                          EdgeInsets.symmetric(horizontal: compact ? 0 : 10),
                      decoration: BoxDecoration(
                          color: focused
                              ? AppColors.accent
                              : active
                                  ? AppColors.accentBg
                                  : Colors.transparent,
                          borderRadius: BorderRadius.circular(12),
                          border: Border.all(
                              color: focused
                                  ? Colors.white
                                  : active
                                      ? AppColors.accent.withValues(alpha: 0.6)
                                      : Colors.transparent,
                              width: 2.5)),
                      child: compact
                          ? Icon(icon,
                              size: 23, color: focused ? Colors.black : color)
                          : Row(children: [
                              Icon(icon,
                                  size: 22,
                                  color: focused ? Colors.black : color),
                              const SizedBox(width: 10),
                              Expanded(
                                  child: Text(label,
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: TextStyle(
                                          color: focused ? Colors.black : color,
                                          fontSize: 14,
                                          fontWeight: active || focused
                                              ? FontWeight.w800
                                              : FontWeight.w600))),
                            ]),
                    )),
          )),
    );
  }
}

class _TvHeader extends StatelessWidget {
  final Account account;
  final VoidCallback onEditProfile;
  final String lastUpdateLabel;
  const _TvHeader(
      {required this.account,
      required this.onEditProfile,
      required this.lastUpdateLabel});

  @override
  Widget build(BuildContext context) {
    return Row(children: [
      Expanded(
          child:
              Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Text('Hola, ${account.name}',
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: const TextStyle(fontSize: 25, fontWeight: FontWeight.w800)),
        const SizedBox(height: 5),
        Text('Tu biblioteca · $lastUpdateLabel',
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style:
                const TextStyle(color: AppColors.textSecondary, fontSize: 12)),
      ])),
      const SizedBox(width: 14),
      TopNavigationSurface(
          tooltip: 'Editar perfil: ${account.name}',
          onPressed: onEditProfile,
          builder: (context, focused) => Container(
              padding: const EdgeInsets.all(8),
              decoration: BoxDecoration(
                  color: focused ? AppColors.accent : const Color(0xFF142130),
                  borderRadius: BorderRadius.circular(14),
                  border: Border.all(
                      color: focused
                          ? Colors.white
                          : AppColors.accent.withValues(alpha: 0.18),
                      width: 2.5)),
              child: Row(mainAxisSize: MainAxisSize.min, children: [
                AccountAvatar(account: account, size: 32),
                const SizedBox(width: 10),
                AccountExpiryBadge(account: account),
              ]))),
    ]);
  }
}

class _TvMiniTile extends StatelessWidget {
  final String title;
  final String subtitle;
  final IconData icon;
  final VoidCallback onTap;
  const _TvMiniTile(
      {required this.title,
      required this.subtitle,
      required this.icon,
      required this.onTap});

  @override
  Widget build(BuildContext context) {
    final textExtra =
        (MediaQuery.textScalerOf(context).scale(15) - 15).clamp(0, 35);
    return TvFocusableAction(
        ensureVisible: true,
        onPressed: onTap,
        builder: (context, focused) => TvCatalogFocusSurface(
              focused: focused,
              height: 68 + textExtra * 2,
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
              decoration: BoxDecoration(
                  color: focused
                      ? const Color(0xFF163344)
                      : const Color(0xFF101C29),
                  borderRadius: BorderRadius.circular(14),
                  border: Border.all(
                      color: focused
                          ? Colors.white
                          : AppColors.accent.withValues(alpha: 0.14),
                      width: 2.5)),
              child: Row(children: [
                Icon(icon, color: AppColors.accent, size: 24),
                const SizedBox(width: 12),
                Expanded(
                    child: Column(
                        mainAxisAlignment: MainAxisAlignment.center,
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                      Text(title,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                              fontSize: 15, fontWeight: FontWeight.w700)),
                      const SizedBox(height: 3),
                      Text(subtitle,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                              color: AppColors.textSecondary, fontSize: 12)),
                    ])),
                const SizedBox(width: 8),
                const Icon(Icons.chevron_right_rounded,
                    color: AppColors.textSecondary, size: 20),
              ]),
            ));
  }
}

class _TvSectionTitle extends StatelessWidget {
  final String title;
  final String trailing;
  final bool expanded;
  final VoidCallback onToggle;

  const _TvSectionTitle({
    required this.title,
    required this.trailing,
    required this.expanded,
    required this.onToggle,
  });

  @override
  Widget build(BuildContext context) {
    return Row(
      children: [
        Text(
          title,
          style: const TextStyle(
            color: AppColors.textPrimary,
            fontSize: 18,
            fontWeight: FontWeight.w900,
          ),
        ),
        const SizedBox(width: 10),
        Container(
          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
          decoration: BoxDecoration(
            color: AppColors.surface,
            borderRadius: BorderRadius.circular(10),
            border: Border.all(color: AppColors.border, width: 0.8),
          ),
          child: Text(
            trailing,
            style: const TextStyle(
              color: AppColors.accent,
              fontSize: 11,
              fontWeight: FontWeight.w900,
            ),
          ),
        ),
        const Spacer(),
        _ContinueToggleButton(expanded: expanded, onTap: onToggle, isTv: true),
      ],
    );
  }
}

class _ContinueToggleButton extends StatelessWidget {
  final bool expanded;
  final VoidCallback onTap;
  final bool isTv;

  const _ContinueToggleButton({
    required this.expanded,
    required this.onTap,
    required this.isTv,
  });

  @override
  Widget build(BuildContext context) {
    final icon = expanded
        ? Icons.keyboard_arrow_up_rounded
        : Icons.keyboard_arrow_down_rounded;
    final label = expanded ? 'Ocultar' : 'Mostrar';

    if (isTv) {
      return TvFocusableAction(
        ensureVisible: true,
        onPressed: onTap,
        builder: (_, focused) {
          return AnimatedContainer(
            duration: const Duration(milliseconds: 120),
            height: 36,
            padding: const EdgeInsets.symmetric(horizontal: 12),
            decoration: BoxDecoration(
              color: focused ? AppColors.accent : AppColors.surface,
              borderRadius: BorderRadius.circular(12),
              border: Border.all(
                color: focused ? Colors.white : AppColors.border,
                width: focused ? 1.6 : 0.8,
              ),
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(
                  icon,
                  color: focused ? Colors.black : AppColors.accent,
                  size: 20,
                ),
                const SizedBox(width: 5),
                Text(
                  label,
                  style: TextStyle(
                    color: focused ? Colors.black : AppColors.textPrimary,
                    fontSize: 12,
                    fontWeight: FontWeight.w900,
                  ),
                ),
              ],
            ),
          );
        },
      );
    }

    return TextButton.icon(
      onPressed: onTap,
      icon: Icon(icon, size: 19),
      label: Text(label),
      style: TextButton.styleFrom(
        foregroundColor: AppColors.accent,
        padding: const EdgeInsets.symmetric(horizontal: 10),
        visualDensity: VisualDensity.compact,
      ),
    );
  }
}

class _TvEmptyContinue extends StatelessWidget {
  const _TvEmptyContinue();

  @override
  Widget build(BuildContext context) {
    return Container(
      height: 94,
      padding: const EdgeInsets.symmetric(horizontal: 18),
      decoration: BoxDecoration(
        color: AppColors.surface,
        borderRadius: BorderRadius.circular(18),
        border: Border.all(color: AppColors.border, width: 0.8),
      ),
      child: const Row(
        children: [
          Icon(
            Icons.playlist_play_rounded,
            color: AppColors.textHint,
            size: 28,
          ),
          SizedBox(width: 12),
          Text(
            'Sin contenido pendiente',
            style: TextStyle(
              color: AppColors.textSecondary,
              fontSize: 14,
              fontWeight: FontWeight.w700,
            ),
          ),
        ],
      ),
    );
  }
}

class _NavCard extends StatelessWidget {
  final _CardDef def;
  final bool isTv;
  final bool autofocus;
  final VoidCallback onTap;

  const _NavCard({
    required this.def,
    required this.isTv,
    required this.onTap,
    this.autofocus = false,
  });

  @override
  Widget build(BuildContext context) {
    if (!isTv) {
      return _buildCard(context, false, useInkWell: true);
    }

    return TvFocusableAction(
      autofocus: autofocus,
      onPressed: onTap,
      builder: (context, focused) => _buildCard(context, focused),
    );
  }

  Widget _buildCard(
    BuildContext context,
    bool focused, {
    bool useInkWell = false,
  }) {
    final content = Padding(
      padding: EdgeInsets.all(isTv ? 22 : 18),
      child: Stack(
        children: [
          Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Container(
                width: isTv ? 58 : 50,
                height: isTv ? 58 : 50,
                decoration: BoxDecoration(
                  color: Colors.white.withValues(alpha: 0.14),
                  borderRadius: BorderRadius.circular(16),
                ),
                child: Icon(
                  def.icon,
                  size: isTv ? 30 : 26,
                  color: Colors.white,
                ),
              ),
              const Spacer(),
              Text(
                def.label,
                style: TextStyle(
                  color: Colors.white,
                  fontSize: isTv ? 17 : 15,
                  fontWeight: FontWeight.w800,
                  letterSpacing: 1.2,
                ),
              ),
              const SizedBox(height: 4),
              Text(
                def.sublabel,
                style: TextStyle(
                  color: Colors.white.withValues(alpha: 0.72),
                  fontSize: isTv ? 12 : 11,
                ),
              ),
            ],
          ),
          if (def.onRefresh != null)
            Positioned(
              right: 0,
              top: 0,
              child: GestureDetector(
                behavior: HitTestBehavior.opaque,
                onTap: isTv || def.refreshing ? null : def.onRefresh,
                onLongPress: !isTv || def.refreshing ? null : def.onRefresh,
                child: Container(
                  width: isTv ? 40 : 34,
                  height: isTv ? 40 : 34,
                  decoration: BoxDecoration(
                    color: Colors.white.withValues(alpha: 0.18),
                    shape: BoxShape.circle,
                    border: Border.all(
                      color: Colors.white.withValues(alpha: 0.22),
                      width: 0.8,
                    ),
                  ),
                  child: Icon(
                    def.refreshing ? Icons.sync_rounded : Icons.refresh_rounded,
                    color: Colors.white,
                    size: isTv ? 21 : 18,
                  ),
                ),
              ),
            ),
        ],
      ),
    );

    return AnimatedContainer(
      duration: const Duration(milliseconds: 180),
      transform: Matrix4.identity()
        ..scaleByDouble(
          focused ? 1.03 : 1.0,
          focused ? 1.03 : 1.0,
          focused ? 1.03 : 1.0,
          1,
        ),
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(22),
        gradient: LinearGradient(
          colors: def.colors,
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
        ),
        border: focused
            ? Border.all(color: Colors.white, width: 2.2)
            : Border.all(color: Colors.white10, width: 0.3),
        boxShadow: [
          BoxShadow(
            color: def.colors.first.withValues(alpha: focused ? 0.55 : 0.25),
            blurRadius: focused ? 24 : 12,
            offset: const Offset(0, 8),
          ),
        ],
      ),
      child: Material(
        color: Colors.transparent,
        borderRadius: BorderRadius.circular(22),
        child: useInkWell
            ? InkWell(
                borderRadius: BorderRadius.circular(22),
                onTap: onTap,
                splashColor: Colors.white10,
                child: content,
              )
            : content,
      ),
    );
  }
}

class _ContinueWatchingCard extends StatelessWidget {
  final dynamic item;
  final bool isTv;
  final bool autofocus;
  final VoidCallback onTap;
  final VoidCallback? onLongPress;

  const _ContinueWatchingCard({
    required this.item,
    required this.isTv,
    this.autofocus = false,
    required this.onTap,
    this.onLongPress,
  });

  @override
  Widget build(BuildContext context) {
    if (!isTv) {
      return GestureDetector(
        onTap: onTap,
        onLongPress: onLongPress,
        child: _card(false),
      );
    }

    return GestureDetector(
      onLongPress: onLongPress,
      child: TvFocusableAction(
        autofocus: autofocus,
        onPressed: onTap,
        onLongPress: onLongPress,
        builder: (context, focused) => _card(focused),
      ),
    );
  }

  Widget _card(bool focused) {
    if (isTv) {
      return AnimatedContainer(
        duration: const Duration(milliseconds: 160),
        transform: Matrix4.identity()
          ..scaleByDouble(
            focused ? 1.02 : 1.0,
            focused ? 1.02 : 1.0,
            focused ? 1.02 : 1.0,
            1,
          ),
        decoration: BoxDecoration(
          color: focused ? AppColors.accentBg : AppColors.card,
          borderRadius: BorderRadius.circular(16),
          border: Border.all(
            color: focused ? Colors.white : AppColors.border,
            width: focused ? 2.0 : 0.8,
          ),
          boxShadow: focused
              ? [
                  BoxShadow(
                    color: Colors.white.withValues(alpha: 0.16),
                    blurRadius: 18,
                    spreadRadius: 2,
                  ),
                  BoxShadow(
                    color: AppColors.accent.withValues(alpha: 0.22),
                    blurRadius: 24,
                  ),
                ]
              : [
                  BoxShadow(
                    color: Colors.black.withValues(alpha: 0.18),
                    blurRadius: 10,
                    offset: const Offset(0, 4),
                  ),
                ],
        ),
        child: Padding(
          padding: const EdgeInsets.all(8),
          child: Row(
            children: [
              ClipRRect(
                borderRadius: BorderRadius.circular(10),
                child: SizedBox(
                  width: 56,
                  height: 72,
                  child: CachedImage(url: item.imageUrl, fit: BoxFit.cover),
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 7,
                        vertical: 3,
                      ),
                      decoration: BoxDecoration(
                        color: focused
                            ? Colors.white.withValues(alpha: 0.18)
                            : AppColors.surface,
                        borderRadius: BorderRadius.circular(8),
                        border: Border.all(
                          color: focused
                              ? Colors.white.withValues(alpha: 0.55)
                              : AppColors.border,
                          width: 0.6,
                        ),
                      ),
                      child: Text(
                        item.type == 'series' ? 'SERIE' : 'PELICULA',
                        style: TextStyle(
                          color: focused ? Colors.white : AppColors.accent,
                          fontSize: 11.5,
                          fontWeight: FontWeight.w900,
                          letterSpacing: 0.8,
                        ),
                      ),
                    ),
                    const SizedBox(height: 7),
                    Text(
                      item.title,
                      style: TextStyle(
                        color: focused ? Colors.white : AppColors.textPrimary,
                        fontSize: 12.5,
                        fontWeight: focused ? FontWeight.w800 : FontWeight.w600,
                      ),
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                    ),
                    const SizedBox(height: 8),
                    ClipRRect(
                      borderRadius: BorderRadius.circular(3),
                      child: LinearProgressIndicator(
                        value: item.progress,
                        minHeight: 4,
                        backgroundColor: Colors.white24,
                        valueColor: const AlwaysStoppedAnimation(
                          AppColors.accent,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
              if (focused) ...[
                const SizedBox(width: 8),
                Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 7,
                    vertical: 4,
                  ),
                  decoration: BoxDecoration(
                    color: Colors.white,
                    borderRadius: BorderRadius.circular(8),
                  ),
                  child: const Text(
                    'OK',
                    style: TextStyle(
                      color: Colors.black,
                      fontSize: 11.5,
                      fontWeight: FontWeight.w900,
                    ),
                  ),
                ),
              ],
            ],
          ),
        ),
      );
    }

    return AnimatedContainer(
      duration: const Duration(milliseconds: 160),
      transform: Matrix4.identity()
        ..scaleByDouble(
          focused ? 1.03 : 1.0,
          focused ? 1.03 : 1.0,
          focused ? 1.03 : 1.0,
          1,
        ),
      decoration: BoxDecoration(
        color: AppColors.card,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(
          color: focused ? Colors.white : AppColors.border,
          width: focused ? 1.2 : 0.5,
        ),
        boxShadow: [
          BoxShadow(
            color: focused
                ? Colors.white.withValues(alpha: 0.10)
                : Colors.black.withValues(alpha: 0.18),
            blurRadius: focused ? 18 : 12,
            offset: const Offset(0, 6),
          ),
        ],
      ),
      child: Stack(
        children: [
          ClipRRect(
            borderRadius: BorderRadius.circular(14),
            child: CachedImage(
              url: item.imageUrl,
              width: 132,
              height: 188,
              fit: BoxFit.cover,
            ),
          ),
          Positioned(
            bottom: 0,
            left: 0,
            right: 0,
            child: Container(
              decoration: BoxDecoration(
                borderRadius: const BorderRadius.vertical(
                  bottom: Radius.circular(14),
                ),
                gradient: LinearGradient(
                  begin: Alignment.topCenter,
                  end: Alignment.bottomCenter,
                  colors: [
                    Colors.transparent,
                    Colors.black.withValues(alpha: 0.92),
                  ],
                ),
              ),
              padding: const EdgeInsets.fromLTRB(8, 20, 8, 8),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    item.title,
                    style: const TextStyle(
                      color: Colors.white,
                      fontSize: 11,
                      fontWeight: FontWeight.w600,
                    ),
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                  ),
                  const SizedBox(height: 6),
                  ClipRRect(
                    borderRadius: BorderRadius.circular(3),
                    child: LinearProgressIndicator(
                      value: item.progress,
                      minHeight: 4,
                      backgroundColor: Colors.white24,
                      valueColor: const AlwaysStoppedAnimation(
                        AppColors.accent,
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
          const Positioned(
            top: 8,
            right: 8,
            child: Icon(
              Icons.play_circle_fill,
              color: Colors.white70,
              size: 24,
            ),
          ),
        ],
      ),
    );
  }
}

class _WatchLaterCard extends StatefulWidget {
  final WatchLaterItem item;
  final bool isTv;
  final Future<void> Function() onTap;
  final VoidCallback onLongPress;

  const _WatchLaterCard({
    super.key,
    required this.item,
    required this.isTv,
    required this.onTap,
    required this.onLongPress,
  });

  @override
  State<_WatchLaterCard> createState() => _WatchLaterCardState();
}

class _WatchLaterCardState extends State<_WatchLaterCard> {
  final _focusNode = FocusNode(debugLabel: 'watch-later-card');
  WatchLaterItem get item => widget.item;
  bool get isTv => widget.isTv;

  Future<void> _open() async {
    _focusNode.requestFocus();
    await widget.onTap();
    if (!mounted) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || _focusNode.context == null) return;
      _focusNode.requestFocus();
      ensureTvFocusVisible(_focusNode.context!);
    });
  }

  @override
  void dispose() {
    _focusNode.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final content = TvFocusableAction(
      focusNode: _focusNode,
      ensureVisible: true,
      onPressed: () => unawaited(_open()),
      onLongPress: widget.onLongPress,
      builder: (context, focused) => AnimatedContainer(
        duration: const Duration(milliseconds: 150),
        transform: Matrix4.identity()
          ..scaleByDouble(focused ? 1.025 : 1, focused ? 1.025 : 1, 1, 1),
        decoration: BoxDecoration(
          color: focused ? AppColors.accent : AppColors.card,
          borderRadius: BorderRadius.circular(14),
          border: Border.all(
            color: focused ? Colors.white : AppColors.border,
            width: focused ? 2.5 : 0.8,
          ),
        ),
        clipBehavior: Clip.antiAlias,
        child: isTv
            ? Row(
                children: [
                  SizedBox(
                    width: 68,
                    height: double.infinity,
                    child: CachedImage(url: item.imageUrl, fit: BoxFit.cover),
                  ),
                  const SizedBox(width: 11),
                  Expanded(
                    child: Column(
                      mainAxisAlignment: MainAxisAlignment.center,
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          item.type == 'series' ? 'SERIE' : 'PELICULA',
                          style: TextStyle(
                            color: focused ? AppColors.bg : AppColors.accent,
                            fontSize: 11.5,
                            fontWeight: FontWeight.w900,
                            letterSpacing: 0.8,
                          ),
                        ),
                        const SizedBox(height: 6),
                        Text(
                          item.title,
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            color:
                                focused ? AppColors.bg : AppColors.textPrimary,
                            fontSize: 12.5,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                        if (item.rating.isNotEmpty) ...[
                          const SizedBox(height: 6),
                          Text(
                            '★ ${item.rating}',
                            style: TextStyle(
                              color: focused
                                  ? AppColors.bg
                                  : AppColors.textSecondary,
                              fontSize: 10.5,
                            ),
                          ),
                        ],
                      ],
                    ),
                  ),
                  Padding(
                    padding: const EdgeInsets.only(right: 10),
                    child: Icon(
                      Icons.bookmark_rounded,
                      color: focused ? AppColors.bg : AppColors.accent,
                      size: 22,
                    ),
                  ),
                ],
              )
            : Stack(
                fit: StackFit.expand,
                children: [
                  CachedImage(url: item.imageUrl, fit: BoxFit.cover),
                  const DecoratedBox(
                    decoration: BoxDecoration(
                      gradient: LinearGradient(
                        begin: Alignment.topCenter,
                        end: Alignment.bottomCenter,
                        colors: [Colors.transparent, Colors.black],
                        stops: [0.48, 1],
                      ),
                    ),
                  ),
                  Positioned(
                    left: 8,
                    right: 8,
                    bottom: 9,
                    child: Container(
                        padding: const EdgeInsets.all(6),
                        decoration: BoxDecoration(
                            color:
                                focused ? AppColors.accent : Colors.transparent,
                            borderRadius: BorderRadius.circular(8)),
                        child: Text(
                          item.title,
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            color: focused ? AppColors.bg : Colors.white,
                            fontSize: 12,
                            fontWeight: FontWeight.w700,
                          ),
                        )),
                  ),
                  Positioned(
                    top: 8,
                    right: 8,
                    child: Icon(
                      Icons.bookmark_rounded,
                      color: focused ? AppColors.bg : AppColors.accent,
                      size: 22,
                    ),
                  ),
                ],
              ),
      ),
    );

    return content;
  }
}

class _CardDef {
  final String label;
  final String sublabel;
  final IconData icon;
  final List<Color> colors;
  final VoidCallback onTap;
  final VoidCallback? onRefresh;
  final bool refreshing;
  final String? refreshLabel;

  const _CardDef({
    required this.label,
    required this.sublabel,
    required this.icon,
    required this.colors,
    required this.onTap,
    this.onRefresh,
    this.refreshing = false,
    this.refreshLabel,
  });
}

class _AccountPill extends StatelessWidget {
  final AppState state;
  const _AccountPill({required this.state});

  @override
  Widget build(BuildContext context) {
    return TopNavigationSurface(
      tooltip: 'Editar perfil',
      onPressed: () => _openProfiles(context),
      builder: (context, focused) => AnimatedContainer(
        duration: const Duration(milliseconds: 140),
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
        decoration: BoxDecoration(
          color: focused ? AppColors.accent : AppColors.card,
          borderRadius: BorderRadius.circular(24),
          border: Border.all(
            color: focused ? Colors.white : AppColors.border,
            width: focused ? 2.5 : 0.5,
          ),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (state.activeAccount != null)
              AccountAvatar(account: state.activeAccount!, size: 30)
            else
              Icon(Icons.person,
                  color: focused ? AppColors.bg : AppColors.accent, size: 24),
            const SizedBox(width: 8),
            ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 110),
              child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      state.activeAccount?.name ?? 'Cuenta',
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        color: focused ? AppColors.bg : AppColors.textPrimary,
                        fontSize: 13,
                        fontWeight: FontWeight.w500,
                      ),
                    ),
                    if (state.activeAccount != null) ...[
                      const SizedBox(height: 4),
                      AccountExpiryBadge(
                          account: state.activeAccount!, compact: true),
                    ]
                  ]),
            ),
            const SizedBox(width: 4),
            Icon(
              Icons.expand_more,
              color: focused ? AppColors.bg : AppColors.textHint,
              size: 16,
            ),
          ],
        ),
      ),
    );
  }

  void _openProfiles(BuildContext context) {
    editAccountProfile(context, state, account: state.activeAccount);
  }
}
