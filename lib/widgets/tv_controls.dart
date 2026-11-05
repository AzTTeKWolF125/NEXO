import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../config/device_mode.dart';
import '../config/platform_ui.dart';
import '../theme/app_theme.dart';
import 'tv_keyboard_dialog.dart';

/// Reveal either edge without scrolling a card that is already visible.
/// keepVisibleAtEnd alone never scrolls back toward the beginning.
void ensureTvFocusVisible(BuildContext context) {
  if (PlatformUi.isDesktop) return;
  unawaited(Scrollable.ensureVisible(
    context,
    alignmentPolicy: ScrollPositionAlignmentPolicy.keepVisibleAtStart,
  ));
  unawaited(Scrollable.ensureVisible(
    context,
    alignmentPolicy: ScrollPositionAlignmentPolicy.keepVisibleAtEnd,
  ));
}

bool _isTvPressKey(LogicalKeyboardKey key) {
  return key == LogicalKeyboardKey.enter ||
      key == LogicalKeyboardKey.numpadEnter ||
      key == LogicalKeyboardKey.select ||
      key == LogicalKeyboardKey.space;
}

bool _isTvTraversalKey(LogicalKeyboardKey key) {
  return key == LogicalKeyboardKey.arrowUp ||
      key == LogicalKeyboardKey.arrowDown ||
      key == LogicalKeyboardKey.arrowLeft ||
      key == LogicalKeyboardKey.arrowRight;
}

KeyEventResult _handleTvTraversalKey(
  BuildContext context,
  LogicalKeyboardKey key,
) {
  final direction = switch (key) {
    LogicalKeyboardKey.arrowUp => TraversalDirection.up,
    LogicalKeyboardKey.arrowDown => TraversalDirection.down,
    LogicalKeyboardKey.arrowLeft => TraversalDirection.left,
    LogicalKeyboardKey.arrowRight => TraversalDirection.right,
    _ => null,
  };

  if (direction == null) return KeyEventResult.ignored;
  // Let an ancestor scroll long, non-focusable content at a focus boundary.
  return FocusScope.of(context).focusInDirection(direction)
      ? KeyEventResult.handled
      : KeyEventResult.ignored;
}

class TvFocusableAction extends StatefulWidget {
  final Widget Function(BuildContext context, bool focused) builder;
  final VoidCallback onPressed;
  final bool autofocus;
  final FocusNode? focusNode;
  final bool enabled;
  final bool ensureVisible;
  final VoidCallback? onLongPress;
  final ValueChanged<bool>? onFocusChange;

  const TvFocusableAction({
    super.key,
    required this.builder,
    required this.onPressed,
    this.autofocus = false,
    this.focusNode,
    this.enabled = true,
    this.ensureVisible = false,
    this.onLongPress,
    this.onFocusChange,
  });

  @override
  State<TvFocusableAction> createState() => _TvFocusableActionState();
}

class _TvFocusableActionState extends State<TvFocusableAction> {
  bool _focused = false;
  DateTime? _lastActionAt;
  static const Duration _longPressDelay = Duration(milliseconds: 430);
  Timer? _pressTimer;
  LogicalKeyboardKey? _pendingPressKey;
  bool _longPressTriggered = false;

  void _triggerAction() {
    if (!widget.enabled) return;
    final now = DateTime.now();
    if (_lastActionAt != null &&
        now.difference(_lastActionAt!) < const Duration(milliseconds: 250)) {
      return;
    }
    _lastActionAt = now;
    widget.onPressed();
  }

  void _cancelPressState() {
    _pressTimer?.cancel();
    _pressTimer = null;
    _pendingPressKey = null;
    _longPressTriggered = false;
  }

  void _triggerLongPress() {
    if (_longPressTriggered || widget.onLongPress == null) return;
    _longPressTriggered = true;
    widget.onLongPress!.call();
  }

  @override
  Widget build(BuildContext context) {
    return Focus(
      focusNode: widget.focusNode,
      autofocus: widget.autofocus,
      canRequestFocus: widget.enabled,
      onFocusChange: (value) {
        if (mounted) {
          setState(() => _focused = value);
        }
        widget.onFocusChange?.call(value);
        if (value && widget.ensureVisible) {
          ensureTvFocusVisible(context);
        }
        if (!value) {
          _cancelPressState();
        }
      },
      onKeyEvent: (_, event) {
        if (!widget.enabled) return KeyEventResult.ignored;
        final key = event.logicalKey;
        if (widget.onLongPress != null &&
            event is KeyDownEvent &&
            (key == LogicalKeyboardKey.contextMenu ||
                key == LogicalKeyboardKey.info ||
                key == LogicalKeyboardKey.keyF)) {
          widget.onLongPress!.call();
          return KeyEventResult.handled;
        }
        if (_isTvPressKey(key)) {
          if (widget.onLongPress == null) {
            if (event is KeyDownEvent) {
              _triggerAction();
              return KeyEventResult.handled;
            }
            return KeyEventResult.ignored;
          }
          if (event is KeyDownEvent) {
            if (_pendingPressKey == key) return KeyEventResult.handled;
            _pendingPressKey = key;
            _longPressTriggered = false;
            _pressTimer?.cancel();
            _pressTimer = Timer(_longPressDelay, _triggerLongPress);
            return KeyEventResult.handled;
          }
          if (event is KeyRepeatEvent) {
            if (_pendingPressKey == key) {
              _pressTimer?.cancel();
              _triggerLongPress();
              return KeyEventResult.handled;
            }
            return KeyEventResult.ignored;
          }
          if (event is KeyUpEvent) {
            if (_pendingPressKey != key) return KeyEventResult.ignored;
            final shouldPress = !_longPressTriggered;
            _cancelPressState();
            if (shouldPress) _triggerAction();
            return KeyEventResult.handled;
          }
          return KeyEventResult.ignored;
        }
        if (event is! KeyDownEvent) return KeyEventResult.ignored;
        if (_isTvTraversalKey(key)) {
          _cancelPressState();
          return _handleTvTraversalKey(context, key);
        }
        if (widget.onLongPress != null && key == LogicalKeyboardKey.delete) {
          widget.onLongPress!.call();
          return KeyEventResult.handled;
        }
        return KeyEventResult.ignored;
      },
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: widget.enabled ? _triggerAction : null,
        onLongPress: widget.enabled ? widget.onLongPress : null,
        onSecondaryTap: widget.enabled ? widget.onLongPress : null,
        child: widget.builder(context, _focused),
      ),
    );
  }

  @override
  void dispose() {
    _cancelPressState();
    super.dispose();
  }
}

class TvFocusButton extends StatelessWidget {
  final String label;
  final IconData? icon;
  final VoidCallback? onPressed;
  final bool filled;
  final Color accentColor;
  final double height;
  final bool autofocus;
  final FocusNode? focusNode;
  final EdgeInsetsGeometry padding;

  const TvFocusButton({
    super.key,
    required this.label,
    required this.onPressed,
    this.icon,
    this.filled = false,
    this.accentColor = AppColors.accent,
    this.height = 50,
    this.autofocus = false,
    this.focusNode,
    this.padding = const EdgeInsets.symmetric(horizontal: 16),
  });

  @override
  Widget build(BuildContext context) {
    final enabled = onPressed != null;

    return TvFocusableAction(
      autofocus: autofocus,
      focusNode: focusNode,
      enabled: enabled,
      ensureVisible: true,
      onPressed: onPressed ?? () {},
      builder: (context, focused) {
        final lightweight =
            DeviceMode.isLowResourceDevice || DeviceMode.hasTvHardwareHint;
        final bgColor = !enabled
            ? AppColors.surface
            : filled
                ? accentColor
                : focused
                    ? AppColors.accentBg
                    : Colors.transparent;
        final fgColor = !enabled
            ? AppColors.textHint
            : filled
                ? Colors.black
                : focused
                    ? Colors.white
                    : accentColor;

        return AnimatedContainer(
          duration: Duration(milliseconds: lightweight ? 55 : 140),
          height: height,
          padding: padding,
          transform: Matrix4.identity()
            ..scaleByDouble(
              focused ? (lightweight ? 1.03 : 1.04) : 1.0,
              focused ? (lightweight ? 1.03 : 1.04) : 1.0,
              focused ? (lightweight ? 1.03 : 1.04) : 1.0,
              1,
            ),
          transformAlignment: Alignment.center,
          decoration: BoxDecoration(
            color: bgColor,
            borderRadius: BorderRadius.circular(12),
            border: Border.all(
              color: focused
                  ? Colors.white
                  : enabled
                      ? accentColor
                      : AppColors.border,
              width: focused ? 2.6 : 1.1,
            ),
            boxShadow: !focused
                ? null
                : lightweight
                    ? [
                        BoxShadow(
                          color: accentColor.withValues(alpha: 0.34),
                          blurRadius: 8,
                          spreadRadius: 1,
                        ),
                      ]
                    : [
                        BoxShadow(
                          color: Colors.white.withValues(alpha: 0.38),
                          blurRadius: 20,
                          spreadRadius: 2,
                        ),
                        BoxShadow(
                          color: accentColor.withValues(alpha: 0.30),
                          blurRadius: 28,
                        ),
                      ],
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              if (icon != null) ...[
                Icon(icon, color: fgColor, size: 20),
                const SizedBox(width: 8),
              ],
              Flexible(
                child: Text(
                  label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    color: fgColor,
                    fontSize: 14,
                    fontWeight: FontWeight.w800,
                  ),
                ),
              ),
            ],
          ),
        );
      },
    );
  }
}

class TvInputFieldTile extends StatelessWidget {
  final TextEditingController controller;
  final String label;
  final IconData icon;
  final String hint;
  final bool obscureText;
  final bool autofocus;
  final bool ensureVisible;
  final bool preserveWhitespace;
  final TextInputType keyboardType;
  final ValueChanged<String>? onChanged;

  const TvInputFieldTile({
    super.key,
    required this.controller,
    required this.label,
    required this.icon,
    required this.hint,
    this.obscureText = false,
    this.autofocus = false,
    this.ensureVisible = false,
    this.preserveWhitespace = false,
    this.keyboardType = TextInputType.text,
    this.onChanged,
  });

  String _displayValue() {
    final value = _preserveResult ? controller.text : controller.text.trim();
    if (value.isEmpty) return hint;
    if (!obscureText) return value;
    return List.filled(value.length.clamp(4, 12), '*').join();
  }

  bool get _preserveResult => preserveWhitespace || obscureText;

  Future<void> _edit(BuildContext context) async {
    final result = await showTvKeyboardDialog(
      context,
      title: label,
      initialValue: controller.text,
      hint: hint,
      keyboardType: obscureText
          ? TvKeyboardType.password
          : keyboardType == TextInputType.url
              ? TvKeyboardType.url
              : TvKeyboardType.text,
      obscureText: obscureText,
      preserveWhitespace: _preserveResult,
    );

    if (result == null) return;
    controller.text = _preserveResult ? result : result.trim();
    onChanged?.call(controller.text);
  }

  @override
  Widget build(BuildContext context) {
    return TvFocusableAction(
      autofocus: autofocus,
      ensureVisible: ensureVisible,
      onPressed: () => _edit(context),
      builder: (context, focused) {
        final hasValue =
            (_preserveResult ? controller.text : controller.text.trim())
                .isNotEmpty;
        return AnimatedContainer(
          duration: const Duration(milliseconds: 140),
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 14),
          decoration: BoxDecoration(
            color: AppColors.card,
            borderRadius: BorderRadius.circular(14),
            border: Border.all(
              color: focused ? AppColors.accent : AppColors.border,
              width: focused ? 2.4 : 0.6,
            ),
            boxShadow: focused
                ? [
                    BoxShadow(
                      color: AppColors.accent.withValues(alpha: 0.38),
                      blurRadius: 24,
                      spreadRadius: 3,
                    ),
                  ]
                : null,
          ),
          child: Row(
            children: [
              Icon(icon, color: AppColors.textHint, size: 20),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      label,
                      style: const TextStyle(
                        color: AppColors.textHint,
                        fontSize: 12,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    const SizedBox(height: 4),
                    Text(
                      _displayValue(),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        color: hasValue
                            ? AppColors.textPrimary
                            : AppColors.textHint,
                        fontSize: 15,
                        fontWeight:
                            hasValue ? FontWeight.w600 : FontWeight.w400,
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 12),
              Icon(
                Icons.edit_outlined,
                color: focused ? AppColors.accent : AppColors.textHint,
                size: 18,
              ),
            ],
          ),
        );
      },
    );
  }
}

class TvNativeInputField extends StatefulWidget {
  final TextEditingController controller;
  final FocusNode focusNode;
  final FocusNode? nextFocusNode;
  final String label;
  final IconData icon;
  final String hint;
  final bool obscureText;
  final bool autofocus;
  final TextInputType keyboardType;
  final TextInputAction textInputAction;
  final ValueChanged<String>? onChanged;
  final VoidCallback? onDone;

  const TvNativeInputField({
    super.key,
    required this.controller,
    required this.focusNode,
    required this.label,
    required this.icon,
    required this.hint,
    this.nextFocusNode,
    this.obscureText = false,
    this.autofocus = false,
    this.keyboardType = TextInputType.text,
    this.textInputAction = TextInputAction.next,
    this.onChanged,
    this.onDone,
  });

  @override
  State<TvNativeInputField> createState() => _TvNativeInputFieldState();
}

class _TvInputFocusCoordinator {
  static FocusNode? _openWhenFocused;

  static void openNext(FocusNode node) {
    _openWhenFocused = node;
  }

  static bool consume(FocusNode node) {
    if (!identical(_openWhenFocused, node)) return false;
    _openWhenFocused = null;
    return true;
  }
}

class _TvNativeInputFieldState extends State<TvNativeInputField> {
  bool _focused = false;
  bool _editing = false;

  @override
  void initState() {
    super.initState();
    widget.focusNode.addListener(_handleFocusChange);
  }

  @override
  void didUpdateWidget(covariant TvNativeInputField oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.focusNode != widget.focusNode) {
      oldWidget.focusNode.removeListener(_handleFocusChange);
      widget.focusNode.addListener(_handleFocusChange);
    }
  }

  @override
  void dispose() {
    widget.focusNode.removeListener(_handleFocusChange);
    super.dispose();
  }

  void _handleFocusChange() {
    if (!mounted) return;
    final focused = widget.focusNode.hasFocus;
    setState(() => _focused = focused);
    if (focused && _TvInputFocusCoordinator.consume(widget.focusNode)) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted || !widget.focusNode.hasFocus) return;
        unawaited(_editWithRemote());
      });
    }
  }

  TvKeyboardType get _remoteKeyboardType {
    if (widget.obscureText) return TvKeyboardType.password;
    if (widget.keyboardType == TextInputType.url) return TvKeyboardType.url;
    if (widget.textInputAction == TextInputAction.search) {
      return TvKeyboardType.search;
    }
    return TvKeyboardType.text;
  }

  Future<void> _editWithRemote() async {
    if (!mounted || _editing) return;
    _editing = true;
    widget.focusNode.requestFocus();
    await SystemChannels.textInput.invokeMethod<void>('TextInput.hide');
    if (!mounted) {
      _editing = false;
      return;
    }

    await Scrollable.ensureVisible(
      context,
      duration: const Duration(milliseconds: 100),
      alignment: 0.08,
      alignmentPolicy: ScrollPositionAlignmentPolicy.explicit,
    );
    if (!mounted) {
      _editing = false;
      return;
    }

    final originalValue = widget.controller.text;
    final result = await showTvRemoteKeyboard(
      context,
      title: widget.label,
      initialValue: originalValue,
      keyboardType: _remoteKeyboardType,
      obscureText: widget.obscureText,
      nextAction: widget.nextFocusNode != null,
      onChanged: (value) {
        if (!mounted) return;
        widget.controller.value = TextEditingValue(
          text: value,
          selection: TextSelection.collapsed(offset: value.length),
        );
        widget.onChanged?.call(value);
        setState(() {});
      },
    );

    if (!mounted) return;
    _editing = false;
    if (result == null) {
      widget.controller.value = TextEditingValue(
        text: originalValue,
        selection: TextSelection.collapsed(offset: originalValue.length),
      );
      widget.onChanged?.call(originalValue);
      setState(() {});
      return;
    }

    widget.controller.value = TextEditingValue(
      text: result,
      selection: TextSelection.collapsed(offset: result.length),
    );
    widget.onChanged?.call(result);
    setState(() {});
    _completeEditing();
  }

  void _completeEditing() {
    if (widget.nextFocusNode != null) {
      _TvInputFocusCoordinator.openNext(widget.nextFocusNode!);
      FocusScope.of(context).requestFocus(widget.nextFocusNode);
      return;
    }
    widget.onDone?.call();
  }

  KeyEventResult _handleFieldKey(FocusNode _, KeyEvent event) {
    final key = event.logicalKey;
    if (_isTvPressKey(key)) {
      if (event is KeyDownEvent) unawaited(_editWithRemote());
      return KeyEventResult.handled;
    }
    if (event is! KeyDownEvent && event is! KeyRepeatEvent) {
      return KeyEventResult.ignored;
    }
    if (_isTvTraversalKey(key)) {
      return _handleTvTraversalKey(context, key);
    }
    if (key == LogicalKeyboardKey.backspace ||
        key == LogicalKeyboardKey.delete) {
      final characters = widget.controller.text.characters;
      if (characters.isNotEmpty) {
        final value = characters.take(characters.length - 1).toString();
        widget.controller.value = TextEditingValue(
          text: value,
          selection: TextSelection.collapsed(offset: value.length),
        );
        widget.onChanged?.call(value);
        setState(() {});
      }
      return KeyEventResult.handled;
    }
    final character = event.character;
    if (character != null &&
        character.isNotEmpty &&
        character.runes.every((rune) => rune >= 32)) {
      final value = '${widget.controller.text}$character';
      widget.controller.value = TextEditingValue(
        text: value,
        selection: TextSelection.collapsed(offset: value.length),
      );
      widget.onChanged?.call(value);
      setState(() {});
      return KeyEventResult.handled;
    }
    return KeyEventResult.ignored;
  }

  String _displayValue() {
    final value = widget.controller.text;
    if (value.trim().isEmpty) return widget.hint;
    if (!widget.obscureText) return value;
    return List.filled(value.characters.length.clamp(4, 18), '•').join();
  }

  @override
  Widget build(BuildContext context) {
    return AnimatedContainer(
      duration: const Duration(milliseconds: 140),
      decoration: BoxDecoration(
        color: AppColors.card,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(
          color: _focused ? AppColors.accent : AppColors.border,
          width: _focused ? 2.4 : 0.6,
        ),
        boxShadow: _focused
            ? [
                BoxShadow(
                  color: AppColors.accent.withValues(alpha: 0.40),
                  blurRadius: 24,
                  spreadRadius: 3,
                ),
              ]
            : null,
      ),
      child: Focus(
        focusNode: widget.focusNode,
        autofocus: widget.autofocus,
        onKeyEvent: _handleFieldKey,
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: _editWithRemote,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 14),
            child: Row(
              children: [
                Icon(
                  widget.icon,
                  color: _focused ? AppColors.accent : AppColors.textHint,
                  size: 20,
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        widget.label,
                        style: TextStyle(
                          color:
                              _focused ? AppColors.accent : AppColors.textHint,
                          fontSize: 12,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                      const SizedBox(height: 4),
                      Text(
                        _displayValue(),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          color: widget.controller.text.trim().isEmpty
                              ? AppColors.textHint
                              : AppColors.textPrimary,
                          fontSize: 15,
                          fontWeight: widget.controller.text.trim().isEmpty
                              ? FontWeight.w400
                              : FontWeight.w600,
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(width: 12),
                Icon(
                  Icons.keyboard_outlined,
                  color: _focused ? AppColors.accent : AppColors.textHint,
                  size: 20,
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
