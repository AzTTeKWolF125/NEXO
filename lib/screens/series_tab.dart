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
import 'series_detail_screen.dart';

class SeriesTab extends StatefulWidget {
  final Account account;
  final AppState state;
  const SeriesTab({super.key, required this.account, required this.state});

  @override
  State<SeriesTab> createState() => _SeriesTabState();
}

class _SeriesTabState extends State<SeriesTab> {
  static const _recentlyAddedLimit = 30;
  static const _continueWatchingFilterId = '__continue_watching__';
  static const _favoritesFilterId = '__favorites__';
  static const _recentlyAddedFilterId = '__recently_added__';
  late final ApiService _api;
  List _categories = [];
  List _series = [];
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
      // Evita refiltrar todo el catalogo de series en cada tecla.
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
        .getAccountCache(widget.account, 'series_cats', allowExpired: true);
    final items = widget.state
        .getAccountCache(widget.account, 'series', allowExpired: true);
    setState(() {
      // API/hydration data is usable in RAM before the persistence queue ends.
      if (categories != null && items != null) {
        _categories = categories;
        _series = items;
        _loading = false;
      }
    });
  }

  Future<void> _loadData({bool forceRefresh = false}) async {
    final cachedCategories = widget.state
        .getAccountCache(widget.account, 'series_cats', allowExpired: true);
    final cachedItems = widget.state
        .getAccountCache(widget.account, 'series', allowExpired: true);
    final hasCachedCatalog = cachedCategories != null && cachedItems != null;
    setState(() {
      if (hasCachedCatalog) {
        _categories = cachedCategories;
        _series = cachedItems;
      }
      // A manual refresh never replaces usable content with a loading screen.
      _loading = !hasCachedCatalog;
    });
    if (!forceRefresh && hasCachedCatalog) {
      final isFresh =
          widget.state.isAccountCacheFresh(widget.account, 'series_cats') &&
              widget.state.isAccountCacheFresh(widget.account, 'series');
      if (!isFresh) unawaited(_refreshSilently());
      return;
    }

    try {
      await ContentRefreshService.refreshSeries(
        account: widget.account,
        state: widget.state,
        manual: forceRefresh,
      );
    } catch (error) {
      if (mounted && forceRefresh) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('No se pudo actualizar series: $error')),
        );
      }
    }

    final cats = widget.state.getAccountCache(widget.account, 'series_cats',
            allowExpired: true) ??
        [];
    final series = widget.state
            .getAccountCache(widget.account, 'series', allowExpired: true) ??
        [];

    if (mounted) {
      setState(() {
        _categories = cats;
        _series = series;
        _loading = false;
      });
    }
  }

  Future<void> _refreshSilently() async {
    try {
      await ContentRefreshService.refreshSeries(
        account: widget.account,
        state: widget.state,
      );
      final cats = widget.state.getAccountCache(
            widget.account,
            'series_cats',
            allowExpired: true,
          ) ??
          [];
      final series = widget.state
              .getAccountCache(widget.account, 'series', allowExpired: true) ??
          [];
      if (mounted) {
        setState(() {
          _categories = cats;
          _series = series;
        });
      }
    } catch (_) {}
  }

  List? _filteredCache;
  Object? _filteredSignature;

  // AppState notifica cambios no relacionados (sesion, cache, otras cuentas)
  // muy seguido; sin memoizar, cada notificacion volvia a filtrar/ordenar
  // todo el catalogo de series en el hilo de UI aunque nada visible cambiara.
  List get _filtered {
    final signature = (
      _series,
      _selectedCategoryId,
      _searchQuery,
      _sortBy,
      _selectedCategoryId == _favoritesFilterId
          ? _favoriteIds.length
          : _selectedCategoryId == _continueWatchingFilterId
              ? widget.state.recentByType('series').length
              : 0,
    );
    if (_filteredCache != null && signature == _filteredSignature) {
      return _filteredCache!;
    }

    List result;
    if (_selectedCategoryId == _favoritesFilterId) {
      result = _favoriteSeries;
    } else if (_selectedCategoryId == _continueWatchingFilterId) {
      result = _continueWatchingItems;
    } else if (_selectedCategoryId == _recentlyAddedFilterId) {
      result = _recentlyAddedSeries;
    } else {
      result = _selectedCategoryId == null
          ? List.from(_series)
          : _series
              .where((s) => '${s["category_id"]}' == _selectedCategoryId)
              .toList();
    }
    if (_searchQuery.isNotEmpty) {
      result = result
          .where(
            (s) => normalizeCatalogSearch(s['name']?.toString() ?? '').contains(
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
        (a, b) => (b['last_modified']?.toString() ?? '').compareTo(
          a['last_modified']?.toString() ?? '',
        ),
      );
    }
    _filteredSignature = signature;
    _filteredCache = result;
    return result;
  }

  Set<String> get _favoriteIds =>
      widget.state.favoritesFor(widget.account, 'series');

  List get _favoriteSeries {
    final ids = _favoriteIds;
    if (ids.isEmpty) return const [];
    return _series
        .where((s) => ids.contains('${s['series_id'] ?? ''}'))
        .toList();
  }

  List get _recentlyAddedSeries {
    return topCatalogItems(_series,
        limit: _recentlyAddedLimit, score: _addedScore);
  }

  int _addedScore(dynamic item) {
    if (item is! Map) return 0;
    final raw = '${item['last_modified'] ?? item['added'] ?? ''}'.trim();
    return int.tryParse(raw) ??
        DateTime.tryParse(raw)?.millisecondsSinceEpoch ??
        0;
  }

  List<Map<String, dynamic>> get _continueWatchingItems {
    final recents = widget.state.recentByType('series');
    return recents.map<Map<String, dynamic>>((item) {
      final seriesId = item.parentId ?? item.id;
      final series = _series.firstWhere(
        (s) => '${s["series_id"]}' == seriesId,
        orElse: () => <String, dynamic>{},
      );

      if (series is Map && series.isNotEmpty) {
        return {
          ...Map<String, dynamic>.from(series),
          '_watchItem': item,
        };
      }

      return {
        'series_id': seriesId,
        'name': item.parentTitle ?? item.title,
        'cover': item.imageUrl,
        '_watchItem': item,
      };
    }).toList();
  }

  Map<String, double> get _continueWatchingProgressMap {
    final map = <String, double>{};
    for (final item in widget.state.recentByType('series')) {
      final seriesId = item.parentId ?? item.id;
      if (item.progress > 0) {
        map[seriesId] = item.progress;
      }
    }
    return map;
  }

  void _openFromHistory(WatchedItem item) {
    ContinueWatchingLauncher.open(
      context,
      item: item,
      api: _api,
      appState: widget.state,
    );
  }

  void _returnToSearch() {
    Navigator.pop(context);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _searchFocus.requestFocus();
    });
  }

  void _openSeries(dynamic item) {
    Navigator.push(
      context,
      MaterialPageRoute(
        builder: (_) => SeriesDetailScreen(
          api: _api,
          appState: widget.state,
          seriesId: '${item["series_id"]}',
          title: item['name'] ?? 'Serie',
          coverUrl: item['cover'] ?? '',
          onSearch: _returnToSearch,
        ),
      ),
    );
  }

  void _openFilteredSeries(dynamic item) {
    if (_selectedCategoryId == _continueWatchingFilterId) {
      final watchItem = item['_watchItem'];
      if (watchItem is WatchedItem) {
        _openFromHistory(watchItem);
        return;
      }
    }
    _openSeries(item);
  }

  Future<void> _toggleFavorite(dynamic item) async {
    final id = '${item['series_id'] ?? ''}';
    if (id.isEmpty) return;

    final wasFavorite = _favoriteIds.contains(id);
    await widget.state.toggleFavorite(widget.account, 'series', id);

    if (!mounted) return;
    setState(() {});
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(
        SnackBar(
          content: Text(
            wasFavorite
                ? 'Serie eliminada de favoritos'
                : 'Serie agregada a favoritos',
          ),
          behavior: SnackBarBehavior.floating,
          duration: const Duration(milliseconds: 950),
        ),
      );
  }

  @override
  Widget build(BuildContext context) {
    final refreshing = widget.state.isRefreshingContentScope('series');
    final refreshMessage = widget.state.contentRefreshMessageFor('series') ??
        'Actualizando series';
    final recents = widget.state.recentByType('series');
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
        count: _favoriteSeries.length,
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
        count: _series.length.clamp(0, _recentlyAddedLimit),
      ),
    ];

    return MobileChromeScope(
        child: Scaffold(
      backgroundColor: AppColors.bg,
      appBar: AppBar(
        title: const Row(children: [
          Icon(Icons.video_library_rounded, color: AppColors.accent, size: 25),
          SizedBox(width: 10),
          Expanded(
              child: Text('Series',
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
                        hint: 'Buscar series...',
                        onClear: () => setState(() => _searchQuery = ''),
                      ),
                    ),
                    CategoryBar(
                      categories: _categories,
                      selectedCategoryId: _selectedCategoryId,
                      leadingOptions: leadingOptions,
                      categoryCounts: categoryCounts,
                      totalCount: _series.length,
                      onSelected: (id) =>
                          setState(() => _selectedCategoryId = id),
                    ),
                    CatalogResultsBar(
                        label: sectionLabel,
                        count: visibleItems.length,
                        noun: 'series'),
                    Expanded(
                      child: ContentGrid(
                        items: visibleItems,
                        contentLabel: 'Serie',
                        onResetFilters: _resetCatalogFilters,
                        titleKey: 'name',
                        imageKey: 'cover',
                        favoriteIds: favoriteIds,
                        progressMap:
                            _selectedCategoryId == _continueWatchingFilterId
                                ? _continueWatchingProgressMap
                                : null,
                        onTap: _openFilteredSeries,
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
    if (identical(_categoryCountSource, _series)) return _categoryCountCache;
    final counts = <String, int>{};
    for (final item in _series) {
      final id = '${item['category_id'] ?? ''}';
      if (id.isEmpty) continue;
      counts[id] = (counts[id] ?? 0) + 1;
    }
    _categoryCountSource = _series;
    _categoryCountCache = counts;
    return counts;
  }
}
