import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../theme/app_theme.dart';

/// A single focus owner and an indexed scroll position keep long track lists
/// navigable even when the focused row has not been built yet.
class PlayerTrackSheet extends StatefulWidget {
  const PlayerTrackSheet({
    super.key,
    required this.title,
    required this.tracks,
    required this.onTrackSelected,
    this.subtitles = false,
    this.subtitleScale = 1,
    this.onSubtitleScaleChanged,
  });

  final String title;
  final List<Map<dynamic, dynamic>> tracks;
  final Future<void> Function(String? id) onTrackSelected;
  final bool subtitles;
  final double subtitleScale;
  final Future<void> Function(double scale)? onSubtitleScaleChanged;

  @override
  State<PlayerTrackSheet> createState() => _PlayerTrackSheetState();
}

class _PlayerTrackSheetState extends State<PlayerTrackSheet> {
  double _rowHeight = 76;
  static const _sizes = [
    ('Pequeño', .8),
    ('Normal', 1.0),
    ('Grande', 1.25),
    ('Muy grande', 1.5)
  ];
  final _focus = FocusNode(debugLabel: 'player_track_sheet');
  late final ScrollController _scroll;
  late final List<_TrackOption> _options;
  late double _scale;
  String? _selectedId;
  String? _committedId;
  String? _desiredId;
  String? _error;
  int _focusedIndex = 0;
  bool _activationArmed = false;
  bool _visibilityScheduled = false;
  bool _selectionPending = false;
  bool _selectionInFlight = false;

  @override
  void initState() {
    super.initState();
    _scale = widget.subtitleScale;
    for (final track in widget.tracks) {
      if (track['selected'] == true) {
        _selectedId = '${track['id']}';
        break;
      }
    }
    _committedId = _selectedId;
    _options = [
      if (widget.subtitles) const _TrackOption('off', 'Desactivados'),
      for (final track in widget.tracks)
        _TrackOption('track-${track['id']}',
            '${track['displayLabel'] ?? track['label'] ?? 'Pista'}',
            trackId: '${track['id']}'),
      if (widget.subtitles)
        for (final size in _sizes)
          _TrackOption('size-${size.$2}', 'Tamaño · ${size.$1}',
              scale: size.$2),
    ];
    final selectedIndex = _options.indexWhere(
        (option) => option.scale == null && option.trackId == _selectedId);
    _focusedIndex = selectedIndex < 0 ? 0 : selectedIndex;
    _scroll = ScrollController(
        initialScrollOffset: (_focusedIndex * _rowHeight - _rowHeight)
            .clamp(0, double.infinity));
    _ensureFocusedVisible();
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _rowHeight = (MediaQuery.textScalerOf(context).scale(18) * 2.5 + 24)
        .clamp(76, double.infinity);
    _ensureFocusedVisible();
  }

  @override
  void dispose() {
    _focus.dispose();
    _scroll.dispose();
    super.dispose();
  }

  void _ensureFocusedVisible() {
    if (_visibilityScheduled) return;
    _visibilityScheduled = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _visibilityScheduled = false;
      if (!mounted || !_scroll.hasClients) return;
      final position = _scroll.position;
      final top = _focusedIndex * _rowHeight;
      final bottom = top + _rowHeight;
      final offset = top < position.pixels
          ? top
          : bottom > position.pixels + position.viewportDimension
              ? bottom - position.viewportDimension
              : position.pixels;
      _scroll.jumpTo(offset.clamp(0, position.maxScrollExtent));
    });
  }

  void _move(int delta) {
    if (_options.isEmpty) return;
    setState(() =>
        _focusedIndex = (_focusedIndex + delta).clamp(0, _options.length - 1));
    _ensureFocusedVisible();
  }

  void _activate(int index) {
    final option = _options[index];
    _focus.requestFocus();
    setState(() {
      _focusedIndex = index;
      _error = null;
      if (option.scale != null) {
        _scale = option.scale!;
      } else {
        _selectedId = option.trackId;
      }
    });
    if (option.scale != null) {
      final operation = widget.onSubtitleScaleChanged?.call(option.scale!);
      if (operation != null) {
        unawaited(operation.catchError((Object _) {
          if (mounted) setState(() => _error = 'No se pudo cambiar el tamaño.');
        }));
      }
      return;
    }
    _desiredId = option.trackId;
    _selectionPending = true;
    if (!_selectionInFlight) unawaited(_drainSelection());
  }

  Future<void> _drainSelection() async {
    _selectionInFlight = true;
    // Coalesce repeated selections while a backend operation is pending. The
    // last choice still applies if the user closes the sheet immediately.
    while (_selectionPending) {
      _selectionPending = false;
      final target = _desiredId;
      try {
        await widget.onTrackSelected(target);
        _committedId = target;
      } catch (_) {
        if (mounted && !_selectionPending) {
          setState(() {
            _selectedId = _committedId;
            _error = 'No se pudo aplicar la pista. Intenta otra opción.';
          });
        }
      }
    }
    _selectionInFlight = false;
  }

  KeyEventResult _onKey(FocusNode _, KeyEvent event) {
    final key = event.logicalKey;
    final down = event is KeyDownEvent || event is KeyRepeatEvent;
    if (key == LogicalKeyboardKey.arrowUp ||
        key == LogicalKeyboardKey.arrowDown) {
      if (down) _move(key == LogicalKeyboardKey.arrowUp ? -1 : 1);
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.arrowLeft ||
        key == LogicalKeyboardKey.arrowRight) {
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.select ||
        key == LogicalKeyboardKey.enter ||
        key == LogicalKeyboardKey.numpadEnter ||
        key == LogicalKeyboardKey.space) {
      if (event is KeyDownEvent) _activationArmed = true;
      if (event is KeyUpEvent && _activationArmed && _options.isNotEmpty) {
        _activationArmed = false;
        _activate(_focusedIndex);
      }
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.escape || key == LogicalKeyboardKey.goBack) {
      if (event is KeyDownEvent) Navigator.of(context).maybePop();
      return KeyEventResult.handled;
    }
    return KeyEventResult.ignored;
  }

  @override
  Widget build(BuildContext context) {
    return SafeArea(
      child: SizedBox(
        height: MediaQuery.sizeOf(context).height * .7,
        child: Focus(
          focusNode: _focus,
          autofocus: true,
          onKeyEvent: _onKey,
          child: Column(children: [
            Padding(
              padding:
                  const EdgeInsets.only(left: 24, right: 12, top: 8, bottom: 8),
              child: Row(children: [
                Icon(
                    widget.subtitles
                        ? Icons.subtitles_rounded
                        : Icons.graphic_eq_rounded,
                    color: AppColors.accent),
                const SizedBox(width: 14),
                Expanded(
                    child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                      Text(widget.title,
                          style: const TextStyle(
                              color: Colors.white,
                              fontSize: 20,
                              fontWeight: FontWeight.w600)),
                      Text('${widget.tracks.length} pistas disponibles',
                          style: const TextStyle(
                              color: Colors.white70, fontSize: 14)),
                    ])),
                ExcludeFocus(
                    child: IconButton(
                        tooltip: 'Cerrar',
                        onPressed: () => Navigator.of(context).maybePop(),
                        icon: const Icon(Icons.close, color: Colors.white))),
              ]),
            ),
            if (_error != null)
              Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 24),
                  child: Text(_error!,
                      style: const TextStyle(color: Colors.orangeAccent))),
            Expanded(
              child: ListView.builder(
                key: const ValueKey('player-track-list'),
                controller: _scroll,
                padding: EdgeInsets.zero,
                itemExtent: _rowHeight,
                itemCount: _options.length,
                itemBuilder: (context, index) {
                  final option = _options[index];
                  final focused = index == _focusedIndex;
                  final selected = option.scale == null
                      ? option.trackId == _selectedId
                      : (option.scale! - _scale).abs() < .01;
                  return Semantics(
                    button: true,
                    selected: selected,
                    label: option.title,
                    child: GestureDetector(
                      key: ValueKey('player-track-${option.key}'),
                      behavior: HitTestBehavior.opaque,
                      onTap: () => _activate(index),
                      child: Container(
                        margin: const EdgeInsets.symmetric(
                            horizontal: 12, vertical: 3),
                        padding: const EdgeInsets.symmetric(
                            horizontal: 18, vertical: 8),
                        decoration: BoxDecoration(
                          color: focused
                              ? AppColors.accent.withValues(alpha: .18)
                              : selected
                                  ? AppColors.accent.withValues(alpha: .07)
                                  : Colors.transparent,
                          borderRadius: BorderRadius.circular(12),
                          border: Border.all(
                              width: 2,
                              color: focused
                                  ? AppColors.accent
                                  : Colors.transparent),
                        ),
                        child: Row(children: [
                          Icon(
                              selected
                                  ? Icons.radio_button_checked
                                  : option.scale != null
                                      ? Icons.text_fields_rounded
                                      : Icons.radio_button_off,
                              color: focused ? AppColors.accent : Colors.white),
                          const SizedBox(width: 18),
                          Expanded(
                              child: Text(option.title,
                                  maxLines: 2,
                                  overflow: TextOverflow.ellipsis,
                                  style: TextStyle(
                                      color: Colors.white,
                                      fontWeight: selected
                                          ? FontWeight.w600
                                          : FontWeight.normal,
                                      fontSize: 18))),
                        ]),
                      ),
                    ),
                  );
                },
              ),
            ),
          ]),
        ),
      ),
    );
  }
}

class _TrackOption {
  const _TrackOption(this.key, this.title, {this.trackId, this.scale});
  final String key;
  final String title;
  final String? trackId;
  final double? scale;
}
