import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../config/device_mode.dart';
import '../theme/app_theme.dart';
import 'tv_controls.dart';
import 'tv_motion.dart';

/// Scoped to shell/catalog controls: minimal/reduced motion uses no ticker.
class TvCatalogFocusSurface extends StatelessWidget {
  final bool focused;
  final double? height;
  final EdgeInsetsGeometry padding;
  final BoxDecoration decoration;
  final Widget child;

  const TvCatalogFocusSurface({
    super.key,
    required this.focused,
    this.height,
    this.padding = EdgeInsets.zero,
    required this.decoration,
    required this.child,
  });

  @override
  Widget build(BuildContext context) {
    final motion = TvMotionSpec.of(context);
    if (!motion.animate) {
      return Container(
          height: height,
          padding: padding,
          decoration: decoration,
          child: child);
    }
    return AnimatedContainer(
      duration: motion.duration,
      curve: Curves.easeOutCubic,
      transform: focused
          ? Matrix4.diagonal3Values(motion.focusScale, motion.focusScale, 1)
          : Matrix4.identity(),
      transformAlignment: Alignment.center,
      height: height,
      padding: padding,
      decoration: decoration,
      child: child,
    );
  }
}

/// Catalog navigation only. Player buttons keep their existing controls/style.
class TvCatalogNavigationCard extends StatelessWidget {
  final String title;
  final String subtitle;
  final IconData icon;
  final VoidCallback onPressed;
  final VoidCallback? onRefresh;
  final bool refreshing;
  final String? refreshLabel;
  final bool autofocus;

  const TvCatalogNavigationCard({
    super.key,
    required this.title,
    required this.subtitle,
    required this.icon,
    required this.onPressed,
    this.onRefresh,
    this.refreshing = false,
    this.refreshLabel,
    this.autofocus = false,
  });

  @override
  Widget build(BuildContext context) {
    final extraTextHeight =
        (MediaQuery.textScalerOf(context).scale(18) - 18).clamp(0, 60);
    return Semantics(
      button: true,
      child: TvFocusableAction(
        autofocus: autofocus,
        ensureVisible: true,
        onPressed: onPressed,
        onLongPress: refreshing ? null : onRefresh,
        builder: (context, focused) => TvCatalogFocusSurface(
          key: const ValueKey('tv-catalog-navigation-surface'),
          focused: focused,
          height: 152 + extraTextHeight * 4,
          padding: const EdgeInsets.all(18),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(18),
            gradient: LinearGradient(
              begin: Alignment.topLeft,
              end: Alignment.bottomRight,
              colors: focused
                  ? const [Color(0xFF173849), Color(0xFF111D2A)]
                  : const [Color(0xFF142130), Color(0xFF0E1621)],
            ),
            // Reserve the border width so focus never changes the layout.
            border: Border.all(
              color: focused
                  ? Colors.white
                  : AppColors.accent.withValues(alpha: 0.18),
              width: 2.5,
            ),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(children: [
                Container(
                  width: 36,
                  height: 36,
                  decoration: BoxDecoration(
                    color: focused ? AppColors.accent : AppColors.accentBg,
                    borderRadius: BorderRadius.circular(11),
                  ),
                  child: Icon(icon,
                      size: 22,
                      color: focused ? Colors.black : AppColors.accent),
                ),
                const Spacer(),
                if (onRefresh != null)
                  Tooltip(
                    message: refreshing
                        ? refreshLabel ?? 'Actualizando $title'
                        : 'Mantén Aceptar para actualizar $title',
                    child: Icon(
                      refreshing ? Icons.sync_rounded : Icons.refresh_rounded,
                      color:
                          focused ? AppColors.accent : AppColors.textSecondary,
                      size: 19,
                    ),
                  ),
                const SizedBox(width: 12),
                const Icon(Icons.arrow_outward_rounded,
                    size: 19, color: AppColors.textSecondary),
              ]),
              const Spacer(),
              Text(title,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                      fontSize: 20, height: 1.15, fontWeight: FontWeight.w800)),
              const SizedBox(height: 5),
              Text(refreshing ? refreshLabel ?? 'Actualizando…' : subtitle,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                      color: AppColors.textSecondary,
                      fontSize: 13,
                      height: 1.2)),
            ],
          ),
        ),
      ),
    );
  }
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
  FocusScope.of(context).focusInDirection(direction);
  return KeyEventResult.handled;
}

class TvFocusCard extends StatefulWidget {
  final bool isTv;
  final String title;
  final IconData icon;
  final List<Color> colors;
  final VoidCallback onTap;

  const TvFocusCard({
    super.key,
    required this.isTv,
    required this.title,
    required this.icon,
    required this.colors,
    required this.onTap,
  });

  @override
  State<TvFocusCard> createState() => _TvFocusCardState();
}

class _TvFocusCardState extends State<TvFocusCard> {
  bool focused = false;
  DateTime? _lastTapAt;

  void _triggerTap() {
    final now = DateTime.now();
    if (_lastTapAt != null &&
        now.difference(_lastTapAt!) < const Duration(milliseconds: 250)) {
      return;
    }
    _lastTapAt = now;
    widget.onTap();
  }

  @override
  Widget build(BuildContext context) {
    final lightweight =
        DeviceMode.isLowResourceDevice || DeviceMode.hasTvHardwareHint;
    final card = AnimatedContainer(
      duration: Duration(milliseconds: lightweight ? 55 : 160),
      transform: Matrix4.identity()
        ..scaleByDouble(
          focused ? (lightweight ? 1.015 : 1.07) : 1.0,
          focused ? (lightweight ? 1.015 : 1.07) : 1.0,
          focused ? (lightweight ? 1.015 : 1.07) : 1.0,
          1,
        ),
      // Anclar el transform desde el centro para evitar saltos visuales
      transformAlignment: Alignment.center,
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(24),
        gradient: LinearGradient(colors: widget.colors),
        boxShadow: lightweight
            ? null
            : [
                BoxShadow(
                  color: focused
                      ? AppColors.accent.withValues(alpha: 0.55)
                      : Colors.black26,
                  blurRadius: focused ? 28 : 10,
                  spreadRadius: focused ? 4 : 0,
                ),
              ],
        border: Border.all(
          color: focused ? AppColors.accent : Colors.white10,
          width: focused ? 3 : 1,
        ),
      ),
      child: Center(
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Icon(widget.icon, color: Colors.white, size: widget.isTv ? 68 : 52),
            const SizedBox(height: 14),
            Text(
              widget.title,
              style: TextStyle(
                color: Colors.white,
                fontSize: widget.isTv ? 26 : 18,
                fontWeight: FontWeight.w800,
              ),
            ),
          ],
        ),
      ),
    );

    // Modo móvil: InkWell normal (touch)
    if (!widget.isTv) {
      return InkWell(
        borderRadius: BorderRadius.circular(24),
        onTap: _triggerTap,
        child: card,
      );
    }

    // Modo TV: Focus con onKeyEvent para D-pad + GestureDetector para touch
    return Focus(
      onFocusChange: (v) => setState(() => focused = v),
      onKeyEvent: (_, event) {
        if (event is! KeyDownEvent) return KeyEventResult.ignored;
        final key = event.logicalKey;
        if (_isTvPressKey(key)) {
          _triggerTap();
          return KeyEventResult.handled;
        }
        if (_isTvTraversalKey(key)) {
          return _handleTvTraversalKey(context, key);
        }
        return KeyEventResult.ignored;
      },
      child: GestureDetector(onTap: _triggerTap, child: card),
    );
  }
}
