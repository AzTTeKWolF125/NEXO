import 'dart:async';

import 'package:flutter/material.dart';
import '../models/models.dart';
import '../services/api_service.dart';
import '../services/catalog_selection.dart';
import '../services/content_refresh_service.dart';
import '../services/continue_watching_launcher.dart';
import '../state/app_state.dart';
import '../theme/app_theme.dart';
import '../widgets/common.dart';
import '../widgets/mobile_chrome.dart';
import 'player_screen.dart';
import 'vod_detail_screen.dart';

class VodTab extends StatefulWidget {
  final Account account;
  final AppState state;
  const VodTab({super.key, required this.account, required this.state});

  @override
  State<VodTab> createState() => _VodTabState();
}

class _VodTabState extends State<VodTab> {
  static const _recentlyAddedLimit = 30;
  static const _continueWatchingFilterId = '__continue_watching__';
  static const _favoritesFilterId = '__favorites__';
  static const _recentlyAddedFilterId = '__recently_added__';
  late final ApiService _api;
  List _categories = [];
  List _movies = [];
  String? _selectedCategoryId = _recentlyAddedFilterId;
  final _searchCtrl = TextEditingController();
  final _searchFocus = FocusNode(debugLabel: 'catalog-search');
  String _searchQuery = '';
  bool _loading = true;
  String _sortBy = 'default';

  Timer? _searchDebounce;

  @override
  void initState() {
    super.initState();
    _api = ApiService(widget.account);
    _searchCtrl.addListener(() {
      // Evita refiltrar todo el catalogo de peliculas en cada tecla.
      _searchDebounce?.cancel();
      _searchDebounce = Timer(const Duration(milliseconds: 260), () {
        if (mounted) {
          setState(() {
            _searchQuery = normalizeCatalogSearch(_searchCtrl.text);
            // Recent is the initial preview, not a limit on catalog search.
            if (_searchQuery.isNotEmpty &&
                _selectedCategoryId == _recentlyAddedFilterId) {
              _selectedCategoryId = null;
            }
          });
        }
      });
    });
    widget.state.addListener(_handleAppStateChanged);
    _loadData();
  }

  @override
  void dispose() {
    widget.state.removeListener(_handleAppStateChanged);
    _searchDebounce?.cancel();
    _searchCtrl.dispose();
    _searchFocus.dispose();
    super.dispose();
  }

  void _handleAppStateChanged() {
    if (!mounted) return;
    final categories = widget.state
        .getAccountCache(widget.account, 'vod_cats', allowExpired: true);
    final items = widget.state
        .getAccountCache(widget.account, 'vod_streams', allowExpired: true);
    setState(() {
      // API/hydration data is usable in RAM before the persistence queue ends.
      if (categories != null && items != null) {
        _categories = categories;
        _movies = items;
        _loading = false;
      }
    });
  }

  Future<void> _loadData({bool forceRefresh = false}) async {
    final cachedCategories = widget.state
        .getAccountCache(widget.account, 'vod_cats', allowExpired: true);
    final cachedItems = widget.state
        .getAccountCache(widget.account, 'vod_streams', allowExpired: true);
    final hasCachedCatalog = cachedCategories != null && cachedItems != null;
    setState(() {
      if (hasCachedCatalog) {
        _categories = cachedCategories;
        _movies = cachedItems;
      }
      // A manual refresh never replaces usable content with a loading screen.
      _loading = !hasCachedCatalog;
    });
    if (!forceRefresh && hasCachedCatalog) {
      final isFresh =
          widget.state.isAccountCacheFresh(widget.account, 'vod_cats') &&
              widget.state.isAccountCacheFresh(widget.account, 'vod_streams');
      if (!isFresh) unawaited(_refreshSilently());
      return;
    }

    try {
      await ContentRefreshService.refreshVod(
        account: widget.account,
        state: widget.state,
        manual: forceRefresh,
      );
    } catch (error) {
      if (mounted && forceRefresh) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('No se pudo actualizar peliculas: $error')),
        );
      }
    }

    final cats = widget.state
            .getAccountCache(widget.account, 'vod_cats', allowExpired: true) ??
        [];
    final movies = widget.state.getAccountCache(widget.account, 'vod_streams',
            allowExpired: true) ??
        [];

    if (mounted) {
      setState(() {
        _categories = cats;
        _movies = movies;
        _loading = false;
      });
    }
  }

  Future<void> _refreshSilently() async {
    try {
      await ContentRefreshService.refreshVod(
        account: widget.account,
        state: widget.state,
      );
      final cats = widget.state.getAccountCache(widget.account, 'vod_cats',
              allowExpired: true) ??
          [];
      final movies = widget.state.getAccountCache(
            widget.account,
            'vod_streams',
            allowExpired: true,
          ) ??
          [];
      if (mounted) {
        setState(() {
          _categories = cats;
          _movies = movies;
        });
      }
    } catch (_) {}
  }

  List? _filteredCache;
  Object? _filteredSignature;

  // AppState notifica cambios no relacionados (sesion, cache, otras cuentas)
  // muy seguido; sin memoizar, cada notificacion volvia a filtrar/ordenar
  // todo el catalogo de peliculas en el hilo de UI aunque nada visible
  // cambiara.
  List get _filtered {
    final signature = (
      _movies,
      _selectedCategoryId,
      _searchQuery,
      _sortBy,
      _selectedCategoryId == _favoritesFilterId
          ? _favoriteIds.length
          : _selectedCategoryId == _continueWatchingFilterId
              ? widget.state.recentByType('vod').length
              : 0,
    );
    if (_filteredCache != null && signature == _filteredSignature) {
      return _filteredCache!;
    }

    List result;
    if (_selectedCategoryId == _favoritesFilterId) {
      result = _favoriteMovies;
    } else if (_selectedCategoryId == _continueWatchingFilterId) {
      result = _continueWatchingItems;
    } else if (_selectedCategoryId == _recentlyAddedFilterId) {
      result = _recentlyAddedMovies;
    } else {
      result = _selectedCategoryId == null
          ? List.from(_movies)
          : _movies
              .where((m) => '${m["category_id"]}' == _selectedCategoryId)
              .toList();
    }
    if (_searchQuery.isNotEmpty) {
      result = result
          .where(
            (m) => normalizeCatalogSearch(m['name']?.toString() ?? '').contains(
              _searchQuery,
            ),
          )
          .toList();
    }
    if (_sortBy == 'name') {
      result.sort(
        (a, b) => (a['name']?.toString() ?? '').compareTo(
          b['name']?.toString() ?? '',
        ),
      );
    } else if (_sortBy == 'added') {
      result.sort(
        (a, b) => (b['added']?.toString() ?? '').compareTo(
          a['added']?.toString() ?? '',
        ),
      );
    }
    _filteredSignature = signature;
    _filteredCache = result;
    return result;
  }

  Set<String> get _favoriteIds =>
      widget.state.favoritesFor(widget.account, 'vod');

  List get _favoriteMovies {
    final ids = _favoriteIds;
    if (ids.isEmpty) return const [];
    return _movies
        .where((m) => ids.contains('${m['stream_id'] ?? ''}'))
        .toList();
  }

  List get _recentlyAddedMovies {
    return topCatalogItems(_movies,
        limit: _recentlyAddedLimit, score: _addedScore);
  }

  int _addedScore(dynamic item) {
    if (item is! Map) return 0;
    final raw = '${item['added'] ?? item['last_modified'] ?? ''}'.trim();
    return int.tryParse(raw) ??
        DateTime.tryParse(raw)?.millisecondsSinceEpoch ??
        0;
  }

  List<Map<String, dynamic>> get _continueWatchingItems {
    final recents = widget.state.recentByType('vod');
    return recents.map<Map<String, dynamic>>((item) {
      final movie = _movies.firstWhere(
        (m) => '${m["stream_id"]}' == item.id,
        orElse: () => <String, dynamic>{},
      );

      if (movie is Map && movie.isNotEmpty) {
        return {
          ...Map<String, dynamic>.from(movie),
          '_watchItem': item,
        };
      }

      return {
        'stream_id': item.id,
        'name': item.title,
        'stream_icon': item.imageUrl,
        '_watchItem': item,
      };
    }).toList();
  }

  Map<String, double> get _progressMap {
    final map = <String, double>{};
    for (final e in widget.state.recentByType('vod')) {
      if (e.progress > 0) map[e.id] = e.progress;
    }
    return map;
  }

  // Abre desde el historial directamente al reproductor con la URL guardada
  // ignore: unused_element
  void _openFromHistory(WatchedItem item) {
    final movie = _movies.firstWhere(
      (m) => '${m["stream_id"]}' == item.id,
      orElse: () => <String, dynamic>{},
    );

    if (movie.isNotEmpty) {
      // Si está cargado lo abrimos con detalle
      _openMovie(movie);
    } else {
      // Si aún no cargó o no encontró, reproducir directamente con URL guardada
      Navigator.push(
        context,
        MaterialPageRoute(
          builder: (_) => PlayerScreen(
            title: item.title,
            primaryUrl: item.streamUrl,
            isLive: false,
            itemId: item.id,
            itemType: 'vod',
            appState: widget.state,
            playlist: [
              {
                'id': item.id,
                'title': item.title,
                'url': item.streamUrl,
                'imageUrl': item.imageUrl,
              },
            ],
          ),
        ),
      );
    }
  }

  void _returnToSearch() {
    Navigator.pop(context);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _searchFocus.requestFocus();
    });
  }

  void _openMovie(dynamic item) {
    Navigator.push(
      context,
      MaterialPageRoute(
        builder: (_) => VodDetailScreen(
            item: item,
            api: _api,
            appState: widget.state,
            onSearch: _returnToSearch),
      ),
    );
  }

  void _openHistoryPlayer(WatchedItem item) {
    ContinueWatchingLauncher.open(
      context,
      item: item,
      api: _api,
      appState: widget.state,
    );
  }

  void _openFilteredMovie(dynamic item) {
    if (_selectedCategoryId == _continueWatchingFilterId) {
      final watchItem = item['_watchItem'];
      if (watchItem is WatchedItem) {
        _openHistoryPlayer(watchItem);
        return;
      }
    }
    _openMovie(item);
  }

  Future<void> _toggleFavorite(dynamic item) async {
    final id = '${item['stream_id'] ?? ''}';
    if (id.isEmpty) return;

    final wasFavorite = _favoriteIds.contains(id);
    await widget.state.toggleFavorite(widget.account, 'vod', id);

    if (!mounted) return;
    setState(() {});
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(
        SnackBar(
          content: Text(
            wasFavorite
                ? 'Pelicula eliminada de favoritos'
                : 'Pelicula agregada a favoritos',
          ),
          behavior: SnackBarBehavior.floating,
          duration: const Duration(milliseconds: 950),
        ),
      );
  }

  @override
  Widget build(BuildContext context) {
    final refreshing = widget.state.isRefreshingContentScope('vod');
    final refreshMessage =
        widget.state.contentRefreshMessageFor('vod') ?? 'Actualizando cine';
    final recents = widget.state.recentByType('vod');
    final pm = _progressMap;
    final favoriteIds = _favoriteIds;
    final categoryCounts = _categoryCounts;
    final visibleItems = _filtered;
    final sectionLabel = _searchQuery.isNotEmpty
        ? 'Resultados de búsqueda'
        : _selectedCategoryId == _recentlyAddedFilterId
            ? 'Novedades para ti'
            : _selectedCategoryId == _favoritesFilterId
                ? 'Tus favoritos'
                : _selectedCategoryId == _continueWatchingFilterId
                    ? 'Retoma tu contenido'
                    : _selectedCategoryId == null
                        ? 'Todo el catálogo'
                        : 'Categoría: ${_categories.whereType<Map>().where((category) => '${category['category_id']}' == _selectedCategoryId).map((category) => '${category['category_name'] ?? ''}').firstOrNull ?? ''}';
    final leadingOptions = <CategoryBarOption>[
      CategoryBarOption(
        id: _favoritesFilterId,
        label: 'Favoritos',
        count: _favoriteMovies.length,
      ),
      CategoryBarOption(
        id: _continueWatchingFilterId,
        label: 'Continuar viendo',
        count: recents.length,
      ),
      CategoryBarOption(
        id: _recentlyAddedFilterId,
        label: 'Recién añadido',
        beforeAll: true,
        count: _movies.length.clamp(0, _recentlyAddedLimit),
      ),
    ];

    return MobileChromeScope(
        child: Scaffold(
      backgroundColor: AppColors.bg,
      appBar: AppBar(
        title: const Row(children: [
          Icon(Icons.movie_rounded, color: AppColors.accent, size: 25),
          SizedBox(width: 10),
          Expanded(
              child: Text('Películas',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(fontWeight: FontWeight.w800))),
        ]),
        leading: const SafeBackButton(),
        actions: [
          PopupMenuButton<String>(
            style: topNavigationButtonStyle(),
            tooltip: 'Ordenar catálogo',
            icon: const Icon(Icons.sort, size: 20),
            color: AppColors.card,
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(12),
            ),
            onSelected: (v) => setState(() => _sortBy = v),
            itemBuilder: (_) => [
              _sortItem('default', 'Por defecto'),
              _sortItem('name', 'Por nombre'),
              _sortItem('added', 'Recién añadido'),
            ],
          ),
          IconButton(
            style: topNavigationButtonStyle(),
            tooltip: 'Actualizar contenido',
            icon: const Icon(Icons.refresh, size: 20),
            onPressed: refreshing ? null : () => _loadData(forceRefresh: true),
          ),
        ],
      ),
      body: MobileCanvas(
          child: Stack(
        children: [
          _loading
              ? const ContentGridShimmer()
              : Column(
                  children: [
                    Padding(
                      padding: const EdgeInsets.fromLTRB(12, 10, 12, 6),
                      child: SearchBar2(
                        controller: _searchCtrl,
                        focusNode: _searchFocus,
                        hint: 'Buscar películas...',
                        onClear: () => setState(() => _searchQuery = ''),
                      ),
                    ),
                    CategoryBar(
                      categories: _categories,
                      selectedCategoryId: _selectedCategoryId,
                      leadingOptions: leadingOptions,
                      categoryCounts: categoryCounts,
                      totalCount: _movies.length,
                      onSelected: (id) =>
                          setState(() => _selectedCategoryId = id),
                    ),
                    CatalogResultsBar(
                        label: sectionLabel,
                        count: visibleItems.length,
                        noun: 'películas'),
                    Expanded(
                      child: ContentGrid(
                        items: visibleItems,
                        contentLabel: 'Película',
                        onResetFilters: _resetCatalogFilters,
                        titleKey: 'name',
                        imageKey: 'stream_icon',
                        progressMap: pm,
                        favoriteIds: favoriteIds,
                        onTap: _openFilteredMovie,
                        onLongPress: _toggleFavorite,
                      ),
                    ),
                  ],
                ),
          if (refreshing) ContentRefreshOverlay(message: refreshMessage),
        ],
      )),
    ));
  }

  void _resetCatalogFilters() {
    _searchDebounce?.cancel();
    _searchCtrl.clear();
    setState(() {
      _searchQuery = '';
      _selectedCategoryId = null;
    });
  }

  PopupMenuItem<String> _sortItem(String value, String label) => PopupMenuItem(
        value: value,
        child: Row(
          children: [
            Icon(
              _sortBy == value
                  ? Icons.radio_button_checked
                  : Icons.radio_button_off,
              color: _sortBy == value ? AppColors.accent : AppColors.textHint,
              size: 16,
            ),
            const SizedBox(width: 10),
            Text(
              label,
              style:
                  const TextStyle(color: AppColors.textPrimary, fontSize: 13),
            ),
          ],
        ),
      );

  List? _categoryCountSource;
  Map<String, int> _categoryCountCache = {};

  Map<String, int> get _categoryCounts {
    if (identical(_categoryCountSource, _movies)) return _categoryCountCache;
    final counts = <String, int>{};
    for (final movie in _movies) {
      final id = '${movie['category_id'] ?? ''}';
      if (id.isEmpty) continue;
      counts[id] = (counts[id] ?? 0) + 1;
    }
    _categoryCountSource = _movies;
    _categoryCountCache = counts;
    return counts;
  }
}
