import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../theme/app_theme.dart';
import 'common.dart';

/// A single focus owner can reach every recommendation, including cards that
/// have not been built yet. Only visible thumbnails are decoded.
class PlayerRecommendations extends StatefulWidget {
  final List<Map<String, String>> playlist;
  final int currentIndex;
  final bool tvUi;
  final bool isSeries;
  final bool preEnd;
  final int countdown;
  final FocusNode focusNode;
  final VoidCallback onInteraction;
  final VoidCallback onCancel;
  final ValueChanged<int> onSelected;

  const PlayerRecommendations({
    super.key,
    required this.playlist,
    required this.currentIndex,
    required this.tvUi,
    required this.isSeries,
    required this.preEnd,
    required this.countdown,
    required this.focusNode,
    required this.onInteraction,
    required this.onCancel,
    required this.onSelected,
  });

  static double panelHeight(Size viewport) =>
      (viewport.height * .44).clamp(154.0, 300.0);

  @override
  State<PlayerRecommendations> createState() => _PlayerRecommendationsState();
}

class _PlayerRecommendationsState extends State<PlayerRecommendations> {
  final _scroll = ScrollController();
  int _selected = 0;
  int _action = -1; // -1: catalog, 0: cancel, 1: play selected.
  bool _focused = false;
  double _cardExtent = 228;

  int get _count => widget.playlist.length - widget.currentIndex - 1;
  int get _playlistIndex => widget.currentIndex + 1 + _selected;

  @override
  void didUpdateWidget(covariant PlayerRecommendations oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.currentIndex != oldWidget.currentIndex ||
        widget.playlist != oldWidget.playlist) {
      _selected = 0;
      _action = -1;
      if (_scroll.hasClients) _scroll.jumpTo(0);
    }
  }

  void _reveal() {
    if (!_scroll.hasClients) return;
    final left = _selected * _cardExtent;
    final right = left + _cardExtent;
    final viewport = _scroll.position.viewportDimension;
    final offset = left < _scroll.offset
        ? left
        : right > _scroll.offset + viewport
            ? right - viewport
            : _scroll.offset;
    _scroll.jumpTo(offset.clamp(0.0, _scroll.position.maxScrollExtent));
  }

  KeyEventResult _key(FocusNode node, KeyEvent event) {
    if (event is! KeyDownEvent && event is! KeyRepeatEvent) {
      return KeyEventResult.ignored;
    }
    final key = event.logicalKey;
    if (key == LogicalKeyboardKey.escape ||
        key == LogicalKeyboardKey.goBack ||
        key == LogicalKeyboardKey.browserBack) {
      widget.onCancel();
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.select ||
        key == LogicalKeyboardKey.enter ||
        key == LogicalKeyboardKey.numpadEnter ||
        key == LogicalKeyboardKey.space) {
      if (event is KeyDownEvent) {
        if (_action == 0) {
          widget.onCancel();
        } else if (_count > 0) {
          widget.onSelected(_playlistIndex);
        }
      }
      return KeyEventResult.handled;
    }
    if (!const [
      LogicalKeyboardKey.arrowLeft,
      LogicalKeyboardKey.arrowRight,
      LogicalKeyboardKey.arrowUp,
      LogicalKeyboardKey.arrowDown,
      LogicalKeyboardKey.tab,
    ].contains(key)) {
      return KeyEventResult.ignored;
    }
    widget.onInteraction();
    setState(() {
      if (key == LogicalKeyboardKey.arrowUp) _action = -1;
      if (key == LogicalKeyboardKey.arrowDown) _action = 0;
      if (key == LogicalKeyboardKey.tab) _action = (_action + 2) % 3 - 1;
      final direction = key == LogicalKeyboardKey.arrowRight ? 1 : -1;
      if (key == LogicalKeyboardKey.arrowLeft ||
          key == LogicalKeyboardKey.arrowRight) {
        if (_action < 0 && _count > 0) {
          _selected = (_selected + direction).clamp(0, _count - 1);
        } else if (_action >= 0) {
          _action = (_action + direction).clamp(0, 1);
        }
      }
    });
    _reveal();
    return KeyEventResult.handled;
  }

  @override
  void dispose() {
    _scroll.dispose();
    super.dispose();
  }

  Widget _actionButton(
      int action, String label, IconData icon, VoidCallback run) {
    final selected = _focused && _action == action;
    return Semantics(
      button: true,
      focused: selected,
      child: GestureDetector(
        key: ValueKey('recommendation-action-$action'),
        onTap: run,
        child: Container(
          height: 36,
          padding: const EdgeInsets.symmetric(horizontal: 12),
          decoration: BoxDecoration(
            color: selected ? AppColors.accentBg : AppColors.card,
            borderRadius: BorderRadius.circular(18),
            border: Border.all(
                color: selected ? AppColors.accent : Colors.white24, width: 2),
          ),
          child: Row(mainAxisSize: MainAxisSize.min, children: [
            Icon(icon,
                color: selected ? AppColors.accent : Colors.white, size: 18),
            const SizedBox(width: 6),
            Flexible(
                child: Text(label,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(color: Colors.white, fontSize: 12))),
          ]),
        ),
      ),
    );
  }

  Widget _card(int position, bool compact) {
    final index = widget.currentIndex + 1 + position;
    final item = widget.playlist[index];
    final root = item['recommendationRoot'] == 'true';
    final title = root
        ? (item['parentTitle'] ?? item['title'] ?? 'Serie')
        : widget.isSeries && (item['episodeNumber'] ?? '').isNotEmpty
            ? "E${item['episodeNumber']} · ${item['title'] ?? 'Episodio'}"
            : (item['title'] ?? 'Recomendación');
    final rating = item['rating'] ?? '';
    final detail = widget.isSeries && !root
        ? (item['seasonTitle'] ?? 'Siguiente episodio')
        : (rating.isEmpty ? '' : '★ $rating');
    final selected = _focused && _action == -1 && position == _selected;
    return Padding(
      padding: const EdgeInsets.only(right: 10),
      child: Semantics(
        button: true,
        selected: selected,
        label: '$title $detail',
        child: GestureDetector(
          key: ValueKey('recommendation-card-$index'),
          onTap: () => widget.onSelected(index),
          child: Container(
            clipBehavior: Clip.antiAlias,
            decoration: BoxDecoration(
              color: selected ? AppColors.accentBg : AppColors.card,
              borderRadius: BorderRadius.circular(12),
              border: Border.all(
                  color: selected ? AppColors.accent : Colors.white24,
                  width: 2),
            ),
            child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Expanded(
                    child: (item['imageUrl'] ?? '').isEmpty
                        ? const Icon(Icons.movie_outlined,
                            color: Colors.white38)
                        : CachedImage(
                            url: item['imageUrl']!, fit: BoxFit.cover),
                  ),
                  Padding(
                    padding: EdgeInsets.symmetric(
                        horizontal: 8, vertical: compact ? 3 : 6),
                    child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(title,
                              maxLines: compact ? 1 : 2,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                  color: Colors.white,
                                  fontSize: widget.tvUi ? 13 : 12,
                                  fontWeight: FontWeight.w700)),
                          if (!compact && detail.isNotEmpty)
                            Text(detail,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: const TextStyle(
                                    color: Colors.white60, fontSize: 11)),
                        ]),
                  ),
                ]),
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) => Focus(
        focusNode: widget.focusNode,
        autofocus: widget.tvUi,
        onFocusChange: (value) => setState(() => _focused = value),
        onKeyEvent: _key,
        child: Material(
          color: AppColors.bg,
          borderRadius: BorderRadius.circular(16),
          child: Padding(
            padding: const EdgeInsets.all(12),
            child: LayoutBuilder(builder: (context, constraints) {
              final compact = constraints.maxHeight < 180;
              _cardExtent = widget.tvUi ? 228 : 188;
              return Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Row(children: [
                      Expanded(
                          child: Text('A continuación',
                              style: TextStyle(
                                  color: Colors.white,
                                  fontWeight: FontWeight.w800,
                                  fontSize: widget.tvUi ? 19 : 16))),
                      Text('${_count == 0 ? 0 : _selected + 1} / $_count',
                          style: const TextStyle(
                              color: Colors.white60, fontSize: 12)),
                    ]),
                    const SizedBox(height: 8),
                    Expanded(
                      child: Listener(
                        onPointerDown: (_) => widget.onInteraction(),
                        child: ListView.builder(
                          controller: _scroll,
                          scrollDirection: Axis.horizontal,
                          itemExtent: _cardExtent,
                          cacheExtent: _cardExtent,
                          itemCount: _count.clamp(0, widget.playlist.length),
                          itemBuilder: (_, index) => _card(index, compact),
                        ),
                      ),
                    ),
                    const SizedBox(height: 8),
                    Row(children: [
                      Flexible(
                          child: _actionButton(
                              0,
                              widget.preEnd ? 'Seguir viendo' : 'Cancelar',
                              Icons.close_rounded,
                              widget.onCancel)),
                      const SizedBox(width: 8),
                      Flexible(
                          child: _actionButton(
                              1, 'Ver ahora', Icons.play_arrow_rounded, () {
                        if (_count > 0) widget.onSelected(_playlistIndex);
                      })),
                      if (constraints.maxWidth > 500) ...[
                        const SizedBox(width: 12),
                        Expanded(
                            child: Text(
                                widget.preEnd
                                    ? 'La película continúa'
                                    : widget.countdown > 0
                                        ? 'Reproducción automática en ${widget.countdown} s'
                                        : 'Reproducción automática cancelada',
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: const TextStyle(
                                    color: Colors.white60, fontSize: 12))),
                      ],
                    ]),
                  ]);
            }),
          ),
        ),
      );
}
