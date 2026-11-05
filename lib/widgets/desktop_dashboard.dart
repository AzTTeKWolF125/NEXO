import 'package:flutter/material.dart';

import '../models/models.dart';
import '../theme/app_theme.dart';
import 'account_profile.dart';
import 'common.dart';
import 'desktop_effects.dart';

class DesktopDashboardSection {
  final String id;
  final String title;
  final String subtitle;
  final IconData icon;
  final VoidCallback onOpen;
  final VoidCallback? onRefresh;
  final bool refreshing;
  const DesktopDashboardSection(
      {required this.id,
      required this.title,
      required this.subtitle,
      required this.icon,
      required this.onOpen,
      this.onRefresh,
      this.refreshing = false});
}

class DesktopDashboard extends StatelessWidget {
  final Account account;
  final List<DesktopDashboardSection> sections;
  final List<WatchedItem> recents;
  final List<WatchLaterItem> watchLater;
  final void Function(WatchedItem) onContinue;
  final void Function(WatchedItem) onRemoveContinue;
  final void Function(WatchLaterItem) onWatchLater;
  final void Function(WatchLaterItem) onRemoveWatchLater;
  final VoidCallback onSettings;
  final VoidCallback? onEditProfile;
  final String updateLabel;

  const DesktopDashboard(
      {super.key,
      required this.account,
      required this.sections,
      required this.recents,
      required this.watchLater,
      required this.onContinue,
      required this.onRemoveContinue,
      required this.onWatchLater,
      required this.onRemoveWatchLater,
      required this.onSettings,
      this.onEditProfile,
      required this.updateLabel});

  Widget _heading(String title, int count) => Padding(
      padding: const EdgeInsets.only(bottom: 18),
      child: Row(children: [
        Container(width: 3, height: 22, color: AppColors.accent),
        const SizedBox(width: 12),
        Text(title,
            style: const TextStyle(fontSize: 22, fontWeight: FontWeight.w700)),
        const SizedBox(width: 12),
        Text('$count',
            style:
                const TextStyle(fontSize: 14, color: AppColors.textSecondary)),
      ]));

  @override
  Widget build(BuildContext context) {
    return SingleChildScrollView(
      key: const PageStorageKey('desktop-dashboard-scroll'),
      padding: const EdgeInsets.all(30),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Row(children: [
          Expanded(
              child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                const Text('TU ESPACIO NEXO',
                    style: TextStyle(
                        fontSize: 11,
                        letterSpacing: 2.5,
                        color: AppColors.accent)),
                const SizedBox(height: 8),
                Text('Hola, ${account.name}',
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                        fontSize: 30, fontWeight: FontWeight.w800)),
              ])),
          const SizedBox(width: 16),
          Tooltip(
              message: 'Abrir cuenta y ajustes',
              child: IconButton(
                  key: const ValueKey('desktop-account-action'),
                  onPressed: onEditProfile ?? onSettings,
                  style: topNavigationButtonStyle(),
                  icon: Row(mainAxisSize: MainAxisSize.min, children: [
                    AccountExpiryBadge(account: account),
                    const SizedBox(width: 10),
                    AccountAvatar(account: account, size: 38)
                  ]))),
        ]),
        const SizedBox(height: 28),
        LayoutBuilder(builder: (context, constraints) {
          final columns = constraints.maxWidth >= 760 ? 3 : 1;
          return GridView.count(
              shrinkWrap: true,
              physics: const NeverScrollableScrollPhysics(),
              crossAxisCount: columns,
              crossAxisSpacing: 16,
              mainAxisSpacing: 16,
              mainAxisExtent: 150 +
                  (MediaQuery.textScalerOf(context).scale(18) - 18)
                          .clamp(0, 54) *
                      3,
              children: [
                for (final section in sections.take(3))
                  DesktopSurface(
                      key: ValueKey('desktop-section-${section.id}'),
                      onTap: section.onOpen,
                      padding: const EdgeInsets.all(22),
                      child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Row(children: [
                              Icon(section.icon,
                                  color: AppColors.accent, size: 28),
                              const Spacer(),
                              if (section.onRefresh != null)
                                IconButton(
                                    tooltip: 'Actualizar ${section.title}',
                                    onPressed: section.refreshing
                                        ? null
                                        : section.onRefresh,
                                    visualDensity: VisualDensity.compact,
                                    icon: Icon(
                                        section.refreshing
                                            ? Icons.sync_rounded
                                            : Icons.refresh_rounded,
                                        size: 19,
                                        color: AppColors.textSecondary)),
                              const Icon(Icons.arrow_outward_rounded,
                                  color: AppColors.textHint, size: 19),
                            ]),
                            const Spacer(),
                            Text(section.title,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: const TextStyle(
                                    fontSize: 18, fontWeight: FontWeight.w700)),
                            const SizedBox(height: 4),
                            Text(section.subtitle,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: const TextStyle(
                                    fontSize: 13,
                                    color: AppColors.textSecondary)),
                          ])),
              ]);
        }),
        const SizedBox(height: 34),
        if (recents.isNotEmpty) ...[
          _heading('Continuar viendo', recents.length),
          SizedBox(
              height: 266,
              child: ListView.separated(
                  scrollDirection: Axis.horizontal,
                  itemCount: recents.length.clamp(0, 12),
                  separatorBuilder: (_, __) => const SizedBox(width: 16),
                  itemBuilder: (_, index) {
                    final item = recents[index];
                    return SizedBox(
                        width: 166,
                        child: ContentCard(
                            key: ValueKey(
                                'desktop-continue-${item.type}-${item.id}'),
                            imageUrl: item.imageUrl,
                            title: item.title,
                            progressValue: item.progress,
                            badge: 'Continuar',
                            onTap: () => onContinue(item),
                            onLongPress: () => onRemoveContinue(item)));
                  })),
          const SizedBox(height: 34),
        ],
        _heading('Mi lista', watchLater.length),
        if (watchLater.isEmpty)
          const DesktopSurface(
              padding: EdgeInsets.all(24),
              lift: false,
              child: Row(children: [
                Icon(Icons.bookmark_border_rounded,
                    color: AppColors.accent, size: 32),
                SizedBox(width: 18),
                Expanded(
                    child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                      Text('Guarda lo que quieres ver después',
                          style: TextStyle(
                              fontSize: 16, fontWeight: FontWeight.w600)),
                      SizedBox(height: 6),
                      Text('Añade películas y series desde sus fichas.',
                          style: TextStyle(
                              color: AppColors.textSecondary, fontSize: 13)),
                    ])),
              ]))
        else
          SizedBox(
              height: 266,
              child: ListView.separated(
                  scrollDirection: Axis.horizontal,
                  itemCount: watchLater.length,
                  separatorBuilder: (_, __) => const SizedBox(width: 16),
                  itemBuilder: (_, index) {
                    final item = watchLater[index];
                    return SizedBox(
                        width: 166,
                        child: ContentCard(
                            key: ValueKey(
                                'desktop-watch-later-${item.type}-${item.id}'),
                            imageUrl: item.imageUrl,
                            title: item.title,
                            onTap: () => onWatchLater(item),
                            onLongPress: () => onRemoveWatchLater(item)));
                  })),
        const SizedBox(height: 30),
        Wrap(spacing: 24, runSpacing: 10, children: [
          Text('Cuenta: ${account.name} · ${accountRemainingShort(account)}',
              style: const TextStyle(
                  color: AppColors.textSecondary, fontSize: 12)),
          Text(updateLabel,
              style: const TextStyle(
                  color: AppColors.textSecondary, fontSize: 12)),
        ]),
      ]),
    );
  }
}
