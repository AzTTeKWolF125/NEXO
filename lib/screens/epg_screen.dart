import 'dart:async';

import 'package:flutter/material.dart';

import '../config/device_mode.dart';
import '../models/models.dart';
import '../services/api_service.dart';
import '../theme/app_theme.dart';
import '../widgets/common.dart';
import '../widgets/tv_controls.dart';
import '../widgets/mobile_chrome.dart';

class EpgScreen extends StatefulWidget {
  final List channels;
  final ApiService api;

  const EpgScreen({super.key, required this.channels, required this.api});

  @override
  State<EpgScreen> createState() => _EpgScreenState();
}

class _EpgScreenState extends State<EpgScreen> {
  String? _selectedChannelId;
  String? _selectedChannelName;
  List<EpgEntry> _entries = [];
  bool _loading = false;
  final _searchCtrl = TextEditingController();
  String _searchQuery = '';
  int _loadSerial = 0;

  @override
  void initState() {
    super.initState();
    _searchCtrl.addListener(_handleSearchChanged);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _ensureSelectedChannel(force: true);
    });
  }

  @override
  void dispose() {
    _searchCtrl.removeListener(_handleSearchChanged);
    _searchCtrl.dispose();
    super.dispose();
  }

  void _handleSearchChanged() {
    final nextQuery = _searchCtrl.text.toLowerCase();
    if (_searchQuery == nextQuery) return;

    setState(() => _searchQuery = nextQuery);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _ensureSelectedChannel();
    });
  }

  List get _filteredChannels {
    if (_searchQuery.isEmpty) return widget.channels;
    return widget.channels
        .where(
          (channel) => (channel['name']?.toString() ?? '')
              .toLowerCase()
              .contains(_searchQuery),
        )
        .toList();
  }

  dynamic get _selectedChannel {
    if (_selectedChannelId == null) return null;
    for (final channel in widget.channels) {
      if ('${channel["stream_id"]}' == _selectedChannelId) {
        return channel;
      }
    }
    return null;
  }

  void _ensureSelectedChannel({bool force = false}) {
    if (!mounted) return;

    final filtered = _filteredChannels;
    if (filtered.isEmpty) {
      if (_selectedChannelId == null &&
          _selectedChannelName == null &&
          _entries.isEmpty) {
        return;
      }

      setState(() {
        _selectedChannelId = null;
        _selectedChannelName = null;
        _entries = [];
        _loading = false;
      });
      return;
    }

    final stillVisible = filtered.any(
      (channel) => '${channel["stream_id"]}' == _selectedChannelId,
    );

    if (force || !stillVisible) {
      _loadEpg(filtered.first, force: true);
    }
  }

  Future<void> _loadEpg(dynamic channel, {bool force = false}) async {
    final id = '${channel['stream_id'] ?? ''}';
    if (id.isEmpty) return;

    if (!force &&
        _selectedChannelId == id &&
        (_loading || _entries.isNotEmpty)) {
      return;
    }

    final serial = ++_loadSerial;
    setState(() {
      _selectedChannelId = id;
      _selectedChannelName = channel['name']?.toString() ?? 'Canal';
      _loading = true;
      _entries = [];
    });

    final quickEntries = await widget.api.getEpgForStream(id);

    if (!mounted || _selectedChannelId != id || serial != _loadSerial) return;

    setState(() {
      _entries = quickEntries;
      _loading = false;
    });

    unawaited(_loadFullEpgInBackground(id, serial));
  }

  Future<void> _loadFullEpgInBackground(String id, int serial) async {
    final fullEntries = await widget.api.getFullEpg(id);
    if (!mounted ||
        _selectedChannelId != id ||
        serial != _loadSerial ||
        fullEntries.isEmpty) {
      return;
    }
    if (_entries.length >= fullEntries.length) return;
    setState(() {
      _entries = fullEntries;
      _loading = false;
    });
  }

  Widget _buildChannelList({
    required bool compact,
    required bool isTv,
  }) {
    final filtered = _filteredChannels;
    if (filtered.isEmpty) {
      return const EmptyState(
        icon: Icons.search_off_rounded,
        message: 'No hay canales que coincidan con la busqueda',
      );
    }

    if (compact) {
      return SizedBox(
        height: 92,
        child: ListView.separated(
          scrollDirection: Axis.horizontal,
          padding: const EdgeInsets.fromLTRB(12, 8, 12, 6),
          itemCount: filtered.length,
          separatorBuilder: (_, __) => const SizedBox(width: 10),
          itemBuilder: (_, index) {
            final channel = filtered[index];
            return SizedBox(
              width: 176,
              child: _ChannelPickerTile(
                channel: channel,
                selected: '${channel["stream_id"]}' == _selectedChannelId,
                autofocus: index == 0 && _selectedChannelId == null,
                compact: true,
                tvMode: isTv,
                resolveImageUrl: widget.api.resolveImageUrl,
                onTap: () => _loadEpg(channel, force: true),
              ),
            );
          },
        ),
      );
    }

    return ListView.builder(
      itemCount: filtered.length,
      itemBuilder: (_, index) {
        final channel = filtered[index];
        return _ChannelPickerTile(
          channel: channel,
          selected: '${channel["stream_id"]}' == _selectedChannelId,
          autofocus: index == 0 && _selectedChannelId == null && isTv,
          compact: false,
          dense: isTv,
          tvMode: isTv,
          resolveImageUrl: widget.api.resolveImageUrl,
          onTap: () => _loadEpg(channel, force: true),
        );
      },
    );
  }

  Widget _buildEpgContent({required bool compact}) {
    final filtered = _filteredChannels;
    if (filtered.isEmpty) {
      return const EmptyState(
        icon: Icons.tv_off_outlined,
        message: 'No hay canales disponibles para mostrar programacion',
      );
    }

    if (_selectedChannelId == null) {
      return const EmptyState(
        icon: Icons.live_tv_outlined,
        message: 'Selecciona un canal para ver su programacion',
      );
    }

    if (_loading) {
      return const Center(child: CircularProgressIndicator());
    }

    if (_entries.isEmpty) {
      return const EmptyState(
        icon: Icons.event_busy_outlined,
        message: 'Sin datos EPG para este canal',
      );
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Padding(
          padding:
              EdgeInsets.fromLTRB(compact ? 14 : 18, 14, compact ? 14 : 18, 10),
          child: Row(
            children: [
              Expanded(
                child: Text(
                  _selectedChannelName ?? '',
                  style: TextStyle(
                    color: AppColors.textPrimary,
                    fontSize: compact ? 15 : 16,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ),
              IconButton(
                icon: const Icon(Icons.refresh_rounded, size: 20),
                tooltip: 'Recargar EPG',
                onPressed: () {
                  final channel = _selectedChannel;
                  if (channel != null) {
                    _loadEpg(channel, force: true);
                  }
                },
              ),
            ],
          ),
        ),
        const Divider(height: 1, color: AppColors.border),
        Expanded(
          child: ListView.builder(
            itemCount: _entries.length,
            itemBuilder: (_, index) => _EpgEntryTile(entry: _entries[index]),
          ),
        ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final size = MediaQuery.sizeOf(context);
    final isTv = DeviceMode.isTv(context);
    final compact = !isTv && size.width < 860;

    return MobileChromeScope(
        child: FocusTraversalGroup(
      child: Scaffold(
        backgroundColor: AppColors.bg,
        appBar: AppBar(
          leading: const SafeBackButton(),
          title: const Text('Guia EPG'),
          actions: [
            IconButton(
              icon: const Icon(Icons.refresh_rounded, size: 20),
              tooltip: 'Recargar',
              onPressed: () {
                final channel = _selectedChannel;
                if (channel != null) {
                  _loadEpg(channel, force: true);
                } else {
                  _ensureSelectedChannel(force: true);
                }
              },
            ),
          ],
        ),
        body: MobileCanvas(
            child: compact
                ? Column(
                    children: [
                      Padding(
                        padding: const EdgeInsets.fromLTRB(12, 10, 12, 0),
                        child: SearchBar2(
                          controller: _searchCtrl,
                          hint: 'Buscar canal...',
                          onClear: () => setState(() => _searchQuery = ''),
                        ),
                      ),
                      _buildChannelList(compact: true, isTv: false),
                      const Divider(height: 1, color: AppColors.border),
                      Expanded(child: _buildEpgContent(compact: true)),
                    ],
                  )
                : Row(
                    children: [
                      Container(
                        width: 260,
                        color: AppColors.surface,
                        child: Column(
                          children: [
                            Padding(
                              padding: const EdgeInsets.all(10),
                              child: SearchBar2(
                                controller: _searchCtrl,
                                hint: 'Buscar canal...',
                                onClear: () =>
                                    setState(() => _searchQuery = ''),
                              ),
                            ),
                            const Divider(height: 1, color: AppColors.border),
                            Expanded(
                              child:
                                  _buildChannelList(compact: false, isTv: isTv),
                            ),
                          ],
                        ),
                      ),
                      const VerticalDivider(width: 1, color: AppColors.border),
                      Expanded(child: _buildEpgContent(compact: false)),
                    ],
                  )),
      ),
    ));
  }
}

class _ChannelPickerTile extends StatelessWidget {
  final dynamic channel;
  final bool selected;
  final bool autofocus;
  final bool compact;
  final bool dense;
  final bool tvMode;
  final String Function(String) resolveImageUrl;
  final VoidCallback onTap;

  const _ChannelPickerTile({
    required this.channel,
    required this.selected,
    required this.autofocus,
    required this.compact,
    this.dense = false,
    required this.tvMode,
    required this.resolveImageUrl,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final logoUrl = _logoUrl(channel);
    final logoSize = dense ? 26.0 : (compact ? 34.0 : 38.0);
    return TvFocusableAction(
      autofocus: autofocus,
      ensureVisible: true,
      onPressed: onTap,
      builder: (context, focused) {
        final highlighted = selected || focused;
        return AnimatedScale(
          scale: tvMode && focused ? 1.035 : 1,
          duration: const Duration(milliseconds: 90),
          curve: Curves.easeOutCubic,
          child: AnimatedContainer(
            duration: const Duration(milliseconds: 120),
            margin: EdgeInsets.symmetric(
              horizontal: compact ? 0 : (dense ? 6 : 8),
              vertical: compact ? 0 : (dense ? 3 : 6),
            ),
            padding: EdgeInsets.symmetric(
              horizontal: compact ? 10 : (dense ? 8 : 12),
              vertical: compact ? 10 : (dense ? 6 : 12),
            ),
            decoration: BoxDecoration(
              color: highlighted ? AppColors.accentBg : AppColors.card,
              borderRadius: BorderRadius.circular(14),
              border: Border.all(
                color: focused
                    ? AppColors.accent
                    : selected
                        ? AppColors.accent
                        : AppColors.border,
                width: focused ? 3 : (selected ? 1.2 : 0.7),
              ),
              boxShadow: focused
                  ? [
                      BoxShadow(
                        color: AppColors.accent.withValues(alpha: 0.38),
                        blurRadius: tvMode ? 18 : 12,
                        spreadRadius: tvMode ? 2 : 1,
                      ),
                    ]
                  : null,
            ),
            child: Row(
              children: [
                ClipRRect(
                  borderRadius: BorderRadius.circular(8),
                  child: SizedBox(
                    width: logoSize,
                    height: logoSize,
                    child: CachedImage(
                      url: logoUrl,
                      fit: BoxFit.contain,
                    ),
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: Text(
                    channel['name']?.toString() ?? 'Canal',
                    maxLines: compact ? 2 : 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      color: highlighted
                          ? AppColors.textPrimary
                          : AppColors.textSecondary,
                      fontSize: dense ? 11.5 : (compact ? 12.5 : 13),
                      fontWeight:
                          highlighted ? FontWeight.w700 : FontWeight.w500,
                    ),
                  ),
                ),
                if (focused) ...[
                  const SizedBox(width: 8),
                  Container(
                    padding:
                        const EdgeInsets.symmetric(horizontal: 5, vertical: 2),
                    decoration: BoxDecoration(
                      color: AppColors.accent,
                      borderRadius: BorderRadius.circular(6),
                    ),
                    child: const Text(
                      'OK',
                      style: TextStyle(
                        color: Colors.black,
                        fontSize: 8,
                        fontWeight: FontWeight.w900,
                      ),
                    ),
                  ),
                ],
              ],
            ),
          ),
        );
      },
    );
  }

  String _logoUrl(dynamic channel) {
    if (channel is! Map) return '';
    const keys = [
      'stream_icon',
      'icon',
      'logo',
      'tvg_logo',
      'tvg-logo',
      'image',
      'imageUrl',
    ];
    for (final key in keys) {
      final value = channel[key]?.toString().trim() ?? '';
      if (value.isNotEmpty) return resolveImageUrl(value);
    }
    return '';
  }
}

class _EpgEntryTile extends StatelessWidget {
  final EpgEntry entry;

  const _EpgEntryTile({required this.entry});

  @override
  Widget build(BuildContext context) {
    final isLive = entry.isLive;
    final timeStr = '${_fmt(entry.start)} - ${_fmt(entry.end)}';

    return Container(
      decoration: const BoxDecoration(
        border: Border(
          bottom: BorderSide(color: AppColors.border, width: 0.5),
        ),
      ),
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Text(
                timeStr,
                style: TextStyle(
                  color: isLive ? AppColors.accent : AppColors.textHint,
                  fontSize: 12,
                  fontWeight: FontWeight.w600,
                ),
              ),
              if (isLive) ...[
                const SizedBox(width: 8),
                LiveBadge(animate: !MobileUi.isActive(context)),
              ],
            ],
          ),
          const SizedBox(height: 6),
          Text(
            entry.title,
            style: TextStyle(
              color: isLive ? AppColors.textPrimary : AppColors.textSecondary,
              fontSize: 14,
              fontWeight: isLive ? FontWeight.w700 : FontWeight.w500,
            ),
          ),
          if (isLive && entry.progress > 0) ...[
            const SizedBox(height: 8),
            ClipRRect(
              borderRadius: BorderRadius.circular(3),
              child: LinearProgressIndicator(
                value: entry.progress,
                minHeight: 4,
                backgroundColor: Colors.white12,
                valueColor: const AlwaysStoppedAnimation(AppColors.accent),
              ),
            ),
          ],
          if (entry.description.isNotEmpty) ...[
            const SizedBox(height: 6),
            Text(
              entry.description,
              style: const TextStyle(
                color: AppColors.textHint,
                fontSize: 12,
                height: 1.4,
              ),
              maxLines: 3,
              overflow: TextOverflow.ellipsis,
            ),
          ],
        ],
      ),
    );
  }

  String _fmt(DateTime dt) {
    final h = dt.hour.toString().padLeft(2, '0');
    final m = dt.minute.toString().padLeft(2, '0');
    return '$h:$m';
  }
}
