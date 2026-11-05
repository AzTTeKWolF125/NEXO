import 'package:flutter/material.dart';

import '../config/device_mode.dart';
import '../config/platform_ui.dart';
import '../theme/app_theme.dart';

/// Mobile presentation stays separate from the TV remote and desktop shells.
abstract final class MobileUi {
  static bool isActive(BuildContext context) =>
      !PlatformUi.isDesktop && !DeviceMode.isTv(context);

  static bool motionAllowed(BuildContext context) {
    final media = MediaQuery.of(context);
    return isActive(context) &&
        !media.disableAnimations &&
        !media.accessibleNavigation &&
        !WidgetsBinding.instance.platformDispatcher.accessibilityFeatures
            .disableAnimations &&
        !DeviceMode.isLowResourceDevice &&
        TickerMode.valuesOf(context).enabled &&
        (ModalRoute.of(context)?.isCurrent ?? true);
  }

  static Duration duration(BuildContext context, [int milliseconds = 160]) =>
      motionAllowed(context)
          ? Duration(milliseconds: milliseconds)
          : Duration.zero;
}

PageRouteBuilder<T> mobileSectionRoute<T>(BuildContext context, Widget page) {
  final duration = MobileUi.duration(context, 180);
  return PageRouteBuilder<T>(
    transitionDuration: duration,
    reverseTransitionDuration: duration == Duration.zero
        ? Duration.zero
        : const Duration(milliseconds: 140),
    pageBuilder: (_, __, ___) => page,
    transitionsBuilder: (_, animation, __, child) => duration == Duration.zero
        ? child
        : SlideTransition(
            position: Tween(begin: const Offset(.035, 0), end: Offset.zero)
                .animate(CurvedAnimation(
                    parent: animation, curve: Curves.easeOutCubic)),
            child: child),
  );
}

/// One finite translation. No opacity layer, blur or animation while idle.
class MobileEnter extends StatelessWidget {
  final Widget child;
  final bool active;
  const MobileEnter({super.key, required this.child, this.active = true});

  @override
  Widget build(BuildContext context) {
    if (!active || !MobileUi.motionAllowed(context)) return child;
    return TweenAnimationBuilder<double>(
      tween: Tween(begin: 0, end: 1),
      duration: const Duration(milliseconds: 180),
      curve: Curves.easeOutCubic,
      child: child,
      builder: (_, value, cachedChild) => Transform.translate(
          offset: Offset(0, (1 - value) * 8), child: cachedChild),
    );
  }
}

class MobileCanvas extends StatelessWidget {
  final Widget child;
  const MobileCanvas({super.key, required this.child});
  @override
  Widget build(BuildContext context) => !MobileUi.isActive(context)
      ? child
      : DecoratedBox(
          decoration: const BoxDecoration(
            gradient: LinearGradient(
              begin: Alignment.topLeft,
              end: Alignment.bottomRight,
              colors: [Color(0xFF0C1926), AppColors.bg, Color(0xFF090E18)],
              stops: [0, .38, 1],
            ),
          ),
          child: child,
        );
}

class MobileChromeScope extends StatelessWidget {
  final Widget child;
  const MobileChromeScope({super.key, required this.child});
  @override
  Widget build(BuildContext context) {
    if (!MobileUi.isActive(context)) return child;
    final theme = Theme.of(context);
    final extra =
        (MediaQuery.textScalerOf(context).scale(23) - 23).clamp(0.0, 48.0);
    return Theme(
      data: theme.copyWith(
        appBarTheme: theme.appBarTheme.copyWith(
          backgroundColor: const Color(0xFF0D1A28),
          toolbarHeight: 72 + extra * 1.5,
          titleTextStyle: const TextStyle(
              fontFamily: 'Roboto',
              color: AppColors.textPrimary,
              fontSize: 24,
              fontWeight: FontWeight.w800,
              height: 1.15),
          shape: const Border(bottom: BorderSide(color: Color(0xFF24374B))),
          iconTheme: const IconThemeData(color: AppColors.accent, size: 23),
        ),
        popupMenuTheme: theme.popupMenuTheme.copyWith(
          color: const Color(0xFF152334),
          shape:
              RoundedRectangleBorder(borderRadius: BorderRadius.circular(18)),
        ),
        inputDecorationTheme: theme.inputDecorationTheme.copyWith(
          fillColor: const Color(0xFF0D1A28),
          contentPadding:
              const EdgeInsets.symmetric(horizontal: 16, vertical: 17),
          labelStyle: const TextStyle(color: Color(0xFFA3B5CB), fontSize: 14),
          enabledBorder: OutlineInputBorder(
              borderRadius: BorderRadius.circular(15),
              borderSide: const BorderSide(color: Color(0xFF2C4058))),
          focusedBorder: OutlineInputBorder(
              borderRadius: BorderRadius.circular(15),
              borderSide:
                  const BorderSide(color: AppColors.accent, width: 1.5)),
        ),
        dialogTheme: theme.dialogTheme.copyWith(
          backgroundColor: const Color(0xFF101C2B),
          titleTextStyle: const TextStyle(
              fontFamily: 'Roboto',
              color: AppColors.textPrimary,
              fontSize: 22,
              fontWeight: FontWeight.w800),
          shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(24),
              side: BorderSide(color: AppColors.accent.withValues(alpha: .2))),
        ),
        listTileTheme: theme.listTileTheme.copyWith(
          iconColor: AppColors.accent,
          titleTextStyle: const TextStyle(
              fontFamily: 'Roboto',
              color: AppColors.textPrimary,
              fontSize: 15,
              fontWeight: FontWeight.w600),
          subtitleTextStyle: const TextStyle(
              fontFamily: 'Roboto',
              color: AppColors.textSecondary,
              fontSize: 13,
              height: 1.35),
        ),
        bottomSheetTheme: theme.bottomSheetTheme.copyWith(
          backgroundColor: const Color(0xFF101C2B),
          modalBackgroundColor: const Color(0xFF101C2B),
          showDragHandle: true,
          shape: const RoundedRectangleBorder(
              borderRadius: BorderRadius.vertical(top: Radius.circular(26))),
        ),
      ),
      child: child,
    );
  }
}

class MobileSurface extends StatelessWidget {
  final Widget child;
  final EdgeInsetsGeometry padding;
  final bool emphasized;
  final double radius;
  const MobileSurface({
    super.key,
    required this.child,
    this.padding = const EdgeInsets.all(16),
    this.emphasized = false,
    this.radius = 22,
  });

  @override
  Widget build(BuildContext context) => Container(
        padding: padding,
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(radius),
          gradient: LinearGradient(
            begin: Alignment.topLeft,
            end: Alignment.bottomRight,
            colors: emphasized
                ? const [Color(0xFF153443), Color(0xFF101D2D)]
                : const [Color(0xFF141F2E), Color(0xFF0D1521)],
          ),
          border: Border.all(
              color: emphasized
                  ? AppColors.accent.withValues(alpha: .42)
                  : const Color(0xFF243247)),
        ),
        child: child,
      );
}

class MobileSectionHeader extends StatelessWidget {
  final String title;
  final String? subtitle;
  final int? count;
  final VoidCallback? onAction;
  final String actionLabel;
  const MobileSectionHeader({
    super.key,
    required this.title,
    this.subtitle,
    this.count,
    this.onAction,
    this.actionLabel = 'Ver todo',
  });

  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.only(bottom: 14),
        child: Row(crossAxisAlignment: CrossAxisAlignment.center, children: [
          Container(
              width: 3,
              height: 25,
              decoration: BoxDecoration(
                  color: AppColors.accent,
                  borderRadius: BorderRadius.circular(2))),
          const SizedBox(width: 10),
          Expanded(
              child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                Text(title,
                    style: const TextStyle(
                        fontSize: 20,
                        fontWeight: FontWeight.w800,
                        height: 1.2,
                        color: AppColors.textPrimary)),
                if (subtitle != null) ...[
                  const SizedBox(height: 5),
                  Text(subtitle!,
                      style: const TextStyle(
                          fontSize: 13, color: AppColors.textSecondary)),
                ],
              ])),
          if (count != null) ...[
            const SizedBox(width: 8),
            Container(
                padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 5),
                decoration: BoxDecoration(
                    color: AppColors.accentBg,
                    borderRadius: BorderRadius.circular(10)),
                child: Text('$count',
                    style: const TextStyle(
                        color: AppColors.accent,
                        fontSize: 12,
                        fontWeight: FontWeight.w700))),
          ],
          if (onAction != null)
            IconButton(
                tooltip: actionLabel,
                onPressed: onAction,
                icon: const Icon(Icons.arrow_forward_rounded,
                    color: AppColors.accent)),
        ]),
      );
}

class MobileTopBar extends StatelessWidget implements PreferredSizeWidget {
  final String title;
  final String eyebrow;
  final Widget? leading;
  final List<Widget> actions;
  final double height;
  const MobileTopBar({
    super.key,
    required this.title,
    this.eyebrow = '',
    this.leading,
    this.actions = const [],
    this.height = 72,
  });

  @override
  Size get preferredSize => Size.fromHeight(height);

  @override
  Widget build(BuildContext context) => AppBar(
        toolbarHeight: height,
        leading: leading,
        titleSpacing: 8,
        backgroundColor: AppColors.bg,
        surfaceTintColor: Colors.transparent,
        elevation: 0,
        flexibleSpace: const DecoratedBox(
            decoration: BoxDecoration(
                gradient: LinearGradient(
                    begin: Alignment.topLeft,
                    end: Alignment.bottomRight,
                    colors: [Color(0xFF102330), AppColors.bg]),
                border: Border(bottom: BorderSide(color: Color(0xFF203549))))),
        title: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              if (eyebrow.isNotEmpty) ...[
                Text(eyebrow,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                        color: AppColors.accent,
                        fontSize: 10,
                        fontWeight: FontWeight.w700,
                        letterSpacing: 1.8)),
                const SizedBox(height: 3),
              ],
              Text(title,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                      color: AppColors.textPrimary,
                      fontSize: 23,
                      fontWeight: FontWeight.w800,
                      height: 1.15)),
            ]),
        actions: [...actions, const SizedBox(width: 6)],
      );
}

class MobileSearchField extends StatelessWidget {
  final TextEditingController controller;
  final FocusNode? focusNode;
  final String hint;
  final VoidCallback? onClear;
  const MobileSearchField({
    super.key,
    required this.controller,
    required this.hint,
    this.focusNode,
    this.onClear,
  });

  @override
  Widget build(BuildContext context) =>
      ValueListenableBuilder<TextEditingValue>(
        valueListenable: controller,
        builder: (context, value, _) => TextField(
          controller: controller,
          focusNode: focusNode,
          textInputAction: TextInputAction.search,
          onSubmitted: (_) => FocusScope.of(context).unfocus(),
          style: const TextStyle(fontSize: 15, color: AppColors.textPrimary),
          decoration: InputDecoration(
            hintText: hint,
            hintStyle: const TextStyle(color: AppColors.textSecondary),
            prefixIcon: const Icon(Icons.search_rounded,
                size: 23, color: AppColors.accent),
            suffixIcon: value.text.isEmpty
                ? null
                : IconButton(
                    tooltip: 'Limpiar búsqueda',
                    onPressed: () {
                      controller.clear();
                      onClear?.call();
                    },
                    icon: const Icon(Icons.close_rounded)),
            filled: true,
            fillColor: const Color(0xFF111E2C),
            contentPadding:
                const EdgeInsets.symmetric(horizontal: 16, vertical: 15),
            enabledBorder: OutlineInputBorder(
                borderRadius: BorderRadius.circular(17),
                borderSide: const BorderSide(color: Color(0xFF2A3A50))),
            focusedBorder: OutlineInputBorder(
                borderRadius: BorderRadius.circular(17),
                borderSide:
                    const BorderSide(color: AppColors.accent, width: 1.5)),
          ),
        ),
      );
}

class MobileNavigationBar extends StatelessWidget {
  final String activeId;
  final ValueChanged<String> onNavigate;
  final VoidCallback onMore;
  const MobileNavigationBar({
    super.key,
    required this.activeId,
    required this.onNavigate,
    required this.onMore,
  });

  static const destinations = <(String, String, IconData)>[
    ('home', 'Inicio', Icons.space_dashboard_rounded),
    ('live', 'TV', Icons.live_tv_rounded),
    ('vod', 'Cine', Icons.movie_creation_outlined),
    ('series', 'Series', Icons.video_library_outlined),
    ('more', 'Más', Icons.grid_view_rounded),
  ];

  bool _selected(String id) =>
      activeId == id ||
      (id == 'more' && !destinations.any((item) => item.$1 == activeId));

  @override
  Widget build(BuildContext context) {
    if (MediaQuery.viewInsetsOf(context).bottom > 0) {
      return const SizedBox.shrink();
    }
    return DecoratedBox(
      key: const ValueKey('mobile-navigation'),
      decoration: const BoxDecoration(
          color: Color(0xFF0A121D),
          border: Border(top: BorderSide(color: Color(0xFF213146)))),
      child: SafeArea(
        top: false,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
          child: Row(children: [
            for (final destination in destinations)
              Expanded(
                child: Semantics(
                  selected: _selected(destination.$1),
                  button: true,
                  child: Material(
                    color: Colors.transparent,
                    child: InkWell(
                      key: ValueKey('mobile-nav-${destination.$1}'),
                      borderRadius: BorderRadius.circular(16),
                      onTap: () => destination.$1 == 'more'
                          ? onMore()
                          : onNavigate(destination.$1),
                      child: Container(
                        padding: const EdgeInsets.symmetric(
                            horizontal: 2, vertical: 9),
                        decoration: BoxDecoration(
                          borderRadius: BorderRadius.circular(16),
                          color: _selected(destination.$1)
                              ? AppColors.accent.withValues(alpha: .12)
                              : Colors.transparent,
                        ),
                        child:
                            Column(mainAxisSize: MainAxisSize.min, children: [
                          Icon(destination.$3,
                              size: 23,
                              color: _selected(destination.$1)
                                  ? AppColors.accent
                                  : AppColors.textSecondary),
                          const SizedBox(height: 4),
                          Text(destination.$2,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                  fontSize: 12,
                                  fontWeight: FontWeight.w700,
                                  color: _selected(destination.$1)
                                      ? AppColors.textPrimary
                                      : AppColors.textSecondary)),
                        ]),
                      ),
                    ),
                  ),
                ),
              ),
          ]),
        ),
      ),
    );
  }
}

Future<void> showMobileNavigationMenu(
  BuildContext context, {
  required VoidCallback onDownloads,
  required VoidCallback onSettings,
  required VoidCallback onProfile,
}) =>
    showModalBottomSheet<void>(
      context: context,
      useSafeArea: true,
      backgroundColor: const Color(0xFF0E1927),
      showDragHandle: true,
      builder: (sheetContext) => SafeArea(
        top: false,
        child: SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(16, 0, 16, 20),
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            const MobileSectionHeader(title: 'Tu espacio'),
            for (final entry in <(String, String, IconData, VoidCallback)>[
              if (DeviceMode.supportsOfflineDownloads)
                (
                  'Descargas',
                  'Películas y series sin conexión',
                  Icons.download_for_offline_outlined,
                  onDownloads
                ),
              (
                'Perfil',
                'Nombre, avatar y cuenta',
                Icons.person_outline_rounded,
                onProfile
              ),
              (
                'Ajustes',
                'Personaliza tu experiencia',
                Icons.tune_rounded,
                onSettings
              ),
            ])
              ListTile(
                shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(16)),
                contentPadding: const EdgeInsets.symmetric(horizontal: 12),
                leading: Icon(entry.$3, color: AppColors.accent),
                title: Text(entry.$1,
                    style: const TextStyle(fontWeight: FontWeight.w700)),
                subtitle: Text(entry.$2),
                trailing: const Icon(Icons.chevron_right_rounded),
                onTap: () {
                  Navigator.pop(sheetContext);
                  entry.$4();
                },
              ),
          ]),
        ),
      ),
    );
