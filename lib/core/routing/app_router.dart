import 'package:nexo_player/features/auth/presentation/screens/app_launch_gate.dart';
import 'package:nexo_player/features/auth/presentation/screens/auth_screen.dart';
import 'package:nexo_player/features/epg/presentation/screens/epg_screen.dart';
import 'package:nexo_player/features/live_tv/presentation/screens/live_tv_screen.dart';
import 'package:nexo_player/features/series/presentation/screens/series_screen.dart';
import 'package:nexo_player/features/settings/presentation/screens/settings_screen.dart';
import 'package:nexo_player/features/vod/presentation/screens/vod_screen.dart';
import 'package:nexo_player/shared/widgets/app_shell_scaffold.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

final appRouterProvider = Provider<GoRouter>((ref) {
  return GoRouter(
    initialLocation: '/',
    routes: [
      GoRoute(
        path: '/',
        builder: (context, state) => const AppLaunchGate(),
      ),
      GoRoute(
        path: '/auth',
        builder: (context, state) => const AuthScreen(),
      ),
      ShellRoute(
        builder: (context, state, child) => AppShellScaffold(
          location: state.uri.toString(),
          child: child,
        ),
        routes: [
          GoRoute(
            path: '/app/live',
            builder: (context, state) => const LiveTvScreen(),
          ),
          GoRoute(
            path: '/app/vod',
            builder: (context, state) => const VodScreen(),
          ),
          GoRoute(
            path: '/app/series',
            builder: (context, state) => const SeriesScreen(),
          ),
          GoRoute(
            path: '/app/epg',
            builder: (context, state) => const EpgScreen(),
          ),
          GoRoute(
            path: '/app/settings',
            builder: (context, state) => const SettingsScreen(),
          ),
        ],
      ),
    ],
  );
});
