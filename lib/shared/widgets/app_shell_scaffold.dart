import 'package:nexo_player/features/auth/presentation/controllers/session_controller.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

class AppShellScaffold extends ConsumerWidget {
  const AppShellScaffold({
    super.key,
    required this.child,
    required this.location,
  });

  final Widget child;
  final String location;

  static const _destinations = <({String label, IconData icon, String path})>[
    (label: 'Live', icon: Icons.live_tv_rounded, path: '/app/live'),
    (label: 'VOD', icon: Icons.movie_creation_outlined, path: '/app/vod'),
    (label: 'Series', icon: Icons.video_library_outlined, path: '/app/series'),
    (label: 'EPG', icon: Icons.grid_view_rounded, path: '/app/epg'),
    (label: 'Settings', icon: Icons.tune_rounded, path: '/app/settings'),
  ];

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final session = ref.watch(sessionControllerProvider);
    final selectedIndex = _destinations.indexWhere(
      (destination) => location.startsWith(destination.path),
    );
    final activeIndex = selectedIndex < 0 ? 0 : selectedIndex;
    final activeSource = session.activeSource;
    final wideLayout = MediaQuery.sizeOf(context).width >= 920;

    final body = SafeArea(
      child: Row(
        children: [
          if (wideLayout)
            NavigationRail(
              selectedIndex: activeIndex,
              onDestinationSelected: (index) {
                context.go(_destinations[index].path);
              },
              destinations: [
                for (final destination in _destinations)
                  NavigationRailDestination(
                    icon: Icon(destination.icon),
                    label: Text(destination.label),
                  ),
              ],
            ),
          Expanded(child: child),
        ],
      ),
    );

    return Scaffold(
      appBar: AppBar(
        title: Text(_destinations[activeIndex].label),
        actions: [
          if (activeSource != null)
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 12),
              child: Chip(
                avatar: const Icon(Icons.dns_rounded, size: 18),
                label: Text(activeSource.name),
              ),
            ),
        ],
      ),
      body: body,
      bottomNavigationBar: wideLayout
          ? null
          : NavigationBar(
              selectedIndex: activeIndex,
              onDestinationSelected: (index) {
                context.go(_destinations[index].path);
              },
              destinations: [
                for (final destination in _destinations)
                  NavigationDestination(
                    icon: Icon(destination.icon),
                    label: destination.label,
                  ),
              ],
            ),
    );
  }
}
