import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../theme/app_theme.dart';
import 'common.dart';

/// One focus owner navigates a virtualized catalog. Offscreen episodes need
/// neither a mounted widget nor their own FocusNode to be selected.
class PlayerEpisodeShelf extends StatefulWidget {
  final List<Map<String, String>> playlist;
  final int currentIndex;
  final bool tvUi;
  final ValueChanged<int> onSelected;
  final VoidCallback onExit;
  final VoidCallback onInteraction;

  const PlayerEpisodeShelf({
    super.key,
    required this.playlist,
    required this.currentIndex,
    required this.tvUi,
    required this.onSelected,
    required this.onExit,
    required this.onInteraction,
  });

  @override
  State<PlayerEpisodeShelf> createState() => _PlayerEpisodeShelfState();
}

class _PlayerEpisodeShelfState extends State<PlayerEpisodeShelf> {
  final _focus = FocusNode(debugLabel: 'episode_shelf');
  late ScrollController _vertical;
  final _horizontal = <int, ScrollController>{};
  late List<MapEntry<String, List<int>>> _groups;
  int _row = 0;
  int _column = 0;
  bool _focused = false;

  double get _cardWidth => widget.tvUi ? 190 : 160;
  double get _cardHeight => widget.tvUi ? 82 : 72;
  double get _rowExtent => _cardHeight + 35;

  @override
  void initState() {
    super.initState();
    final groups = <String, List<int>>{};
    for (var i = 0; i < widget.playlist.length; i++) {
      final item = widget.playlist[i];
      if (item['recommendationRoot'] == 'true') continue;
      final season =
          item['seasonTitle'] ?? 'Temporada ${item['seasonKey'] ?? ''}';
      groups.putIfAbsent(season.trim(), () => []).add(i);
    }
    _groups = groups.entries.toList();
    for (var r = 0; r < _groups.length; r++) {
      final c = _groups[r].value.indexOf(widget.currentIndex);
      if (c >= 0) {
        _row = r;
        _column = c;
        break;
      }
    }
    _vertical = ScrollController(initialScrollOffset: _row * _rowExtent);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && widget.tvUi) _focus.requestFocus();
    });
  }

  ScrollController _rowController(int row) => _horizontal.putIfAbsent(
        row,
        () => ScrollController(
          initialScrollOffset: row == _row ? _column * (_cardWidth + 12) : 0,
        ),
      );

  void _revealSelection() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      if (_vertical.hasClients) {
        _vertical.jumpTo(
            (_row * _rowExtent).clamp(0.0, _vertical.position.maxScrollExtent));
      }
      // The vertical jump may mount another season on the next frame.
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted) return;
        final controller = _rowController(_row);
        if (!controller.hasClients) return;
        final left = _column * (_cardWidth + 12);
        final right = left + _cardWidth;
        final viewport = controller.position.viewportDimension;
        final target = left < controller.offset
            ? left
            : right > controller.offset + viewport
                ? right - viewport
                : controller.offset;
        controller
            .jumpTo(target.clamp(0.0, controller.position.maxScrollExtent));
      });
      WidgetsBinding.instance.scheduleFrame();
    });
  }

  KeyEventResult _handleKey(FocusNode node, KeyEvent event) {
    if (event is! KeyDownEvent && event is! KeyRepeatEvent) {
      return KeyEventResult.ignored;
    }
    if (_groups.isEmpty) return KeyEventResult.ignored;
    final key = event.logicalKey;
    widget.onInteraction();
    if (key == LogicalKeyboardKey.escape ||
        key == LogicalKeyboardKey.goBack ||
        key == LogicalKeyboardKey.browserBack) {
      widget.onExit();
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.enter ||
        key == LogicalKeyboardKey.select ||
        key == LogicalKeyboardKey.numpadEnter ||
        key == LogicalKeyboardKey.space) {
      if (event is KeyDownEvent) {
        widget.onSelected(_groups[_row].value[_column]);
      }
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.arrowUp && _row == 0) {
      widget.onExit();
      return KeyEventResult.handled;
    }
    if (![
      LogicalKeyboardKey.arrowUp,
      LogicalKeyboardKey.arrowDown,
      LogicalKeyboardKey.arrowLeft,
      LogicalKeyboardKey.arrowRight
    ].contains(key)) {
      return KeyEventResult.ignored;
    }
    setState(() {
      if (key == LogicalKeyboardKey.arrowUp) _row--;
      if (key == LogicalKeyboardKey.arrowDown) {
        _row = (_row + 1).clamp(0, _groups.length - 1);
      }
      if (key == LogicalKeyboardKey.arrowLeft) _column--;
      if (key == LogicalKeyboardKey.arrowRight) _column++;
      _column = _column.clamp(0, _groups[_row].value.length - 1);
    });
    _revealSelection();
    return KeyEventResult.handled;
  }

  @override
  void dispose() {
    _focus.dispose();
    _vertical.dispose();
    for (final controller in _horizontal.values) {
      controller.dispose();
    }
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Focus(
        focusNode: _focus,
        autofocus: widget.tvUi,
        onFocusChange: (focused) => setState(() => _focused = focused),
        onKeyEvent: _handleKey,
        child: DecoratedBox(
          decoration: BoxDecoration(
            color: Colors.black.withValues(alpha: 0.38),
            borderRadius: BorderRadius.circular(14),
            border: Border.all(color: Colors.white12),
          ),
          child: ListView.builder(
            controller: _vertical,
            itemExtent: _rowExtent,
            itemCount: _groups.length,
            padding: const EdgeInsets.fromLTRB(12, 8, 12, 8),
            itemBuilder: (context, row) => Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                SizedBox(
                    height: 27,
                    child: Text(_groups[row].key,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                            color: Colors.white,
                            fontSize: widget.tvUi ? 13 : 12,
                            fontWeight: FontWeight.w800))),
                SizedBox(
                  height: _cardHeight,
                  child: ListView.separated(
                    controller: _rowController(row),
                    scrollDirection: Axis.horizontal,
                    itemCount: _groups[row].value.length,
                    separatorBuilder: (_, __) => const SizedBox(width: 12),
                    itemBuilder: (context, column) {
                      final index = _groups[row].value[column];
                      final item = widget.playlist[index];
                      final focused =
                          _focused && row == _row && column == _column;
                      final number = item['episodeNumber'] ?? '';
                      final title =
                          item['episodeTitle'] ?? item['title'] ?? 'Episodio';
                      return Semantics(
                        selected: focused,
                        button: true,
                        label: '$number $title',
                        child: GestureDetector(
                          key: ValueKey('episode-card-$index'),
                          onTap: () => widget.onSelected(index),
                          child: AnimatedContainer(
                            duration: const Duration(milliseconds: 100),
                            width: _cardWidth,
                            clipBehavior: Clip.antiAlias,
                            decoration: BoxDecoration(
                              color: const Color(0xFF171A1F),
                              borderRadius: BorderRadius.circular(12),
                              border: Border.all(
                                  width: focused ? 3 : 1.4,
                                  color: focused
                                      ? Colors.white
                                      : index == widget.currentIndex
                                          ? AppColors.accent
                                          : Colors.white24),
                            ),
                            child: Stack(fit: StackFit.expand, children: [
                              if ((item['imageUrl'] ?? '').isNotEmpty)
                                CachedImage(
                                    url: item['imageUrl']!, fit: BoxFit.cover),
                              const DecoratedBox(
                                  decoration: BoxDecoration(
                                      gradient: LinearGradient(
                                          begin: Alignment.topCenter,
                                          end: Alignment.bottomCenter,
                                          colors: [
                                    Colors.transparent,
                                    Color(0xEE000000)
                                  ]))),
                              Positioned(
                                  left: 9,
                                  right: 9,
                                  bottom: 8,
                                  child: Text(
                                      '${number.isEmpty ? '' : 'E$number · '}$title',
                                      maxLines: 2,
                                      overflow: TextOverflow.ellipsis,
                                      style: TextStyle(
                                          color: Colors.white,
                                          fontSize: widget.tvUi ? 13 : 11,
                                          fontWeight: FontWeight.w800))),
                              if (index == widget.currentIndex)
                                const Positioned(
                                    top: 7,
                                    right: 7,
                                    child: Icon(Icons.play_circle_fill_rounded,
                                        color: AppColors.accent, size: 24)),
                            ]),
                          ),
                        ),
                      );
                    },
                  ),
                ),
              ],
            ),
          ),
        ),
      );
}
