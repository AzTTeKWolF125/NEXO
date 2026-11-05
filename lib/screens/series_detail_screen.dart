import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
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

class SeriesDetailScreen extends StatefulWidget {
  final ApiService api;
  final AppState appState;
  final String seriesId;
  final String title;
  final String coverUrl;
  final WatchedItem? initialContinueItem;
  final VoidCallback? onSearch;
  final OfflineDownloadService? downloads;

  const SeriesDetailScreen({
    super.key,
    required this.api,
    required this.appState,
    required this.seriesId,
    required this.title,
    required this.coverUrl,
    this.initialContinueItem,
    this.onSearch,
    this.downloads,
  });

  @override
  State<SeriesDetailScreen> createState() => _SeriesDetailScreenState();
}

class _SeriesDetailScreenState extends State<SeriesDetailScreen> {
  late final OfflineDownloadService _downloads;
  final _scroll = ScrollController();
  final _playFocus = FocusNode(debugLabel: 'series-play');
  final _seasonFocus = FocusNode(debugLabel: 'series-season');
  final _firstEpisodeFocus = FocusNode(debugLabel: 'series-first-episode');
  final _heroKey = GlobalKey();
  final _episodesHeadingKey = GlobalKey();
  Map? _data;
  bool _loading = true;
  bool _seasonDownloading = false;
  bool _autoContinueHandled = false;
  String? _selectedSeason;

  @override
  void initState() {
    super.initState();
    _downloads = widget.downloads ?? OfflineDownloadService.instance;
    _loadInfo();
  }

  @override
  void dispose() {
    _scroll.dispose();
    _playFocus.dispose();
    _seasonFocus.dispose();
    _firstEpisodeFocus.dispose();
    super.dispose();
  }

  KeyEventResult _handleTvScroll(FocusNode node, KeyEvent event) {
    if (event is! KeyDownEvent && event is! KeyRepeatEvent) {
      return KeyEventResult.ignored;
    }
    if (!_scroll.hasClients) return KeyEventResult.ignored;
    final direction = event.logicalKey == LogicalKeyboardKey.arrowDown
        ? 1
        : event.logicalKey == LogicalKeyboardKey.arrowUp
            ? -1
            : 0;
    if (direction == 0) return KeyEventResult.ignored;
    final render = node.context?.findRenderObject();
    if (render is! RenderBox || !render.hasSize) return KeyEventResult.ignored;
    final viewport = RenderAbstractViewport.maybeOf(render);
    if (viewport == null ||
        render.size.height <= _scroll.position.viewportDimension) {
      return KeyEventResult.ignored;
    }
    final start = viewport
        .getOffsetToReveal(render, 0)
        .offset
        .clamp(0.0, _scroll.position.maxScrollExtent);
    final end = viewport
        .getOffsetToReveal(render, 1)
        .offset
        .clamp(start, _scroll.position.maxScrollExtent);
    final target = (_scroll.offset + direction * 220).clamp(start, end);
    if ((target - _scroll.offset).abs() < 1) return KeyEventResult.ignored;
    _scroll.animateTo(target,
        duration: const Duration(milliseconds: 160), curve: Curves.easeOut);
    return KeyEventResult.handled;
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
      // Large accessibility text may make the whole hero taller than the
      // viewport; its focused action still uses normal ensureVisible behavior.
      if (!fromToolbar &&
          hero is RenderBox &&
          hero.size.height > _scroll.position.viewportDimension) {
        return;
      }
      _scroll.animateTo(0,
          duration: const Duration(milliseconds: 160), curve: Curves.easeOut);
    });
  }

  Future<void> _chooseSeason(List<String> seasons) async {
    final currentOptionKey = GlobalKey();
    final selected = await showDialog<String>(
      context: context,
      builder: (dialogContext) {
        WidgetsBinding.instance.addPostFrameCallback((_) async {
          final currentOption = currentOptionKey.currentContext;
          if (currentOption != null && currentOption.mounted) {
            await Scrollable.ensureVisible(currentOption, alignment: 0.5);
          }
        });
        return Dialog(
          backgroundColor: AppColors.surface,
          shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(16),
              side: const BorderSide(color: AppColors.accent)),
          child: SizedBox(
            width: 360,
            height: (MediaQuery.sizeOf(dialogContext).height * 0.72)
                .clamp(260.0, 560.0),
            child: Column(children: [
              const Padding(
                padding: EdgeInsets.all(20),
                child: Text('Seleccionar temporada',
                    style: TextStyle(
                        color: AppColors.textPrimary,
                        fontSize: 20,
                        fontWeight: FontWeight.w700)),
              ),
              Expanded(
                child: SingleChildScrollView(
                  child: Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 12),
                    child: Column(children: [
                      for (final season in seasons)
                        Padding(
                          key: season == _selectedSeason
                              ? currentOptionKey
                              : null,
                          padding: const EdgeInsets.only(bottom: 6),
                          child: TextButton(
                            key: ValueKey('season-option-$season'),
                            autofocus: season == _selectedSeason,
                            style: topNavigationButtonStyle(
                                    foreground: season == _selectedSeason
                                        ? AppColors.accent
                                        : AppColors.textPrimary)
                                .copyWith(
                                    minimumSize: const WidgetStatePropertyAll(
                                        Size(double.infinity, 52))),
                            onPressed: () =>
                                Navigator.pop(dialogContext, season),
                            child: Row(children: [
                              Expanded(child: Text('Temporada $season')),
                              if (season == _selectedSeason)
                                const Icon(Icons.check_rounded),
                            ]),
                          ),
                        ),
                    ]),
                  ),
                ),
              ),
              Padding(
                padding: const EdgeInsets.all(12),
                child: TextButton(
                  style: topNavigationButtonStyle(),
                  onPressed: () => Navigator.pop(dialogContext),
                  child: const Text('Cancelar'),
                ),
              ),
            ]),
          ),
        );
      },
    );
    if (!mounted) return;
    if (selected != null) {
      setState(() => _selectedSeason = selected);
      WidgetsBinding.instance.addPostFrameCallback((_) async {
        final heading = _episodesHeadingKey.currentContext;
        if (!mounted || heading == null) return;
        await Scrollable.ensureVisible(heading,
            alignment: 0,
            duration: const Duration(milliseconds: 180),
            curve: Curves.easeOut);
        if (!mounted) return;
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted && _firstEpisodeFocus.context != null) {
            _firstEpisodeFocus.requestFocus();
          }
        });
      });
      return;
    }
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _seasonFocus.requestFocus();
    });
  }

  Future<void> _loadInfo() async {
    final cacheKey = 'series_info_${widget.seriesId}';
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
      if (mounted) {
        setState(() {
          _data = cachedInfo;
          _loading = false;
        });
        _maybeAutoContinue(cachedInfo);
      }
      if (widget.appState.isAccountCacheFresh(widget.api.account, cacheKey)) {
        return;
      }
    }

    final info = await widget.api.getSeriesInfo(widget.seriesId);
    if (info != null) {
      widget.appState.setAccountCache(widget.api.account, cacheKey, [info]);
    }
    if (mounted) {
      setState(() {
        _data = info ?? cachedInfo;
        _loading = false;
      });
      _maybeAutoContinue(info ?? cachedInfo);
    }
    // The response is already usable. Disk persistence must not postpone the
    // first metadata/episode frame behind a catalog write queued elsewhere.
    if (info != null) await widget.appState.flushPersistentCache();
  }

  void _maybeAutoContinue(Map<String, dynamic>? info) {
    final item = widget.initialContinueItem;
    if (_autoContinueHandled || item == null || !mounted) return;
    _autoContinueHandled = true;

    final episodes = info?['episodes'] as Map?;
    if (episodes != null) {
      for (final entry in episodes.entries) {
        final seasonKey = '${entry.key}';
        final seasonEpisodes = entry.value as List? ?? const [];
        final index = seasonEpisodes.indexWhere(
          (ep) => '${ep['id']}' == item.id,
        );
        if (index >= 0) {
          setState(() => _selectedSeason = seasonKey);
          WidgetsBinding.instance.addPostFrameCallback((_) {
            if (mounted) {
              _playEpisode(
                seasonEpisodes,
                index,
                resumePositionSeconds: item.progressSeconds,
              );
            }
          });
          return;
        }
      }
    }

    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) {
        _continueWatchingSeries(item, episodes);
      }
    });
  }

  List<String> _sortedSeasonKeys(Map episodes) {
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

  Map<String, String> _episodePlaylistItem(
    dynamic ep, {
    required String seasonKey,
    String? parentId,
    String? parentTitle,
    String? coverUrl,
  }) {
    final resolvedParentId = parentId ?? widget.seriesId;
    final resolvedParentTitle = parentTitle ?? widget.title;
    final resolvedCoverUrl = coverUrl ?? widget.coverUrl;
    final epId = ep['id'];
    final ext = (ep['container_extension'] ?? 'mp4').toString();
    final epTitle = ep['title']?.toString() ?? 'Episodio $epId';
    final epNum = ep['episode_num']?.toString() ?? '';
    final stillPath =
        ep['info']?['movie_image']?.toString() ?? resolvedCoverUrl;
    final saved = widget.appState.getContinueWatching('$epId', 'series');

    return {
      'id': '$epId',
      'title': '$resolvedParentTitle · $epTitle',
      'url': widget.api.seriesUrl(epId, ext),
      'imageUrl': stillPath,
      'parentId': resolvedParentId,
      'parentTitle': resolvedParentTitle,
      'itemType': 'series',
      'seasonKey': seasonKey,
      'seasonTitle': 'Temporada $seasonKey',
      'episodeTitle': epTitle,
      if (saved != null && saved.parentId == resolvedParentId)
        'resumeSeconds': '${saved.progressSeconds}',
      if (epNum.isNotEmpty) 'episodeNumber': epNum,
    };
  }

  List<Map<String, String>> _buildSeasonPlaylist(
    List seasonEpisodes, {
    required String seasonKey,
    String? parentId,
    String? parentTitle,
    String? coverUrl,
  }) {
    return seasonEpisodes
        .map<Map<String, String>>(
          (ep) => _episodePlaylistItem(
            ep,
            seasonKey: seasonKey,
            parentId: parentId,
            parentTitle: parentTitle,
            coverUrl: coverUrl,
          ),
        )
        .toList();
  }

  List<Map<String, String>> _buildSeriesPlaylist(
    Map episodes, {
    String? parentId,
    String? parentTitle,
    String? coverUrl,
  }) {
    final playlist = <Map<String, String>>[];
    for (final seasonKey in _sortedSeasonKeys(episodes)) {
      final seasonEpisodes = episodes[seasonKey] as List? ?? const [];
      playlist.addAll(
        _buildSeasonPlaylist(
          seasonEpisodes,
          seasonKey: seasonKey,
          parentId: parentId,
          parentTitle: parentTitle,
          coverUrl: coverUrl,
        ),
      );
    }
    return playlist;
  }

  List<Map<String, String>> _seriesRecommendations(Map current) {
    return RecommendationService.buildSeriesRecommendations(
      current: current,
      api: widget.api,
      state: widget.appState,
    );
  }

  Map _currentSeriesRecommendationSource() {
    return _catalogItem ??
        <String, dynamic>{
          'series_id': widget.seriesId,
          'name': widget.title,
          'cover': widget.coverUrl,
          'rating': (_data?['info'] as Map?)?['rating'],
        };
  }

  void _playEpisode(
    List seasonEpisodes,
    int index, {
    int resumePositionSeconds = 0,
  }) {
    final ep = seasonEpisodes[index];
    final epId = ep['id'];
    final ext = (ep['container_extension'] ?? 'mp4').toString();
    final epUrl = widget.api.seriesUrl(epId, ext);
    final epTitle = ep['title']?.toString() ?? 'Episodio $epId';

    final episodes = _data?['episodes'] as Map?;
    final playlist = episodes != null
        ? _buildSeriesPlaylist(episodes)
        : _buildSeasonPlaylist(
            seasonEpisodes,
            seasonKey: _selectedSeason ?? '1',
          );
    playlist.addAll(
      _seriesRecommendations(_currentSeriesRecommendationSource()),
    );
    final playlistIndex = playlist.indexWhere((item) => item['id'] == '$epId');

    Navigator.push(
      context,
      MaterialPageRoute(
        builder: (_) => PlayerScreen(
          title: '${widget.title} · $epTitle',
          primaryUrl: epUrl,
          isLive: false,
          itemId: '$epId',
          itemType: 'series',
          appState: widget.appState,
          resumePositionSeconds: resumePositionSeconds,
          playlist: playlist,
          playlistIndex: playlistIndex >= 0 ? playlistIndex : index,
          onEndRecommendationSelected: _playRecommendedSeries,
        ),
      ),
    );
  }

  void _continueWatchingSeries(WatchedItem item, Map? episodes) {
    if (episodes != null) {
      for (final seasonKey in _sortedSeasonKeys(episodes)) {
        final seasonEpisodes = episodes[seasonKey] as List? ?? const [];
        final index = seasonEpisodes.indexWhere(
          (ep) => '${ep['id']}' == item.id,
        );
        if (index >= 0) {
          setState(() => _selectedSeason = seasonKey);
          _playEpisode(
            seasonEpisodes,
            index,
            resumePositionSeconds: item.progressSeconds,
          );
          return;
        }
      }
    }

    Navigator.push(
      context,
      MaterialPageRoute(
        builder: (_) => PlayerScreen(
          title: item.title,
          primaryUrl: item.streamUrl,
          isLive: false,
          itemId: item.id,
          itemType: 'series',
          appState: widget.appState,
          resumePositionSeconds: item.progressSeconds,
          playlist: [
            {
              'id': item.id,
              'title': item.title,
              'url': item.streamUrl,
              'imageUrl': item.imageUrl,
              'itemType': 'series',
              if (item.parentId != null) 'parentId': item.parentId!,
              if (item.parentTitle != null) 'parentTitle': item.parentTitle!,
            },
            ..._seriesRecommendations(_currentSeriesRecommendationSource()),
          ],
          onEndRecommendationSelected: _playRecommendedSeries,
        ),
      ),
    );
  }

  Map? _catalogItemForSeries(String seriesId) {
    final catalog = widget.appState.getAccountCache(
          widget.api.account,
          'series',
          allowExpired: true,
        ) ??
        const [];
    for (final item in catalog) {
      if (item is Map && '${item['series_id'] ?? ''}' == seriesId) {
        return item;
      }
    }
    return null;
  }

  Future<Map<String, dynamic>?> _loadSeriesInfo(String seriesId) async {
    final cacheKey = 'series_info_$seriesId';
    final cached = widget.appState.getAccountCache(
      widget.api.account,
      cacheKey,
      allowExpired: true,
    );
    final cachedInfo =
        cached != null && cached.isNotEmpty && cached.first is Map
            ? Map<String, dynamic>.from(cached.first as Map)
            : null;
    if (cachedInfo != null &&
        widget.appState.isAccountCacheFresh(widget.api.account, cacheKey)) {
      return cachedInfo;
    }

    final remote = await widget.api.getSeriesInfo(seriesId);
    if (remote != null) {
      widget.appState.setAccountCache(widget.api.account, cacheKey, [remote]);
      await widget.appState.flushPersistentCache();
      return Map<String, dynamic>.from(remote);
    }
    return cachedInfo;
  }

  Future<void> _playRecommendedSeries(
    Map<String, String> recommendation,
  ) async {
    final seriesId =
        (recommendation['seriesId'] ?? recommendation['parentId'] ?? '').trim();
    if (seriesId.isEmpty) return;

    final info = await _loadSeriesInfo(seriesId);
    if (!mounted) return;
    final episodes = info?['episodes'] as Map?;
    if (episodes == null || episodes.isEmpty) {
      _showSnack('No se encontraron episodios disponibles');
      return;
    }

    final catalog = _catalogItemForSeries(seriesId);
    final title = (recommendation['parentTitle'] ??
            recommendation['title'] ??
            catalog?['name']?.toString() ??
            'Serie')
        .trim();
    final coverUrl = (recommendation['imageUrl'] ??
            catalog?['cover']?.toString() ??
            info?['info']?['cover']?.toString() ??
            '')
        .trim();
    final playlist = _buildSeriesPlaylist(
      episodes,
      parentId: seriesId,
      parentTitle: title,
      coverUrl: coverUrl,
    );
    if (playlist.isEmpty) {
      _showSnack('No se encontraron episodios disponibles');
      return;
    }
    playlist.addAll(
      _seriesRecommendations(
        catalog ??
            <String, dynamic>{
              'series_id': seriesId,
              'name': title,
              'cover': coverUrl,
            },
      ),
    );
    final first = playlist.first;

    await Navigator.of(context).pushReplacement(
      MaterialPageRoute(
        builder: (_) => PlayerScreen(
          title: first['title'] ?? title,
          primaryUrl: first['url'] ?? '',
          isLive: false,
          itemId: first['id'],
          itemType: 'series',
          appState: widget.appState,
          playlist: playlist,
          onEndRecommendationSelected: _playRecommendedSeries,
        ),
      ),
    );
  }

  Future<void> _downloadEpisode(dynamic ep) async {
    if (!DeviceMode.supportsOfflineDownloads) return;
    final epId = '${ep['id']}';
    final epTitle = ep['title']?.toString() ?? 'Episodio $epId';
    final still = ep['info']?['movie_image']?.toString() ?? widget.coverUrl;

    try {
      await _downloads.startDownload(
        type: 'series',
        contentId: epId,
        title: '${widget.title} - $epTitle',
        imageUrl: still,
        sourceUrl: _episodeUrl(ep),
        accountKey: widget.api.account.accountKey,
        episodeNumber: int.tryParse('${ep['episode_num'] ?? ''}'),
        seasonNumber: int.tryParse(_selectedSeason ?? ''),
        parentId: widget.seriesId,
        parentTitle: widget.title,
        seasonTitle: _seasonTitle,
        parentImageUrl: widget.coverUrl,
      );
      _showSnack('Descarga lista');
    } on OfflineDownloadException catch (e) {
      _showSnack(e.message);
    } on UnsupportedError catch (e) {
      _showSnack(
        e.message?.toString() ?? 'Este formato aun no se puede descargar',
      );
    } catch (_) {
      _showSnack('No se pudo descargar este episodio');
    }
  }

  Future<void> _downloadSeason(List seasonEpisodes) async {
    if (!DeviceMode.supportsOfflineDownloads ||
        _seasonDownloading ||
        seasonEpisodes.isEmpty) return;

    final seasonTitle = _seasonTitle;
    final seasonNumber = int.tryParse(_selectedSeason ?? '');
    final episodeSnapshot = List<dynamic>.of(seasonEpisodes, growable: false);
    setState(() => _seasonDownloading = true);
    _showSnack('Descargando $seasonTitle. Puedes ver el avance en Descargas.');

    var completed = 0;
    var failed = 0;
    String? firstError;

    // Register the whole season immediately. The download service owns the
    // bounded queue, so leaving this screen cannot lose the remaining list.
    await Future.wait(episodeSnapshot.map((ep) async {
      final epId = '${ep['id']}';
      final epTitle = ep['title']?.toString() ?? 'Episodio $epId';
      final still = ep['info']?['movie_image']?.toString() ?? widget.coverUrl;

      try {
        await _downloads.startDownload(
          type: 'series',
          contentId: epId,
          title: '${widget.title} - $epTitle',
          imageUrl: still,
          sourceUrl: _episodeUrl(ep),
          accountKey: widget.api.account.accountKey,
          episodeNumber: int.tryParse('${ep['episode_num'] ?? ''}'),
          seasonNumber: seasonNumber,
          parentId: widget.seriesId,
          parentTitle: widget.title,
          seasonTitle: seasonTitle,
          parentImageUrl: widget.coverUrl,
        );
        completed++;
      } on OfflineDownloadException catch (e) {
        failed++;
        firstError ??= e.message;
      } catch (e) {
        failed++;
        firstError ??= 'No se pudo descargar un episodio.';
      }
    }));

    if (!mounted) return;
    setState(() => _seasonDownloading = false);

    if (failed == 0) {
      _showSnack('$seasonTitle descargada: $completed episodios listos');
    } else {
      _showSnack(
        '$seasonTitle: $completed listos, $failed con error. ${firstError ?? ''}',
      );
    }
  }

  void _playOfflineEpisode(OfflineDownloadItem item) {
    if (!DeviceMode.supportsOfflineDownloads) return;
    final url = _downloads.playbackUrl(item);
    if (url == null) {
      _showSnack('La descarga todavia no esta lista');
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
          itemType: 'series',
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

  String _episodeUrl(dynamic ep) {
    final epId = ep['id'];
    final ext = (ep['container_extension'] ?? 'mp4').toString();
    return widget.api.seriesUrl(epId, ext);
  }

  String get _seasonTitle {
    final season = _selectedSeason;
    if (season == null || season.trim().isEmpty) return 'Temporada';
    return 'Temporada $season';
  }

  Map? get _catalogItem {
    final catalog = widget.appState.getAccountCache(
          widget.api.account,
          'series',
          allowExpired: true,
        ) ??
        const [];
    for (final item in catalog) {
      if (item is Map && '${item['series_id'] ?? ''}' == widget.seriesId) {
        return item;
      }
    }
    return null;
  }

  Future<void> _toggleWatchLater() async {
    final catalog = _catalogItem;
    final info = _data?['info'] as Map?;
    final added = await widget.appState.toggleWatchLater(
      WatchLaterItem(
        id: widget.seriesId,
        title: widget.title,
        imageUrl: widget.coverUrl,
        type: 'series',
        accountKey: widget.api.account.continueAccountKey,
        categoryId: '${catalog?['category_id'] ?? ''}',
        rating: '${info?['rating'] ?? catalog?['rating'] ?? ''}',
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

  String _continueButtonLabel(WatchedItem? item, Map? episodes) {
    if (item == null || episodes == null) return 'Continuar viendo';
    for (final seasonKey in _sortedSeasonKeys(episodes)) {
      final seasonEpisodes = episodes[seasonKey] as List? ?? const [];
      final index = seasonEpisodes.indexWhere((ep) => '${ep['id']}' == item.id);
      if (index < 0) continue;

      final episode = seasonEpisodes[index];
      final number = '${episode['episode_num'] ?? index + 1}'.trim();
      return 'Continuar T$seasonKey-E$number';
    }
    return 'Continuar viendo';
  }

  @override
  Widget build(BuildContext context) {
    final isTv = !DeviceMode.isDesktopPlatform && DeviceMode.isTv(context);
    final info = (_data?['info'] as Map?) ?? {};
    final episodes = _data?['episodes'] as Map?;
    final seasons = episodes == null ? <String>[] : _sortedSeasonKeys(episodes);
    if (!seasons.contains(_selectedSeason)) {
      _selectedSeason = seasons.isNotEmpty ? seasons.first : null;
    }
    final currentEpisodes = (_selectedSeason != null && episodes != null)
        ? (episodes[_selectedSeason] as List? ?? [])
        : <dynamic>[];
    final seriesContinue =
        widget.appState.getContinueWatchingSeries(widget.seriesId);
    final cover = [info['cover_big'], info['cover'], widget.coverUrl]
        .map((value) => value?.toString().trim() ?? '')
        .firstWhere((value) => value.isNotEmpty, orElse: () => '');
    final plot = info['plot']?.toString() ?? '';
    final cast = info['cast']?.toString() ?? '';
    final director = info['director']?.toString() ?? '';
    final rating = info['rating']?.toString() ?? '';
    final genre = info['genre']?.toString() ?? '';
    final year = (info['releaseDate'] ?? info['releasedate'])
            ?.toString()
            .split('-')
            .first ??
        '';

    final screen = Scaffold(
      backgroundColor: AppColors.bg,
      appBar: ContentDetailToolbar(
          appState: widget.appState,
          account: widget.api.account,
          onSearch: widget.onSearch,
          onFocusEntered: () => _revealHero(fromToolbar: true)),
      body: Focus(
        canRequestFocus: false,
        skipTraversal: true,
        child: CustomScrollView(
          key: const ValueKey('series-detail-scroll'),
          controller: _scroll,
          cacheExtent: DeviceMode.isLowResourceDevice ? 120 : 240,
          slivers: [
            SliverToBoxAdapter(
              child: TvEnter(
                active: isTv,
                child: ContentDetailHero(
                  key: _heroKey,
                  onFocusEntered: _revealHero,
                  title: widget.title,
                  posterUrl: cover,
                  backdropUrl: contentBackdrop(info, fallback: cover),
                  metadata: [
                    year,
                    if (rating.isNotEmpty) '★ $rating',
                    genre,
                    if (seasons.isNotEmpty) '${seasons.length} temporadas'
                  ],
                  actionFooter: seasons.isEmpty
                      ? null
                      : SizedBox(
                          width: 240,
                          child: OutlinedButton.icon(
                            key: const ValueKey('series-season-selector'),
                            focusNode: _seasonFocus,
                            style: topNavigationButtonStyle(
                                    foreground: AppColors.accent)
                                .copyWith(
                                    minimumSize: const WidgetStatePropertyAll(
                                        Size(220, 52))),
                            onPressed: () => _chooseSeason(seasons),
                            icon: const Icon(Icons.keyboard_arrow_down_rounded),
                            iconAlignment: IconAlignment.end,
                            label: Text(_seasonTitle,
                                style: const TextStyle(fontSize: 16)),
                          ),
                        ),
                  actions: [
                    SizedBox(
                        width: 240,
                        child: TvFocusButton(
                          onPressed: currentEpisodes.isNotEmpty
                              ? () => _playEpisode(currentEpisodes, 0)
                              : null,
                          focusNode: _playFocus,
                          icon: Icons.play_arrow_rounded,
                          label: 'Reproducir temporada',
                          filled: true,
                          autofocus: isTv,
                        )),
                    if (seriesContinue != null)
                      SizedBox(
                          width: 240,
                          child: TvFocusButton(
                            onPressed: () => _continueWatchingSeries(
                                seriesContinue, episodes),
                            icon: Icons.play_circle_outline_rounded,
                            label:
                                _continueButtonLabel(seriesContinue, episodes),
                          )),
                    SizedBox(
                        width: 220,
                        height: 50,
                        child: WatchLaterButton(
                          state: widget.appState,
                          account: widget.api.account,
                          type: 'series',
                          id: widget.seriesId,
                          onPressed: _toggleWatchLater,
                        )),
                    if (DeviceMode.supportsOfflineDownloads &&
                        currentEpisodes.isNotEmpty)
                      SizedBox(
                          width: 240,
                          child: TvFocusButton(
                            onPressed: _seasonDownloading
                                ? null
                                : () => _downloadSeason(currentEpisodes),
                            icon: Icons.download_for_offline_rounded,
                            label: _seasonDownloading
                                ? 'Descargando...'
                                : 'Descargar temporada',
                          )),
                  ],
                ),
              ),
            ),
            if (_loading)
              const SliverToBoxAdapter(
                  child: LinearProgressIndicator(minHeight: 2)),
            if (!_loading)
              SliverToBoxAdapter(
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(24, 12, 24, 20),
                  child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        if (plot.isNotEmpty) ...[
                          const Text('Sinopsis',
                              style: TextStyle(
                                  color: AppColors.textPrimary,
                                  fontSize: 20,
                                  fontWeight: FontWeight.w700)),
                          const SizedBox(height: 10),
                          ContentSynopsis(
                              text: plot, onKeyEvent: _handleTvScroll),
                        ],
                        if (director.isNotEmpty) ...[
                          const SizedBox(height: 14),
                          Text('Director: $director',
                              style: const TextStyle(
                                  color: AppColors.textSecondary,
                                  fontSize: 15)),
                        ],
                        if (cast.isNotEmpty) ...[
                          const SizedBox(height: 10),
                          Text('Reparto: $cast',
                              style: const TextStyle(
                                  color: AppColors.textSecondary,
                                  fontSize: 15,
                                  height: 1.4)),
                        ],
                        const SizedBox(height: 24),
                        Text('Episodios',
                            key: _episodesHeadingKey,
                            style: const TextStyle(
                                color: AppColors.textPrimary,
                                fontSize: 22,
                                fontWeight: FontWeight.w700)),
                        if (seasons.isNotEmpty) ...[
                          const SizedBox(height: 8),
                          Text(
                              '$_seasonTitle · ${currentEpisodes.length} episodios',
                              style: const TextStyle(
                                  color: AppColors.accent, fontSize: 16)),
                        ],
                      ]),
                ),
              ),
            if (!_loading && currentEpisodes.isEmpty)
              const SliverToBoxAdapter(
                  child: Padding(
                padding: EdgeInsets.all(24),
                child: Text('Sin episodios disponibles',
                    style: TextStyle(
                        color: AppColors.textSecondary, fontSize: 16)),
              )),
            if (!_loading && currentEpisodes.isNotEmpty)
              SliverPadding(
                padding: const EdgeInsets.symmetric(horizontal: 24),
                sliver: SliverList(
                  key: ValueKey('episodes-$_selectedSeason'),
                  delegate: SliverChildBuilderDelegate(
                    (context, index) =>
                        _episodeCard(currentEpisodes, index, isTv),
                    childCount: currentEpisodes.length,
                    addAutomaticKeepAlives: false,
                  ),
                ),
              ),
            SliverToBoxAdapter(
                child: Padding(
              padding: const EdgeInsets.all(24),
              child: Align(
                alignment: Alignment.centerLeft,
                child: SizedBox(
                    width: 190,
                    child: TvFocusButton(
                      onPressed: _returnToTop,
                      icon: Icons.vertical_align_top_rounded,
                      label: 'Volver arriba',
                    )),
              ),
            )),
          ],
        ),
      ),
    );
    return isTv
        ? TvMotionScope(child: screen)
        : MobileChromeScope(child: screen);
  }

  Widget _episodeCard(List episodes, int index, bool isTv) {
    final episode = episodes[index];
    final title = episode['title']?.toString() ?? 'Episodio ${index + 1}';
    final number = episode['episode_num']?.toString() ?? '${index + 1}';
    final info = episode['info'] as Map? ?? {};
    final still = info['movie_image']?.toString() ?? '';
    final plot = info['plot']?.toString() ?? '';
    final duration = info['duration']?.toString() ?? '';
    return TvFocusableAction(
      key: ValueKey('episode-${episode['id']}'),
      focusNode: index == 0 ? _firstEpisodeFocus : null,
      ensureVisible: true,
      onPressed: () => _playEpisode(episodes, index),
      builder: (context, focused) => Container(
        margin: const EdgeInsets.only(bottom: 12),
        padding: const EdgeInsets.all(12),
        decoration: BoxDecoration(
          color: focused ? AppColors.cardHover : AppColors.card,
          gradient: MobileUi.isActive(context)
              ? const LinearGradient(
                  begin: Alignment.topLeft,
                  end: Alignment.bottomRight,
                  colors: [Color(0xFF16273A), Color(0xFF101B29)])
              : null,
          borderRadius:
              BorderRadius.circular(MobileUi.isActive(context) ? 20 : 14),
          border: Border.all(
              color: focused ? AppColors.accent : AppColors.border,
              width: focused ? 2 : 1),
        ),
        child: Row(children: [
          ClipRRect(
              borderRadius: BorderRadius.circular(10),
              child: SizedBox(
                width: MediaQuery.sizeOf(context).width < 480 ? 80 : 120,
                height: MediaQuery.sizeOf(context).width < 480 ? 64 : 78,
                child:
                    CachedImage(url: still, thumbnail: true, fit: BoxFit.cover),
              )),
          const SizedBox(width: 14),
          Expanded(
              child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                Text(
                    'Episodio $number${duration.isNotEmpty ? ' · $duration' : ''}',
                    style:
                        const TextStyle(color: AppColors.accent, fontSize: 13)),
                const SizedBox(height: 5),
                Text(title,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                        color: AppColors.textPrimary,
                        fontSize: 16,
                        fontWeight:
                            focused ? FontWeight.w800 : FontWeight.w600)),
                if (plot.isNotEmpty) ...[
                  const SizedBox(height: 5),
                  Text(plot,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                          color: AppColors.textSecondary,
                          fontSize: 14,
                          height: 1.35)),
                ],
              ])),
          if (DeviceMode.supportsOfflineDownloads) ...[
            const SizedBox(width: 6),
            _EpisodeDownloadButton(
              service: _downloads,
              accountKey: widget.api.account.accountKey,
              contentId: '${episode['id']}',
              onDownload: () => _downloadEpisode(episode),
              onPlayOffline: _playOfflineEpisode,
            ),
          ],
          if (MediaQuery.sizeOf(context).width >= 480) ...[
            const SizedBox(width: 12),
            const Icon(Icons.play_circle_fill_rounded,
                color: AppColors.accent, size: 30),
          ],
        ]),
      ),
    );
  }
}

class _EpisodeDownloadButton extends StatelessWidget {
  final OfflineDownloadService service;
  final String accountKey;
  final String contentId;
  final Future<void> Function() onDownload;
  final void Function(OfflineDownloadItem item) onPlayOffline;

  const _EpisodeDownloadButton({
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
        final item = service.find('series', contentId, accountKey: accountKey);
        final isDownloading = item?.isPending ?? false;
        final isCompleted = item?.isCompleted ?? false;
        final isFailed = item?.isFailed ?? false;

        return TvFocusableAction(
          enabled: !isDownloading,
          onPressed: isCompleted
              ? () => onPlayOffline(item!)
              : isDownloading
                  ? () {}
                  : onDownload,
          builder: (context, focused) => AnimatedContainer(
            duration: const Duration(milliseconds: 140),
            width: 42,
            height: 42,
            decoration: BoxDecoration(
              color: focused ? Colors.white : AppColors.surface,
              borderRadius: BorderRadius.circular(12),
              border: Border.all(
                color: focused
                    ? Colors.white
                    : isCompleted
                        ? AppColors.accent
                        : isFailed
                            ? AppColors.warning
                            : AppColors.border,
                width: focused ? 2.2 : 1,
              ),
            ),
            child: Stack(
              alignment: Alignment.center,
              children: [
                Icon(
                  isCompleted
                      ? Icons.offline_pin_rounded
                      : item?.isQueued == true
                          ? Icons.hourglass_top_rounded
                          : isFailed
                              ? Icons.refresh_rounded
                              : Icons.download_rounded,
                  color: focused
                      ? Colors.black
                      : isFailed
                          ? AppColors.warning
                          : AppColors.accent,
                  size: 21,
                ),
                if (item?.isDownloading == true)
                  CircularProgressIndicator(
                    value: item!.totalBytes > 0 ? item.progress : null,
                    strokeWidth: 2,
                    color: AppColors.accent,
                  ),
              ],
            ),
          ),
        );
      },
    );
  }
}
