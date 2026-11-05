import 'package:flutter/material.dart';

import '../config/platform_ui.dart';
import '../theme/app_theme.dart';

bool desktopMotionAllowed(BuildContext context) =>
    PlatformUi.isDesktop &&
    !MediaQuery.disableAnimationsOf(context) &&
    !MediaQuery.accessibleNavigationOf(context);

/// Finite entrance; no timer or ticker remains active after the transition.
class DesktopEnter extends StatelessWidget {
  final Widget child;
  final double offset;
  const DesktopEnter({super.key, required this.child, this.offset = 12});

  @override
  Widget build(BuildContext context) {
    if (!desktopMotionAllowed(context)) return child;
    return TweenAnimationBuilder<double>(
      tween: Tween(begin: 0, end: 1),
      duration: const Duration(milliseconds: 260),
      curve: Curves.easeOutCubic,
      child: child,
      builder: (_, value, child) => Opacity(
          opacity: value,
          child: Transform.translate(
              offset: Offset(0, offset * (1 - value)), child: child)),
    );
  }
}

class DesktopSurface extends StatefulWidget {
  final Widget child;
  final VoidCallback? onTap;
  final VoidCallback? onLongPress;
  final EdgeInsetsGeometry padding;
  final double radius;
  final bool selected;
  final bool lift;

  const DesktopSurface({
    super.key,
    required this.child,
    this.onTap,
    this.onLongPress,
    this.padding = EdgeInsets.zero,
    this.radius = 18,
    this.selected = false,
    this.lift = true,
  });

  @override
  State<DesktopSurface> createState() => _DesktopSurfaceState();
}

class _DesktopSurfaceState extends State<DesktopSurface> {
  bool _hovered = false;
  bool _focused = false;

  @override
  Widget build(BuildContext context) {
    if (!PlatformUi.isDesktop) return widget.child;
    final highlighted = _hovered || _focused || widget.selected;
    final radius = BorderRadius.circular(widget.radius);
    final surface = AnimatedContainer(
      duration: desktopMotionAllowed(context)
          ? const Duration(milliseconds: 170)
          : Duration.zero,
      curve: Curves.easeOutCubic,
      transform:
          Matrix4.translationValues(0, highlighted && widget.lift ? -3 : 0, 0),
      decoration: BoxDecoration(
        borderRadius: radius,
        gradient: LinearGradient(
            begin: Alignment.topLeft,
            end: Alignment.bottomRight,
            colors: highlighted
                ? [const Color(0xFF172B3B), const Color(0xFF101724)]
                : [const Color(0xFF141C2A), const Color(0xFF0E1520)]),
        border: Border.all(
            color: highlighted
                ? AppColors.accent.withValues(alpha: 0.8)
                : AppColors.border.withValues(alpha: 0.8)),
        boxShadow: highlighted
            ? [
                BoxShadow(
                    color: AppColors.accent.withValues(alpha: 0.07),
                    blurRadius: 22,
                    offset: const Offset(0, 8))
              ]
            : const [],
      ),
      child: widget.onTap == null
          ? Padding(padding: widget.padding, child: widget.child)
          : Material(
              color: Colors.transparent,
              borderRadius: radius,
              child: InkWell(
                borderRadius: radius,
                onTap: widget.onTap,
                onLongPress: widget.onLongPress,
                onSecondaryTap: widget.onLongPress,
                splashFactory: NoSplash.splashFactory,
                hoverColor: Colors.transparent,
                focusColor: AppColors.accent.withValues(alpha: 0.08),
                child: Padding(padding: widget.padding, child: widget.child),
              )),
    );
    return MouseRegion(
      cursor: widget.onTap != null
          ? SystemMouseCursors.click
          : SystemMouseCursors.basic,
      onEnter:
          widget.onTap == null ? null : (_) => setState(() => _hovered = true),
      onExit:
          widget.onTap == null ? null : (_) => setState(() => _hovered = false),
      child: Focus(
        canRequestFocus: false,
        skipTraversal: true,
        onFocusChange: (focused) {
          if (mounted) setState(() => _focused = focused);
        },
        child: surface,
      ),
    );
  }
}

Route<T> desktopSectionRoute<T>(BuildContext context, Widget child) {
  final animate = desktopMotionAllowed(context);
  return PageRouteBuilder<T>(
      transitionDuration:
          animate ? const Duration(milliseconds: 230) : Duration.zero,
      reverseTransitionDuration:
          animate ? const Duration(milliseconds: 170) : Duration.zero,
      pageBuilder: (_, __, ___) => child,
      transitionsBuilder: (_, animation, __, child) {
        if (!animate) return child;
        final curve =
            CurvedAnimation(parent: animation, curve: Curves.easeOutCubic);
        return FadeTransition(
            opacity: curve,
            child: SlideTransition(
                position: Tween(begin: const Offset(0.014, 0), end: Offset.zero)
                    .animate(curve),
                child: child));
      });
}
