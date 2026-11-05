import 'package:flutter/material.dart';

import '../config/platform_ui.dart';
import '../models/models.dart';
import '../services/desktop_window_service.dart';
import '../theme/app_theme.dart';
import 'account_profile.dart';
import 'desktop_effects.dart';

class DesktopShell extends StatelessWidget {
  final Account account;
  final String activeId;
  final ValueChanged<String> onNavigate;
  final Widget child;
  final VoidCallback? onEditProfile;

  const DesktopShell(
      {super.key,
      required this.account,
      required this.activeId,
      required this.onNavigate,
      this.onEditProfile,
      required this.child});

  static const destinations = <(String, String, IconData)>[
    ('home', 'Inicio', Icons.space_dashboard_rounded),
    ('live', 'TV en directo', Icons.live_tv_rounded),
    ('vod', 'Películas', Icons.movie_creation_outlined),
    ('series', 'Series', Icons.video_library_outlined),
    ('downloads', 'Descargas', Icons.download_for_offline_outlined),
    ('settings', 'Ajustes', Icons.tune_rounded),
  ];

  @override
  Widget build(BuildContext context) {
    if (!PlatformUi.isDesktop) return child;
    return LayoutBuilder(builder: (context, constraints) {
      final compact = constraints.maxWidth < 1080 ||
          MediaQuery.textScalerOf(context).scale(14) > 18;
      return Scaffold(
        key: const ValueKey('desktop-shell'),
        backgroundColor: AppColors.bg,
        body: Row(children: [
          Container(
            width: compact ? 88 : 236,
            decoration: BoxDecoration(
              gradient: const LinearGradient(
                  begin: Alignment.topCenter,
                  end: Alignment.bottomCenter,
                  colors: [Color(0xFF101A28), Color(0xFF0B101A)]),
              border: Border(
                  right: BorderSide(
                      color: AppColors.accent.withValues(alpha: 0.12))),
            ),
            child: SafeArea(
                child: Padding(
                    padding: EdgeInsets.symmetric(
                        horizontal: compact ? 12 : 18, vertical: 24),
                    child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          Row(
                              mainAxisAlignment: compact
                                  ? MainAxisAlignment.center
                                  : MainAxisAlignment.start,
                              children: [
                                Container(
                                    width: 42,
                                    height: 42,
                                    decoration: BoxDecoration(
                                        borderRadius: BorderRadius.circular(13),
                                        gradient: const LinearGradient(colors: [
                                          AppColors.accent,
                                          AppColors.gradient2
                                        ])),
                                    child: Padding(
                                        padding: const EdgeInsets.all(4),
                                        child: ClipRRect(
                                            borderRadius:
                                                BorderRadius.circular(9),
                                            child: Image.asset(
                                                'nexoLogoApp.png',
                                                fit: BoxFit.cover,
                                                errorBuilder: (_, __, ___) =>
                                                    const Icon(
                                                        Icons
                                                            .play_arrow_rounded,
                                                        color:
                                                            Colors.black))))),
                                if (!compact) ...[
                                  const SizedBox(width: 12),
                                  const Expanded(
                                      child: Text('NEXO',
                                          maxLines: 1,
                                          overflow: TextOverflow.ellipsis,
                                          style: TextStyle(
                                              fontSize: 22,
                                              fontWeight: FontWeight.w900,
                                              letterSpacing: 0.7))),
                                ],
                              ]),
                          const SizedBox(height: 36),
                          if (!compact) ...[
                            const Padding(
                                padding: EdgeInsets.only(left: 12),
                                child: Text('TU BIBLIOTECA',
                                    style: TextStyle(
                                        color: AppColors.textSecondary,
                                        fontSize: 11,
                                        letterSpacing: 2))),
                            const SizedBox(height: 12),
                          ],
                          Expanded(
                              child: SingleChildScrollView(
                                  child: Column(children: [
                            for (final destination in destinations)
                              Padding(
                                  padding: const EdgeInsets.only(bottom: 9),
                                  child: Tooltip(
                                    message: destination.$2,
                                    child: DesktopSurface(
                                        key: ValueKey(
                                            'desktop-nav-${destination.$1}'),
                                        selected: activeId == destination.$1,
                                        lift: false,
                                        radius: 13,
                                        onTap: () => onNavigate(destination.$1),
                                        padding: EdgeInsets.symmetric(
                                            horizontal: compact ? 12 : 14,
                                            vertical: 15),
                                        child: Row(
                                            mainAxisAlignment: compact
                                                ? MainAxisAlignment.center
                                                : MainAxisAlignment.start,
                                            children: [
                                              Icon(destination.$3,
                                                  size: 22,
                                                  color:
                                                      activeId == destination.$1
                                                          ? AppColors.accent
                                                          : AppColors
                                                              .textSecondary),
                                              if (!compact) ...[
                                                const SizedBox(width: 13),
                                                Expanded(
                                                    child: Text(destination.$2,
                                                        style: TextStyle(
                                                            fontWeight: activeId ==
                                                                    destination
                                                                        .$1
                                                                ? FontWeight
                                                                    .w700
                                                                : FontWeight
                                                                    .w500,
                                                            fontSize: 14,
                                                            color: activeId ==
                                                                    destination
                                                                        .$1
                                                                ? AppColors
                                                                    .textPrimary
                                                                : AppColors
                                                                    .textSecondary))),
                                                if (activeId == destination.$1)
                                                  Container(
                                                      width: 5,
                                                      height: 5,
                                                      decoration:
                                                          const BoxDecoration(
                                                              color: AppColors
                                                                  .accent,
                                                              shape: BoxShape
                                                                  .circle)),
                                              ],
                                            ])),
                                  )),
                          ]))),
                          const SizedBox(height: 18),
                          if (DesktopWindowService.supported) ...[
                            ValueListenableBuilder<bool>(
                                valueListenable:
                                    DesktopWindowService.fullscreen,
                                builder: (_, fullscreen, __) => Tooltip(
                                    message: fullscreen
                                        ? 'Salir de pantalla completa · F11'
                                        : 'Pantalla completa · F11',
                                    child: TextButton.icon(
                                      key: const ValueKey('desktop-fullscreen'),
                                      onPressed: DesktopWindowService.toggle,
                                      icon: Icon(fullscreen
                                          ? Icons.fullscreen_exit_rounded
                                          : Icons.fullscreen_rounded),
                                      label: compact
                                          ? const SizedBox.shrink()
                                          : const Text('Pantalla completa'),
                                    ))),
                            const SizedBox(height: 12),
                          ],
                          Tooltip(
                              message: 'Cuenta y ajustes: ${account.name}',
                              child: DesktopSurface(
                                  radius: 14,
                                  lift: false,
                                  onTap: onEditProfile ??
                                      () => onNavigate('settings'),
                                  padding: const EdgeInsets.all(10),
                                  child: Row(
                                      mainAxisAlignment: compact
                                          ? MainAxisAlignment.center
                                          : MainAxisAlignment.start,
                                      children: [
                                        if (compact)
                                          Column(
                                              mainAxisSize: MainAxisSize.min,
                                              children: [
                                                AccountAvatar(
                                                    account: account, size: 34),
                                                const SizedBox(height: 6),
                                                AccountExpiryBadge(
                                                    account: account,
                                                    compact: true,
                                                    condensed: true),
                                              ])
                                        else
                                          AccountAvatar(
                                              account: account, size: 34),
                                        if (!compact) ...[
                                          const SizedBox(width: 10),
                                          Expanded(
                                              child: Column(
                                                  crossAxisAlignment:
                                                      CrossAxisAlignment.start,
                                                  children: [
                                                Text(account.name,
                                                    maxLines: 1,
                                                    overflow:
                                                        TextOverflow.ellipsis,
                                                    style: const TextStyle(
                                                        fontSize: 13,
                                                        fontWeight:
                                                            FontWeight.w700)),
                                                const SizedBox(height: 3),
                                                AccountExpiryBadge(
                                                    account: account,
                                                    compact: true),
                                              ])),
                                        ],
                                      ]))),
                        ]))),
          ),
          Expanded(
              child: Padding(
                  padding: const EdgeInsets.all(18),
                  child: DecoratedBox(
                    decoration: BoxDecoration(
                        borderRadius: BorderRadius.circular(22),
                        border: Border.all(
                            color: AppColors.border.withValues(alpha: 0.75))),
                    child: ClipRRect(
                        borderRadius: BorderRadius.circular(22),
                        child: DesktopEnter(child: child)),
                  ))),
        ]),
      );
    });
  }
}
