import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import '../config/device_mode.dart';
import '../models/models.dart';
import '../models/offline_download.dart';
import '../services/api_service.dart';
import '../services/offline_download_service.dart';
import '../services/recommendation_service.dart';
import '../state/app_state.dart';
import '../theme/app_theme.dart';
import '../widgets/common.dart';
import '../widgets/tv_controls.dart';
import '../widgets/tv_motion.dart';
import '../widgets/watch_later_button.dart';
import '../widgets/mobile_chrome.dart';
import 'player_screen.dart';

class VodDetailScreen extends StatefulWidget {
  final dynamic item;
  final ApiService api;
  final AppState appState;
  final WatchedItem? initialContinueItem;
  final VoidCallback? onSearch;

  const VodDetailScreen({
    super.key,
    required this.item,
    required this.api,
    required this.appState,
    this.initialContinueItem,
    this.onSearch,
  });

  @override
  State<VodDetailScreen> createState() => _VodDetailScreenState();
}

class _VodDetailScreenState extends State<VodDetailScreen> {
  final _downloads = OfflineDownloadService.instance;
  final ScrollController _scroll = ScrollController();
  final FocusNode _playFocus = FocusNode(debugLabel: 'vod-play');
  final _heroKey = GlobalKey();
  Map<String, dynamic>? _info;
  bool _loadingInfo = false;
  bool _autoContinueHandled = false;

  @override
  void initState() {
    super.initState();
    _fetchInfo();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _maybeAutoContinue();
    });
  }

  @override
  void dispose() {
    _scroll.dispose();
    _playFocus.dispose();
    super.dispose();
  }

  // En TV el control remoto (D-pad) no tiene celdas enfocables debajo del
  // boton Reproducir, asi que sin esto la sinopsis larga queda cortada e
  // inalcanzable. Aqui, cuando el foco no puede bajar/subir mas, se desplaza
  // la vista con las flechas; si ya no hay a donde desplazar, se devuelve
  // "ignored" para que el foco pueda moverse normalmente entre botones.
  KeyEventResult _handleTvScroll(FocusNode node, KeyEvent event) {
    if (event is! KeyDownEvent && event is! KeyRepeatEvent) {
      return KeyEventResult.ignored;
    }
    if (!_scroll.hasClients) return KeyEventResult.ignored;
    const step = 240.0;
    final key = event.logicalKey;
    double? target;
    if (key == LogicalKeyboardKey.arrowDown) {
      target = _scroll.offset + step;
    } else if (key == LogicalKeyboardKey.arrowUp) {
      target = _scroll.offset - step;
    }
    if (target == null) return KeyEventResult.ignored;
    final max = _scroll.position.maxScrollExtent;
    final clamped = target.clamp(0.0, max);
    if ((clamped - _scroll.offset).abs() < 1.0) {
      return KeyEventResult.ignored;
    }
    _scroll.animateTo(
      clamped,
      duration: const Duration(milliseconds: 180),
      curve: Curves.easeOut,
    );
    return KeyEventResult.handled;
  }

  Future<void> _fetchInfo() async {
    final id = '${widget.item["stream_id"]}';
    final cacheKey = 'vod_info_$id';
    final cached = widget.appState.getAccountCache(
      widget.api.account,
      cacheKey,
      allowExpired: true,
    );
    final cachedInfo =
        cached != null && cached.isNotEmpty && cached.first is Map
            ? Map<String, dynamic>.from(cached.first as Map)
            : null;
    if (cachedInfo != null) {
      setState(() {
        _info = cachedInfo;
        _loadingInfo = false;
      });
      if (widget.appState.isAccountCacheFresh(widget.api.account, cacheKey)) {
        return;
      }
    } else {
      setState(() => _loadingInfo = true);
    }

    final info = await widget.api.getVodInfo(id);
    if (info != null) {
      widget.appState.setAccountCache(widget.api.account, cacheKey, [info]);
    }
    if (mounted) {
      setState(() {
        _info = info ?? cachedInfo;
        _loadingInfo = false;
      });
    }
    // The response is already usable. Disk persistence must not postpone the
    // first metadata/episode frame behind a catalog write queued elsewhere.
    if (info != null) await widget.appState.flushPersistentCache();
  }

  void _maybeAutoContinue() {
    final item = widget.initialContinueItem;
    if (_autoContinueHandled || item == null || !mounted) return;
    _autoContinueHandled = true;
    _continueWatching(item);
  }

  void _play() {
    _openPlayer(
      id: _vodId,
      title: _vodTitle,
      streamUrl: _vodUrl,
      imageUrl: _vodCover,
    );
  }

  void _continueWatching(WatchedItem item) {
    _openPlayer(
      id: item.id,
      title: item.title,
      streamUrl: item.streamUrl,
      imageUrl: item.imageUrl,
      resumePositionSeconds: item.progressSeconds,
    );
  }

  void _openPlayer({
    required String id,
    required String title,
    required String streamUrl,
    required String imageUrl,
    int resumePositionSeconds = 0,
    bool includeRecommendations = true,
  }) {
    final playlist = includeRecommendations
        ? RecommendationService.buildMoviePlaylist(
            current: <String, dynamic>{
              ...Map<String, dynamic>.from(widget.item as Map),
              'stream_id': id,
              'name': title,
              'stream_icon': imageUrl,
              'stream_url': streamUrl,
            },
            api: widget.api,
            state: widget.appState,
            resumeSeconds: resumePositionSeconds,
          )
        : <Map<String, String>>[
            {'id': id, 'title': title, 'url': streamUrl, 'imageUrl': imageUrl},
          ];
    final playlistIndex = playlist.indexWhere((entry) => entry['id'] == id);
    Navigator.push(
      context,
      MaterialPageRoute(
        builder: (_) => PlayerScreen(
          title: title,
          primaryUrl: streamUrl,
          isLive: false,
          itemId: id,
          itemType: 'vod',
          appState: widget.appState,
          resumePositionSeconds: resumePositionSeconds,
          playlist: playlist,
          playlistIndex: playlistIndex < 0 ? 0 : playlistIndex,
        ),
      ),
    );
  }

  Future<void> _downloadVod() async {
    if (!DeviceMode.supportsOfflineDownloads) return;
    try {
      await _downloads.startDownload(
        type: 'vod',
        contentId: _vodId,
        title: _vodTitle,
        imageUrl: _vodCover,
        sourceUrl: _vodUrl,
        accountKey: widget.api.account.accountKey,
      );
      _showSnack('Descarga lista');
    } on OfflineDownloadException catch (e) {
      _showSnack(e.message);
    } on UnsupportedError catch (e) {
      _showSnack(
        e.message?.toString() ?? 'Este formato aun no se puede descargar',
      );
    } catch (_) {
      _showSnack('No se pudo descargar esta pelicula');
    }
  }

  void _playOffline(OfflineDownloadItem item) {
    if (!DeviceMode.supportsOfflineDownloads) return;
    final url = _downloads.playbackUrl(item);
    if (url == null) {
      _showSnack('La descarga todavia no esta lista');
      return;
    }

    _openPlayer(
      id: item.contentId,
      title: item.title,
      streamUrl: url,
      imageUrl: item.imageUrl,
      includeRecommendations: false,
    );
  }

  Future<void> _toggleWatchLater() async {
    final added = await widget.appState.toggleWatchLater(
      WatchLaterItem(
        id: _vodId,
        title: _vodTitle,
        imageUrl: _vodCover,
        type: 'vod',
        accountKey: widget.api.account.continueAccountKey,
        categoryId: '${widget.item['category_id'] ?? ''}',
        containerExtension: '${widget.item['container_extension'] ?? 'mp4'}',
        rating: '${(_info?['info'] as Map?)?['rating'] ?? ''}',
        addedAt: DateTime.now(),
      ),
    );
    if (!mounted) return;
    _showSnack(added ? 'Agregada a Mi lista' : 'Quitada de Mi lista');
  }

  void _showSnack(String message) {
    if (!mounted) return;
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(message)));
  }

  String get _vodId => '${widget.item['stream_id']}';

  String get _vodTitle => widget.item['name']?.toString() ?? 'Pelicula';

  String get _vodCover => widget.item['stream_icon']?.toString() ?? '';

  String get _vodUrl {
    final ext = (widget.item['container_extension'] ?? 'mp4').toString();
    return widget.api.vodUrl(_vodId, ext);
  }

  void _returnToTop() {
    if (!_scroll.hasClients) return;
    _scroll.animateTo(0,
        duration: const Duration(milliseconds: 180), curve: Curves.easeOut);
    _playFocus.requestFocus();
  }

  void _revealHero({bool fromToolbar = false}) {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || !_scroll.hasClients || _scroll.offset < 1) return;
      final hero = _heroKey.currentContext?.findRenderObject();
      if (!fromToolbar &&
          hero is RenderBox &&
          hero.size.height > _scroll.position.viewportDimension) {
        return;
      }
      _scroll.animateTo(0,
          duration: const Duration(milliseconds: 160), curve: Curves.easeOut);
    });
  }

  @override
  Widget build(BuildContext context) {
    final isTv = !DeviceMode.isDesktopPlatform && DeviceMode.isTv(context);
    final info = _info?['info'] as Map? ?? {};
    final cover = [info['cover_big'], info['movie_image'], _vodCover]
        .map((value) => value?.toString().trim() ?? '')
        .firstWhere((value) => value.isNotEmpty, orElse: () => '');
    final plot = info['plot']?.toString() ?? '';
    final cast = info['cast']?.toString() ?? '';
    final director = info['director']?.toString() ?? '';
    final year = info['releasedate']?.toString().split('-').first ?? '';
    final rating = info['rating']?.toString() ?? '';
    final genre = info['genre']?.toString() ?? '';
    final duration = info['duration']?.toString() ?? '';
    final continueItem = widget.appState.getContinueWatching(_vodId, 'vod');

    final screen = Scaffold(
      backgroundColor: AppColors.bg,
      appBar: ContentDetailToolbar(
        appState: widget.appState,
        account: widget.api.account,
        onSearch: widget.onSearch,
        onFocusEntered: () => _revealHero(fromToolbar: true),
      ),
      body: Focus(
        canRequestFocus: false,
        skipTraversal: true,
        onKeyEvent: isTv ? _handleTvScroll : null,
        child: CustomScrollView(
          key: const ValueKey('vod-detail-scroll'),
          controller: _scroll,
          cacheExtent: DeviceMode.isLowResourceDevice ? 120 : 240,
          slivers: [
            SliverToBoxAdapter(
              child: TvEnter(
                active: isTv,
                child: ContentDetailHero(
                  key: _heroKey,
                  onFocusEntered: _revealHero,
                  title: _vodTitle,
                  posterUrl: cover,
                  backdropUrl: contentBackdrop(info, fallback: cover),
                  metadata: [
                    year,
                    if (rating.isNotEmpty) '★ $rating',
                    genre,
                    duration
                  ],
                  actions: [
                    SizedBox(
                      width: 190,
                      child: TvFocusButton(
                        onPressed: _play,
                        focusNode: _playFocus,
                        icon: Icons.play_arrow_rounded,
                        label: 'Reproducir',
                        filled: true,
                        autofocus: isTv,
                      ),
                    ),
                    if (continueItem != null &&
                        continueItem.progressSeconds > 0)
                      SizedBox(
                        width: 210,
                        child: TvFocusButton(
                          onPressed: () => _continueWatching(continueItem),
                          icon: Icons.play_circle_outline_rounded,
                          label: 'Continuar viendo',
                        ),
                      ),
                    SizedBox(
                      width: 220,
                      height: 50,
                      child: WatchLaterButton(
                        state: widget.appState,
                        account: widget.api.account,
                        type: 'vod',
                        id: _vodId,
                        onPressed: _toggleWatchLater,
                      ),
                    ),
                    if (DeviceMode.supportsOfflineDownloads)
                      SizedBox(
                        width: 220,
                        child: _DownloadVodButton(
                          service: _downloads,
                          accountKey: widget.api.account.accountKey,
                          contentId: _vodId,
                          onDownload: _downloadVod,
                          onPlayOffline: _playOffline,
                        ),
                      ),
                  ],
                ),
              ),
            ),
            SliverToBoxAdapter(
              child: Padding(
                padding: const EdgeInsets.fromLTRB(24, 12, 24, 32),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    if (_loadingInfo)
                      const LinearProgressIndicator(minHeight: 2),
                    if (plot.isNotEmpty) ...[
                      const Text('Sinopsis',
                          style: TextStyle(
                              color: AppColors.textPrimary,
                              fontSize: 20,
                              fontWeight: FontWeight.w700)),
                      const SizedBox(height: 12),
                      ContentSynopsis(text: plot, onKeyEvent: _handleTvScroll),
                    ],
                    if (director.isNotEmpty) ...[
                      const SizedBox(height: 20),
                      _detailRow('Director', director),
                    ],
                    if (cast.isNotEmpty) ...[
                      const SizedBox(height: 12),
                      _detailRow('Reparto', cast),
                    ],
                    const SizedBox(height: 24),
                    SizedBox(
                      width: 190,
                      child: TvFocusButton(
                        onPressed: _returnToTop,
                        icon: Icons.vertical_align_top_rounded,
                        label: 'Volver arriba',
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
    );
    return isTv
        ? TvMotionScope(child: screen)
        : MobileChromeScope(child: screen);
  }

  Widget _detailRow(String label, String value) => RichText(
        text: TextSpan(
          style: TextStyle(
              fontSize: 16,
              height: 1.5,
              fontFamily: MobileUi.isActive(context) ? 'Roboto' : null),
          children: [
            TextSpan(
              text: '$label: ',
              style: const TextStyle(
                color: AppColors.textSecondary,
                fontWeight: FontWeight.w600,
              ),
            ),
            TextSpan(
              text: value,
              style: TextStyle(
                  color: MobileUi.isActive(context)
                      ? AppColors.textSecondary
                      : AppColors.textHint),
            ),
          ],
        ),
      );
}

class _DownloadVodButton extends StatelessWidget {
  final OfflineDownloadService service;
  final String accountKey;
  final String contentId;
  final Future<void> Function() onDownload;
  final void Function(OfflineDownloadItem item) onPlayOffline;

  const _DownloadVodButton({
    required this.service,
    required this.accountKey,
    required this.contentId,
    required this.onDownload,
    required this.onPlayOffline,
  });

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: service,
      builder: (context, _) {
        final item = service.find('vod', contentId, accountKey: accountKey);
        final isDownloading = item?.isPending ?? false;
        final isCompleted = item?.isCompleted ?? false;
        final isFailed = item?.isFailed ?? false;

        final label = isCompleted
            ? 'Ver sin internet'
            : item?.isQueued == true
                ? 'En cola'
                : isDownloading
                    ? 'Descargando ${item!.progressLabel}'
                    : isFailed
                        ? 'Reintentar descarga'
                        : 'Descargar';

        return SizedBox(
          height: 52,
          width: double.infinity,
          child: TvFocusButton(
            onPressed: isDownloading
                ? null
                : isCompleted
                    ? () => onPlayOffline(item!)
                    : onDownload,
            icon: isCompleted
                ? Icons.offline_pin_rounded
                : isFailed
                    ? Icons.refresh_rounded
                    : Icons.download_for_offline_outlined,
            label: label,
          ),
        );
      },
    );
  }
}
