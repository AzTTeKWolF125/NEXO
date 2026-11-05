import 'dart:async';

import 'package:flutter/material.dart';
import '../models/models.dart';
import '../services/api_service.dart';
import '../services/content_refresh_service.dart';
import '../state/app_state.dart';
import '../theme/app_theme.dart';
import '../widgets/common.dart';
import '../widgets/mobile_chrome.dart';
import '../widgets/tv_controls.dart';
import 'player_screen.dart';
import 'epg_screen.dart';

class LiveTab extends StatefulWidget {
  final Account account;
  final AppState state;
  final bool simplified;
  final Future<void> Function()? onExitChannelsOnly;

  const LiveTab({
    super.key,
    required this.account,
    required this.state,
    this.simplified = false,
    this.onExitChannelsOnly,
  });

  @override
  State<LiveTab> createState() => _LiveTabState();
}

class _LiveTabState extends State<LiveTab> {
  static const _favoritesFilterId = '__favorites__';
  late final ApiService _api;

  List _categories = [];
  List _channels = [];
  List? _observedChannelCache;
  final Map<String, List> _categoryStreams = {};
  final Set<String> _loadingCategoryStreams = {};
  String? _selectedCategoryId;

  final _searchCtrl = TextEditingController();
  String _searchQuery = '';
  bool _loading = true;
  String _sortBy = 'default';

  Timer? _searchDebounce;

  @override
  void initState() {
    super.initState();
    _api = ApiService(widget.account);
    _searchCtrl.addListener(() {
      // Con catalogos de miles de canales, refiltrar en cada tecla (sobre
      // un teclado en pantalla de control remoto) provoca tirones visibles
      // en TVs de gama baja. Se espera a que el usuario deje de escribir.
      _searchDebounce?.cancel();
      _searchDebounce = Timer(const Duration(milliseconds: 260), () {
        if (mounted) {
          setState(() => _searchQuery = _searchCtrl.text.toLowerCase());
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
    super.dispose();
  }

  void _handleAppStateChanged() {
    if (!mounted) return;
    final categories = widget.state
        .getAccountCache(widget.account, 'live_cats', allowExpired: true);
    final items = widget.state
        .getAccountCache(widget.account, 'live_streams', allowExpired: true);
    setState(() {
      // API/hydration data is usable in RAM before the persistence queue ends.
      if (categories != null && items != null) {
        _categories = categories;
        if (!identical(_observedChannelCache, items)) {
          _observedChannelCache = items;
          _channels = items;
          _categoryStreams.clear();
        }
        _loading = false;
      }
    });
  }

  List<String> _channelCandidates(dynamic item) {
    final directUrl = item['stream_url']?.toString() ?? '';
    if (directUrl.isEmpty) return _api.liveCandidates(item['stream_id']);
    return _liveUrlCandidatesFromDirect(directUrl);
  }

  List<String> _liveUrlCandidatesFromDirect(String rawUrl) {
    final clean = rawUrl.trim();
    if (clean.isEmpty) return const [];
    final uri = Uri.tryParse(clean);
    final path = uri?.path ?? clean;
    final lowerPath = path.toLowerCase();
    final candidates = <String>[];

    void add(String value) {
      if (value.trim().isEmpty || candidates.contains(value)) return;
      candidates.add(value);
    }

    String replacePathExtension(String extension) {
      if (uri != null && uri.hasScheme) {
        final currentPath = uri.path;
        final dot = currentPath.lastIndexOf('.');
        final nextPath = dot >= 0
            ? '${currentPath.substring(0, dot)}.$extension'
            : '$currentPath.$extension';
        return uri.replace(path: nextPath).toString();
      }
      final queryIndex = clean.indexOf('?');
      final fragmentIndex = clean.indexOf('#');
      final cutCandidates = [
        if (queryIndex >= 0) queryIndex,
        if (fragmentIndex >= 0) fragmentIndex,
      ];
      final cut = cutCandidates.isEmpty
          ? clean.length
          : cutCandidates.reduce((a, b) => a < b ? a : b);
      final base = clean.substring(0, cut);
      final suffix = clean.substring(cut);
      final dot = base.lastIndexOf('.');
      return dot >= 0
          ? '${base.substring(0, dot)}.$extension$suffix'
          : '$base.$extension$suffix';
    }

    // TS (.ts) PRIMERO: en los paneles XUI el TS progresivo da 5-15s de
    // latencia real (mejor que Smarters), mientras que el HLS de 10s por
    // segmento no puede bajar de ~25-30s por matematica de segmentacion.
    // Los canales con el .ts caido (p. ej. Animal Planet) no sufren: el
    // timeout de apertura corto (4s) los pasa rapido al .m3u8, y la memoria
    // de sesion recuerda el formato ganador para abrir directo la proxima vez.
    if (lowerPath.endsWith('.m3u8')) {
      add(replacePathExtension('ts'));
      add(clean);
    } else if (lowerPath.endsWith('.ts')) {
      add(clean);
      add(replacePathExtension('m3u8'));
    } else {
      // Sin extension: solo .ts y .m3u8 (nunca el crudo sin extension, que en
      // vivo no reproduce y solo crea una sesion/conexion fantasma en el panel).
      add(replacePathExtension('ts'));
      add(replacePathExtension('m3u8'));
    }
    return candidates;
  }

  Future<void> _loadData({bool forceRefresh = false}) async {
    final cachedCategories = widget.state
        .getAccountCache(widget.account, 'live_cats', allowExpired: true);
    final cachedItems = widget.state
        .getAccountCache(widget.account, 'live_streams', allowExpired: true);
    final hasCachedCatalog = cachedCategories != null && cachedItems != null;
    setState(() {
      if (hasCachedCatalog) {
        _categories = cachedCategories;
        _channels = cachedItems;
        _observedChannelCache = cachedItems;
      }
      // A manual refresh never replaces usable content with a loading screen.
      _loading = !hasCachedCatalog;
    });
    if (!forceRefresh && hasCachedCatalog) {
      final isFresh =
          widget.state.isAccountCacheFresh(widget.account, 'live_cats') &&
              widget.state.isAccountCacheFresh(widget.account, 'live_streams');
      if (!isFresh) unawaited(_refreshSilently());
      return;
    }

    try {
      await ContentRefreshService.refreshLive(
        account: widget.account,
        state: widget.state,
        manual: forceRefresh,
      );
    } catch (error) {
      if (mounted && forceRefresh) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('No se pudo actualizar TV: $error')),
        );
      }
    }

    final cats = widget.state.getAccountCache(
          widget.account,
          'live_cats',
          allowExpired: true,
        ) ??
        [];
    final streams = widget.state.getAccountCache(
          widget.account,
          'live_streams',
          allowExpired: true,
        ) ??
        [];

    if (mounted) {
      setState(() {
        _categories = cats;
        _channels = streams;
        _observedChannelCache = streams;
        if (forceRefresh) {
          _categoryStreams.clear();
        }
        _loading = false;
      });
    }
  }

  Future<void> _refreshSilently() async {
    try {
      await ContentRefreshService.refreshLive(
        account: widget.account,
        state: widget.state,
      );
      final cats = widget.state.getAccountCache(
            widget.account,
            'live_cats',
            allowExpired: true,
          ) ??
          [];
      final streams = widget.state.getAccountCache(
            widget.account,
            'live_streams',
            allowExpired: true,
          ) ??
          [];
      if (mounted) {
        setState(() {
          _categories = cats;
          _channels = streams;
          _observedChannelCache = streams;
        });
      }
    } catch (_) {}
  }

  List? _filteredCache;
  Object? _filteredSignature;

  // AppState notifica cambios no relacionados (sesion, cache, otras cuentas)
  // muy seguido; sin memoizar, cada notificacion volvia a filtrar/ordenar
  // toda la lista de canales en el hilo de UI aunque nada visible cambiara.
  List get _filtered {
    final signature = (
      _channels,
      _selectedCategoryId,
      _searchQuery,
      _sortBy,
      _selectedCategoryId == _favoritesFilterId ? _favoriteIds.length : 0,
    );
    if (_filteredCache != null && signature == _filteredSignature) {
      return _filteredCache!;
    }

    List result;
    if (_selectedCategoryId == _favoritesFilterId) {
      result = _favoriteChannels;
    } else {
      final selected = _selectedCategoryId;
      result = selected == null
          ? List.from(_channels)
          : List.from(
              _categoryStreams[selected] ??
                  _channels.where((c) => _channelInCategory(c, selected)),
            );
    }

    if (_searchQuery.isNotEmpty) {
      result = result
          .where(
            (c) => (c['name']?.toString() ?? '').toLowerCase().contains(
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
    }

    _filteredSignature = signature;
    _filteredCache = result;
    return result;
  }

  Set<String> get _favoriteIds =>
      widget.state.favoritesFor(widget.account, 'live');

  List get _favoriteChannels {
    final ids = _favoriteIds;
    if (ids.isEmpty) return const [];
    return _channels
        .where((c) => ids.contains('${c['stream_id'] ?? ''}'))
        .toList();
  }

  String _categoryCacheName(String categoryId) =>
      'live_streams_cat_$categoryId';

  Set<String> _categoryIdsFor(dynamic item) {
    final ids = <String>{};
    if (item is! Map) return ids;

    void addValue(dynamic value) {
      if (value == null) return;
      if (value is Iterable) {
        for (final entry in value) {
          addValue(entry);
        }
        return;
      }
      if (value is Map) {
        for (final entry in value.values) {
          addValue(entry);
        }
        return;
      }

      final raw = '$value'.trim();
      if (raw.isEmpty || raw == 'null') return;

      if (raw.startsWith('[') && raw.endsWith(']')) {
        final inner = raw.substring(1, raw.length - 1);
        for (final part in inner.split(RegExp(r'[,|;]'))) {
          addValue(part.replaceAll('"', '').replaceAll("'", ''));
        }
        return;
      }

      if (raw.contains(',') || raw.contains('|') || raw.contains(';')) {
        for (final part in raw.split(RegExp(r'[,|;]'))) {
          addValue(part);
        }
        return;
      }

      ids.add(raw);
    }

    const keys = [
      'category_id',
      'categoryid',
      'category_ids',
      'categoryIds',
      'categories',
      'category',
    ];
    for (final key in keys) {
      addValue(item[key]);
    }
    return ids;
  }

  bool _channelInCategory(dynamic item, String categoryId) =>
      _categoryIdsFor(item).contains(categoryId);

  Map<String, dynamic> _withCategoryMembership(
    dynamic item,
    String categoryId,
  ) {
    final map = Map<String, dynamic>.from(item as Map);
    final ids = _categoryIdsFor(map)..add(categoryId);
    map['category_ids'] = ids.toList();
    map['category_id'] ??= categoryId;
    return map;
  }

  List _mergeChannelsForCategory(String categoryId, List categoryItems) {
    final byId = <String, Map<String, dynamic>>{};
    final orderedIds = <String>[];

    for (final channel in _channels.whereType<Map>()) {
      final id = '${channel['stream_id'] ?? ''}';
      if (id.isEmpty) continue;
      byId[id] = Map<String, dynamic>.from(channel);
    }

    for (final raw in categoryItems.whereType<Map>()) {
      final withCategory = _withCategoryMembership(raw, categoryId);
      final id = '${withCategory['stream_id'] ?? ''}';
      if (id.isEmpty) continue;
      orderedIds.add(id);
      final existing = byId[id];
      if (existing == null) {
        byId[id] = withCategory;
      } else {
        final mergedIds = _categoryIdsFor(existing)
          ..addAll(_categoryIdsFor(withCategory))
          ..add(categoryId);
        byId[id] = {
          ...existing,
          ...withCategory,
          'category_ids': mergedIds.toList(),
          'category_id': existing['category_id'] ?? withCategory['category_id'],
        };
      }
    }

    _channels = byId.values.toList();
    return orderedIds.map((id) => byId[id]).whereType<Map>().toList();
  }

  Future<void> _selectCategory(String? id) async {
    setState(() => _selectedCategoryId = id);
    if (id == null || id == _favoritesFilterId) return;
    unawaited(_ensureCategoryStreams(id));
  }

  Future<void> _ensureCategoryStreams(
    String categoryId, {
    bool updateUi = true,
  }) async {
    if (!widget.account.isXtream) return;
    if (_categoryStreams.containsKey(categoryId) ||
        !_loadingCategoryStreams.add(categoryId)) {
      return;
    }

    try {
      final cacheName = _categoryCacheName(categoryId);
      final cached = widget.state.getAccountCache(
        widget.account,
        cacheName,
        allowExpired: true,
      );
      if (cached is List && cached.isNotEmpty) {
        final merged = _mergeChannelsForCategory(categoryId, cached);
        _categoryStreams[categoryId] = merged;
        _observedChannelCache = _channels;
        widget.state.setAccountCache(widget.account, 'live_streams', _channels);
        if (mounted) {
          if (updateUi && _selectedCategoryId == categoryId) {
            setState(() {});
          }
        }
        if (widget.state.isAccountCacheFresh(widget.account, cacheName)) {
          return;
        }
      }

      final api = ApiService(widget.account);
      final fresh = await api.getLiveStreams(categoryId: categoryId);
      if (fresh.isEmpty) return;

      final merged = _mergeChannelsForCategory(categoryId, fresh);
      _categoryStreams[categoryId] = merged;
      widget.state.setAccountCache(widget.account, cacheName, merged);
      _observedChannelCache = _channels;
      widget.state.setAccountCache(widget.account, 'live_streams', _channels);

      if (mounted && updateUi && _selectedCategoryId == categoryId) {
        setState(() {});
      }
    } catch (_) {
      // Si el endpoint por categoria falla, mantenemos el cache global.
    } finally {
      _loadingCategoryStreams.remove(categoryId);
    }
  }

  Future<void> _openChannel(dynamic item) async {
    await _openChannelFullscreen(item);
  }

  List<Map<String, String>> _buildPlaylist(List channels) {
    return channels.asMap().entries.map<Map<String, String>>((entry) {
      final index = entry.key;
      final c = entry.value;
      final candidates = _channelCandidates(c);
      return {
        'id': '${c['stream_id'] ?? ''}',
        'title': c['name']?.toString() ?? 'Canal',
        'url': candidates.isNotEmpty ? candidates[0] : '',
        'fallbackUrl': candidates.length > 1 ? candidates[1] : '',
        'fallbackUrl2': candidates.length > 2 ? candidates[2] : '',
        'imageUrl': c['stream_icon']?.toString() ?? '',
        // El campo `num` de algunos servidores contiene huecos o valores
        // repetidos. Numerar por la posicion real de la lista visible evita
        // insignias como 1, 5, 5 y mantiene siguiente/anterior en 1..N.
        'num': '${index + 1}',
        'serverNum': '${c['num'] ?? ''}',
      };
    }).toList();
  }

  List _playbackChannels(dynamic selectedItem) {
    final byId = <String, dynamic>{};

    void addChannel(dynamic channel) {
      if (channel is! Map) return;
      final id = '${channel['stream_id'] ?? ''}';
      if (id.isEmpty) return;
      byId.putIfAbsent(id, () => channel);
    }

    // The native player's next/previous controls must stay inside the list
    // currently visible to the user (category, favorites, or search result).
    // Mixing every cached category here caused navigation to jump back into
    // the global catalog.
    for (final channel in _filtered) {
      addChannel(channel);
    }
    addChannel(selectedItem);

    return byId.values.toList();
  }

  Future<void> _openChannelFullscreen(dynamic item) async {
    final candidates = _channelCandidates(item);
    if (candidates.isEmpty) return;

    final streamId = '${item['stream_id'] ?? ''}';
    final name = item['name']?.toString() ?? 'Canal';
    final icon = item['stream_icon']?.toString() ?? '';
    final channels = _playbackChannels(item);
    final playlist = _buildPlaylist(channels);
    var index = playlist.indexWhere((p) => p['id'] == streamId);
    if (index < 0) index = 0;

    widget.state.addToHistory(
      WatchedItem(
        id: streamId,
        title: name,
        imageUrl: icon,
        streamUrl: candidates[0],
        type: 'live',
        watchedAt: DateTime.now(),
      ),
    );

    if (!mounted) return;
    await Navigator.push(
      context,
      MaterialPageRoute(
        builder: (_) => PlayerScreen(
          title: name,
          primaryUrl: candidates[0],
          fallbackUrl: candidates.length > 1 ? candidates[1] : null,
          isLive: true,
          itemId: streamId,
          itemType: 'live',
          appState: widget.state,
          playlist: playlist,
          playlistIndex: index,
        ),
      ),
    );
  }

  Future<void> _toggleFavorite(dynamic item) async {
    final id = '${item['stream_id'] ?? ''}';
    if (id.isEmpty) return;

    final wasFavorite = _favoriteIds.contains(id);
    await widget.state.toggleFavorite(widget.account, 'live', id);

    if (!mounted) return;
    setState(() {});
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(
        SnackBar(
          content: Text(
            wasFavorite
                ? 'Canal eliminado de favoritos'
                : 'Canal agregado a favoritos',
          ),
          behavior: SnackBarBehavior.floating,
          duration: const Duration(milliseconds: 950),
        ),
      );
  }

  Future<void> _showChannelsOnlyMenu() async {
    if (!mounted) return;
    final exit = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => Dialog(
        backgroundColor: AppColors.surface,
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 540),
          child: Padding(
            padding: const EdgeInsets.all(22),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Container(
                  width: 58,
                  height: 58,
                  decoration: BoxDecoration(
                    color: AppColors.accentBg,
                    borderRadius: BorderRadius.circular(18),
                  ),
                  child: const Icon(
                    Icons.dashboard_customize_rounded,
                    color: AppColors.accent,
                    size: 31,
                  ),
                ),
                const SizedBox(height: 14),
                const Text(
                  'Salir de Solo canales',
                  textAlign: TextAlign.center,
                  style: TextStyle(
                    color: AppColors.textPrimary,
                    fontSize: 20,
                    fontWeight: FontWeight.w900,
                  ),
                ),
                const SizedBox(height: 8),
                const Text(
                  'Se mostraran nuevamente Inicio, Peliculas, Series y Ajustes.',
                  textAlign: TextAlign.center,
                  style: TextStyle(color: AppColors.textSecondary),
                ),
                const SizedBox(height: 20),
                Row(
                  children: [
                    Expanded(
                      child: TvFocusButton(
                        autofocus: true,
                        label: 'Seguir viendo',
                        onPressed: () => Navigator.pop(dialogContext, false),
                      ),
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: TvFocusButton(
                        filled: true,
                        icon: Icons.exit_to_app_rounded,
                        label: 'Mostrar app',
                        onPressed: () => Navigator.pop(dialogContext, true),
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ),
      ),
    );
    if (!mounted || exit != true) return;
    await widget.onExitChannelsOnly?.call();
  }

  @override
  Widget build(BuildContext context) {
    final refreshing = widget.state.isRefreshingContentScope('live');
    final refreshMessage =
        widget.state.contentRefreshMessageFor('live') ?? 'Actualizando TV';
    final favoriteIds = _favoriteIds;
    final categoryCounts = _categoryCounts;

    final scaffold = MobileChromeScope(
        child: Scaffold(
      backgroundColor: AppColors.bg,
      appBar: AppBar(
        title: Text(widget.simplified ? 'Solo canales' : 'TV en Vivo'),
        leading: widget.simplified
            ? const Icon(
                Icons.live_tv_rounded,
                color: AppColors.accent,
              )
            : const SafeBackButton(),
        actions: widget.simplified
            ? [
                IconButton(
                  style: topNavigationButtonStyle(),
                  icon: const Icon(Icons.refresh, size: 20),
                  onPressed:
                      refreshing ? null : () => _loadData(forceRefresh: true),
                ),
                Padding(
                  padding: const EdgeInsets.fromLTRB(6, 7, 12, 7),
                  child: SizedBox(
                    width: 176,
                    child: OutlinedButton.icon(
                      style: topNavigationButtonStyle(),
                      icon: const Icon(Icons.exit_to_app_rounded),
                      label: const Text('Salir del modo'),
                      onPressed: _showChannelsOnlyMenu,
                    ),
                  ),
                ),
              ]
            : [
                PopupMenuButton<String>(
                  style: topNavigationButtonStyle(),
                  icon: const Icon(Icons.sort, size: 20),
                  color: AppColors.card,
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(12),
                  ),
                  onSelected: (v) => setState(() => _sortBy = v),
                  itemBuilder: (_) => [
                    _sortItem('default', 'Por defecto'),
                    _sortItem('name', 'Por nombre'),
                  ],
                ),
                IconButton(
                  style: topNavigationButtonStyle(),
                  icon: const Icon(Icons.calendar_today_outlined, size: 20),
                  tooltip: 'EPG',
                  onPressed: _channels.isEmpty
                      ? null
                      : () {
                          Navigator.push(
                            context,
                            MaterialPageRoute(
                              builder: (_) =>
                                  EpgScreen(channels: _channels, api: _api),
                            ),
                          );
                        },
                ),
                IconButton(
                  style: topNavigationButtonStyle(),
                  icon: const Icon(Icons.refresh, size: 20),
                  onPressed:
                      refreshing ? null : () => _loadData(forceRefresh: true),
                ),
              ],
      ),
      body: MobileCanvas(
          child: Stack(
        children: [
          _loading
              ? const ContentGridShimmer()
              : widget.simplified
                  ? Padding(
                      padding: const EdgeInsets.all(10),
                      child: ContentGrid(
                        items: _channels,
                        titleKey: 'name',
                        imageKey: 'stream_icon',
                        isLive: true,
                        favoriteIds: favoriteIds,
                        onTap: _openChannel,
                        onLongPress: _toggleFavorite,
                      ),
                    )
                  : Column(
                      children: [
                        Padding(
                          padding: const EdgeInsets.fromLTRB(12, 10, 12, 6),
                          child: SearchBar2(
                            controller: _searchCtrl,
                            hint: 'Buscar canales...',
                            onClear: () => setState(() => _searchQuery = ''),
                          ),
                        ),
                        CategoryBar(
                          categories: _categories,
                          selectedCategoryId: _selectedCategoryId,
                          leadingOptions: [
                            CategoryBarOption(
                              id: _favoritesFilterId,
                              label: 'Favoritos',
                              count: _favoriteChannels.length,
                            ),
                          ],
                          categoryCounts: categoryCounts,
                          totalCount: _channels.length,
                          onSelected: _selectCategory,
                        ),
                        const SizedBox(height: 4),
                        Expanded(
                          child: ContentGrid(
                            items: _filtered,
                            titleKey: 'name',
                            imageKey: 'stream_icon',
                            isLive: true,
                            favoriteIds: favoriteIds,
                            onTap: _openChannel,
                            onLongPress: _toggleFavorite,
                          ),
                        ),
                      ],
                    ),
          if (refreshing) ContentRefreshOverlay(message: refreshMessage),
        ],
      )),
    ));
    if (!widget.simplified) return scaffold;
    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) unawaited(_showChannelsOnlyMenu());
      },
      child: scaffold,
    );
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

  Map<String, int> get _categoryCounts {
    final counts = <String, int>{};
    for (final channel in _channels) {
      for (final id in _categoryIdsFor(channel)) {
        if (id.isEmpty) continue;
        counts[id] = (counts[id] ?? 0) + 1;
      }
    }
    for (final entry in _categoryStreams.entries) {
      counts[entry.key] = entry.value.length;
    }
    return counts;
  }
}
