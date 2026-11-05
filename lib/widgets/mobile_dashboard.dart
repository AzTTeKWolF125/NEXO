import 'package:flutter/material.dart';

import '../models/models.dart';
import '../theme/app_theme.dart';
import 'account_profile.dart';
import 'common.dart';
import 'mobile_chrome.dart';

class MobileHomeSection {
  final String id;
  final String title;
  final String subtitle;
  final IconData icon;
  final VoidCallback onOpen;
  final VoidCallback? onRefresh;
  final bool refreshing;
  const MobileHomeSection({
    required this.id,
    required this.title,
    required this.subtitle,
    required this.icon,
    required this.onOpen,
    this.onRefresh,
    this.refreshing = false,
  });
}

class MobileDashboard extends StatelessWidget {
  final Account account;
  final List<MobileHomeSection> sections;
  final List<WatchedItem> recents;
  final List movies;
  final List series;
  final Set<String> movieFavoriteIds;
  final Set<String> seriesFavoriteIds;
  final ValueChanged<dynamic>? onOpenMovie;
  final ValueChanged<dynamic>? onOpenSeries;
  final ValueChanged<dynamic>? onFavoriteMovie;
  final ValueChanged<dynamic>? onFavoriteSeries;
  final GestureDragEndCallback? onHorizontalDragEnd;
  final List<WatchLaterItem> watchLater;
  final ValueChanged<String> onNavigate;
  final ValueChanged<WatchedItem> onContinue;
  final ValueChanged<WatchedItem> onRemoveContinue;
  final ValueChanged<WatchLaterItem> onWatchLater;
  final ValueChanged<WatchLaterItem> onRemoveWatchLater;
  final VoidCallback onEditProfile;
  final String updateLabel;
  final String? sessionMessage;

  const MobileDashboard({
    super.key,
    required this.account,
    required this.sections,
    required this.recents,
    this.movies = const [],
    this.series = const [],
    this.movieFavoriteIds = const {},
    this.seriesFavoriteIds = const {},
    this.onOpenMovie,
    this.onOpenSeries,
    this.onFavoriteMovie,
    this.onFavoriteSeries,
    this.onHorizontalDragEnd,
    required this.watchLater,
    required this.onNavigate,
    required this.onContinue,
    required this.onRemoveContinue,
    required this.onWatchLater,
    required this.onRemoveWatchLater,
    required this.onEditProfile,
    required this.updateLabel,
    this.sessionMessage,
  });

  void _more(BuildContext context) => showMobileNavigationMenu(context,
      onDownloads: () => onNavigate('downloads'),
      onSettings: () => onNavigate('settings'),
      onProfile: onEditProfile);

  @override
  Widget build(BuildContext context) {
    final scaler = MediaQuery.textScalerOf(context);
    final extraText = (scaler.scale(14) - 14).clamp(0.0, 40.0);
    return Scaffold(
      key: const ValueKey('mobile-dashboard'),
      backgroundColor: AppColors.bg,
      bottomNavigationBar: MobileNavigationBar(
          activeId: 'home',
          onNavigate: (id) {
            if (id != 'home') onNavigate(id);
          },
          onMore: () => _more(context)),
      body: GestureDetector(
          behavior: HitTestBehavior.translucent,
          onHorizontalDragEnd: onHorizontalDragEnd,
          child: MobileCanvas(
            child: SafeArea(
              bottom: false,
              child: Column(children: [
                Padding(
                  key: const ValueKey('mobile-home-header'),
                  padding: const EdgeInsets.fromLTRB(20, 12, 16, 14),
                  child: Row(children: [
                    ClipRRect(
                      borderRadius: BorderRadius.circular(10),
                      child: Image.asset('nexoLogoApp.png',
                          width: 36,
                          height: 36,
                          fit: BoxFit.cover,
                          errorBuilder: (_, __, ___) => const Icon(
                              Icons.play_circle_fill_rounded,
                              color: AppColors.accent,
                              size: 36)),
                    ),
                    const SizedBox(width: 11),
                    Expanded(
                        child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                          const Text('NEXO',
                              style: TextStyle(
                                  color: AppColors.accent,
                                  fontSize: 11,
                                  fontWeight: FontWeight.w800,
                                  letterSpacing: 2.1)),
                          const SizedBox(height: 5),
                          Text('Hola, ${account.name}',
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(
                                  fontSize: 20,
                                  fontWeight: FontWeight.w800,
                                  height: 1.15)),
                        ])),
                    const SizedBox(width: 8),
                    Semantics(
                      button: true,
                      label: 'Editar perfil de ${account.name}',
                      child: InkWell(
                        key: const ValueKey('mobile-home-profile'),
                        borderRadius: BorderRadius.circular(14),
                        onTap: onEditProfile,
                        child: Tooltip(
                            message: 'Editar perfil de ${account.name}',
                            child: Padding(
                              padding: const EdgeInsets.all(5),
                              child: Column(
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    AccountAvatar(account: account, size: 39),
                                    const SizedBox(height: 5),
                                    AccountExpiryBadge(
                                        account: account, compact: true),
                                  ]),
                            )),
                      ),
                    ),
                  ]),
                ),
                const Divider(height: 1, color: Color(0xFF203044)),
                Expanded(
                  child: CustomScrollView(
                    key: const ValueKey('mobile-home-scroll'),
                    cacheExtent: 120,
                    slivers: [
                      SliverPadding(
                        padding: const EdgeInsets.fromLTRB(20, 22, 20, 0),
                        sliver: SliverToBoxAdapter(
                          child: MobileEnter(
                            child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  const MobileSectionHeader(title: 'Explora'),
                                  LayoutBuilder(
                                      builder: (context, constraints) {
                                    final stacked = scaler.scale(14) > 20 ||
                                        constraints.maxWidth < 300;
                                    return stacked
                                        ? Column(children: [
                                            for (final section in sections)
                                              Padding(
                                                padding: const EdgeInsets.only(
                                                    bottom: 12),
                                                child: _MobileHomeCard(
                                                    section: section,
                                                    compact: true),
                                              )
                                          ])
                                        : Row(
                                            crossAxisAlignment:
                                                CrossAxisAlignment.start,
                                            children: [
                                              for (var index = 0;
                                                  index < sections.length;
                                                  index++) ...[
                                                if (index > 0)
                                                  const SizedBox(width: 8),
                                                Expanded(
                                                    child: _MobileHomeCard(
                                                        section:
                                                            sections[index],
                                                        compact: true,
                                                        prominent: index == 0)),
                                              ],
                                            ],
                                          );
                                  }),
                                ]),
                          ),
                        ),
                      ),
                      if (recents.isNotEmpty) ...[
                        SliverPadding(
                          padding: const EdgeInsets.fromLTRB(20, 26, 20, 0),
                          sliver: SliverToBoxAdapter(
                              child: MobileSectionHeader(
                                  title: 'Continuar viendo',
                                  count: recents.length)),
                        ),
                        SliverToBoxAdapter(
                          child: SizedBox(
                            height: 156 + extraText * 8,
                            child: ListView.separated(
                              scrollDirection: Axis.horizontal,
                              cacheExtent: 96,
                              addAutomaticKeepAlives: false,
                              padding:
                                  const EdgeInsets.symmetric(horizontal: 20),
                              itemCount: recents.length,
                              separatorBuilder: (_, __) =>
                                  const SizedBox(width: 12),
                              itemBuilder: (context, index) {
                                final item = recents[index];
                                return SizedBox(
                                  key: ValueKey(
                                      'mobile-continue-${item.type}:${item.id}'),
                                  width: 300,
                                  child: _MobileContinueCard(
                                      item: item,
                                      onOpen: () => onContinue(item),
                                      onRemove: () => onRemoveContinue(item)),
                                );
                              },
                            ),
                          ),
                        ),
                      ],
                      if (movies.isNotEmpty)
                        SliverPadding(
                          padding: const EdgeInsets.only(top: 26),
                          sliver: SliverToBoxAdapter(
                              child: _MobileCatalogShelf(
                            title: 'Películas',
                            type: 'vod',
                            items: movies,
                            favoriteIds: movieFavoriteIds,
                            onOpen: onOpenMovie,
                            onFavorite: onFavoriteMovie,
                            onViewAll: () => onNavigate('vod'),
                          )),
                        ),
                      if (series.isNotEmpty)
                        SliverPadding(
                          padding: const EdgeInsets.only(top: 26),
                          sliver: SliverToBoxAdapter(
                              child: _MobileCatalogShelf(
                            title: 'Series',
                            type: 'series',
                            items: series,
                            favoriteIds: seriesFavoriteIds,
                            onOpen: onOpenSeries,
                            onFavorite: onFavoriteSeries,
                            onViewAll: () => onNavigate('series'),
                          )),
                        ),
                      SliverPadding(
                        padding: const EdgeInsets.fromLTRB(20, 26, 20, 0),
                        sliver: SliverToBoxAdapter(
                            child: MobileSectionHeader(
                                title: 'Mi lista', count: watchLater.length)),
                      ),
                      if (watchLater.isEmpty)
                        const SliverPadding(
                          padding: EdgeInsets.symmetric(horizontal: 20),
                          sliver: SliverToBoxAdapter(
                            child: MobileSurface(
                              child: Row(children: [
                                Icon(Icons.bookmark_add_outlined,
                                    color: AppColors.accent, size: 29),
                                SizedBox(width: 14),
                                Expanded(
                                    child: Text(
                                        'Guarda películas y series desde sus fichas para tenerlas aquí.',
                                        style: TextStyle(
                                            color: AppColors.textSecondary,
                                            fontSize: 14,
                                            height: 1.4))),
                              ]),
                            ),
                          ),
                        )
                      else
                        SliverToBoxAdapter(
                          child: SizedBox(
                            height: 292 + extraText * 6,
                            child: ListView.separated(
                              scrollDirection: Axis.horizontal,
                              cacheExtent: 96,
                              addAutomaticKeepAlives: false,
                              padding:
                                  const EdgeInsets.symmetric(horizontal: 20),
                              itemCount: watchLater.length,
                              separatorBuilder: (_, __) =>
                                  const SizedBox(width: 12),
                              itemBuilder: (context, index) {
                                final item = watchLater[index];
                                return SizedBox(
                                  key: ValueKey(
                                      'mobile-watchlater-${item.type}:${item.id}'),
                                  width: 142 + extraText * 2,
                                  child: Stack(children: [
                                    Positioned.fill(
                                      child: ContentCard(
                                        title: item.title,
                                        imageUrl: item.imageUrl,
                                        subtitle: item.type == 'series'
                                            ? 'Serie'
                                            : 'Película',
                                        onTap: () => onWatchLater(item),
                                        onLongPress: () =>
                                            onRemoveWatchLater(item),
                                      ),
                                    ),
                                    Positioned(
                                      top: 0,
                                      right: 0,
                                      child: _MobileItemMenu(
                                        label: 'Quitar de Mi lista',
                                        onRemove: () =>
                                            onRemoveWatchLater(item),
                                      ),
                                    ),
                                  ]),
                                );
                              },
                            ),
                          ),
                        ),
                      SliverPadding(
                        padding: const EdgeInsets.fromLTRB(20, 26, 20, 24),
                        sliver: SliverToBoxAdapter(
                          child: MobileSurface(
                            child: Row(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  const Icon(Icons.library_books_outlined,
                                      size: 24, color: AppColors.accent),
                                  const SizedBox(width: 12),
                                  Expanded(
                                    child: Column(
                                      crossAxisAlignment:
                                          CrossAxisAlignment.start,
                                      children: [
                                        const Text('Tu biblioteca',
                                            style: TextStyle(
                                                fontSize: 15,
                                                fontWeight: FontWeight.w700)),
                                        const SizedBox(height: 5),
                                        Text(sessionMessage ?? updateLabel,
                                            style: const TextStyle(
                                                color: AppColors.textSecondary,
                                                fontSize: 13,
                                                height: 1.35)),
                                      ],
                                    ),
                                  ),
                                  IconButton(
                                      tooltip: 'Ajustes de contenido',
                                      onPressed: () => onNavigate('settings'),
                                      icon: const Icon(Icons.tune_rounded,
                                          color: AppColors.accent)),
                                ]),
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ]),
            ),
          )),
    );
  }
}

class _MobileCatalogShelf extends StatelessWidget {
  final String title;
  final String type;
  final List items;
  final Set<String> favoriteIds;
  final ValueChanged<dynamic>? onOpen;
  final ValueChanged<dynamic>? onFavorite;
  final VoidCallback onViewAll;
  const _MobileCatalogShelf(
      {required this.title,
      required this.type,
      required this.items,
      required this.favoriteIds,
      required this.onViewAll,
      this.onOpen,
      this.onFavorite});

  @override
  Widget build(BuildContext context) {
    final extra =
        (MediaQuery.textScalerOf(context).scale(14) - 14).clamp(0.0, 40.0);
    return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      Padding(
          padding: const EdgeInsets.symmetric(horizontal: 20),
          child: MobileSectionHeader(
              title: title,
              onAction: onViewAll,
              actionLabel: 'Ver catálogo de ${title.toLowerCase()}')),
      SizedBox(
        height: 280 + extra * 6,
        child: ListView.separated(
          key: ValueKey('mobile-catalog-shelf-$type'),
          scrollDirection: Axis.horizontal,
          cacheExtent: 80,
          addAutomaticKeepAlives: false,
          padding: const EdgeInsets.symmetric(horizontal: 20),
          itemCount: items.length,
          separatorBuilder: (_, __) => const SizedBox(width: 12),
          itemBuilder: (context, index) {
            final entry = items[index] as Map;
            final id =
                '${entry[type == 'vod' ? 'stream_id' : 'series_id'] ?? ''}';
            final cover =
                '${entry[type == 'vod' ? 'stream_icon' : 'cover'] ?? entry['movie_image'] ?? ''}';
            final year =
                '${entry['year'] ?? entry['releaseDate'] ?? entry['releasedate'] ?? ''}'
                    .split('-')
                    .first;
            final rawRating = double.tryParse(
                '${entry['rating'] ?? ''}'.replaceAll(',', '.'));
            final rating = rawRating != null && rawRating > 0
                ? rawRating.clamp(0.0, 10.0).toDouble()
                : null;
            return SizedBox(
              width: 132 + extra * 2,
              key: ValueKey('mobile-preview-$type-$id'),
              child: ContentCard(
                title: '${entry['name'] ?? 'Sin título'}',
                imageUrl: cover,
                year: year,
                subtitle: type == 'series' ? 'Serie' : 'Película',
                rating: rating,
                isFavorite: favoriteIds.contains(id),
                onTap: () => onOpen?.call(entry),
                onLongPress:
                    onFavorite == null ? null : () => onFavorite?.call(entry),
              ),
            );
          },
        ),
      ),
    ]);
  }
}

class _MobileHomeCard extends StatelessWidget {
  final MobileHomeSection section;
  final bool prominent;
  final bool compact;
  const _MobileHomeCard(
      {required this.section, this.prominent = false, this.compact = false});
  @override
  Widget build(BuildContext context) => Semantics(
        button: true,
        label: '${section.title}, ${section.subtitle}',
        child: Material(
          color: Colors.transparent,
          child: InkWell(
            key: ValueKey('mobile-home-section-${section.id}'),
            borderRadius: BorderRadius.circular(22),
            onTap: section.onOpen,
            child: MobileSurface(
              emphasized: prominent,
              padding: EdgeInsets.all(compact ? 12 : 16),
              child: ConstrainedBox(
                constraints: BoxConstraints(
                    minHeight: compact
                        ? 88
                        : prominent
                            ? 80
                            : 112),
                child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(children: [
                        Container(
                            padding: EdgeInsets.all(compact ? 4 : 9),
                            decoration: BoxDecoration(
                                color: AppColors.accent.withValues(alpha: .12),
                                borderRadius: BorderRadius.circular(12)),
                            child: Icon(section.icon,
                                color: AppColors.accent,
                                size: compact ? 20 : 25)),
                        const Spacer(),
                        if (section.onRefresh != null || section.refreshing)
                          IconButton(
                            tooltip: 'Actualizar ${section.title}',
                            onPressed:
                                section.refreshing ? null : section.onRefresh,
                            icon: section.refreshing
                                ? const SizedBox(
                                    width: 18,
                                    height: 18,
                                    child: CircularProgressIndicator(
                                        strokeWidth: 2))
                                : const Icon(Icons.refresh_rounded,
                                    color: AppColors.textSecondary, size: 19),
                          )
                        else
                          const Icon(Icons.arrow_outward_rounded,
                              size: 18, color: AppColors.textSecondary),
                      ]),
                      SizedBox(height: compact ? 8 : 12),
                      Text(
                          compact && section.id == 'live'
                              ? 'En directo'
                              : section.title,
                          style: TextStyle(
                              fontSize: compact ? 14 : 20,
                              height: 1.15,
                              fontWeight: FontWeight.w800,
                              color: AppColors.textPrimary)),
                      const SizedBox(height: 6),
                      Text(section.subtitle,
                          style: TextStyle(
                              fontSize: compact ? 12 : 13,
                              height: 1.3,
                              color: AppColors.textSecondary)),
                    ]),
              ),
            ),
          ),
        ),
      );
}

class _MobileContinueCard extends StatelessWidget {
  final WatchedItem item;
  final VoidCallback onOpen;
  final VoidCallback onRemove;
  const _MobileContinueCard(
      {required this.item, required this.onOpen, required this.onRemove});
  @override
  Widget build(BuildContext context) => Material(
      color: Colors.transparent,
      child: InkWell(
        borderRadius: BorderRadius.circular(22),
        onTap: onOpen,
        onLongPress: onRemove,
        child: MobileSurface(
          padding: const EdgeInsets.all(12),
          child: Row(children: [
            ClipRRect(
              borderRadius: BorderRadius.circular(12),
              child: SizedBox(
                  width: 74,
                  height: 112,
                  child: CachedImage(url: item.imageUrl, fit: BoxFit.cover)),
            ),
            const SizedBox(width: 12),
            Expanded(
                child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                Row(children: [
                  const Expanded(
                      child: Text('RETOMAR',
                          style: TextStyle(
                              color: AppColors.accent,
                              fontWeight: FontWeight.w700,
                              fontSize: 10,
                              letterSpacing: 1.5))),
                  _MobileItemMenu(
                      label: 'Quitar de Continuar viendo', onRemove: onRemove),
                ]),
                Text(item.title,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                        fontSize: 15,
                        height: 1.25,
                        fontWeight: FontWeight.w700)),
                const SizedBox(height: 10),
                LinearProgressIndicator(
                    value: item.progress,
                    minHeight: 3,
                    backgroundColor: const Color(0xFF263347),
                    color: AppColors.accent),
                const SizedBox(height: 6),
                Text('${item.progressSeconds ~/ 60} min vistos',
                    style: const TextStyle(
                        fontSize: 12, color: AppColors.textSecondary)),
              ],
            )),
          ]),
        ),
      ));
}

class _MobileItemMenu extends StatelessWidget {
  final String label;
  final VoidCallback onRemove;
  const _MobileItemMenu({required this.label, required this.onRemove});
  @override
  Widget build(BuildContext context) => PopupMenuButton<String>(
        tooltip: 'Opciones',
        padding: EdgeInsets.zero,
        constraints: const BoxConstraints(minWidth: 190),
        icon: const Icon(Icons.more_horiz_rounded,
            color: AppColors.textPrimary, size: 22),
        onSelected: (_) => onRemove(),
        itemBuilder: (_) =>
            [PopupMenuItem(value: 'remove', child: Text(label))],
      );
}
