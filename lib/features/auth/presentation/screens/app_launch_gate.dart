import 'package:nexo_player/features/auth/presentation/controllers/session_controller.dart';
import 'package:nexo_player/theme/app_theme.dart';
import 'package:nexo_player/widgets/app_logo.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

class AppLaunchGate extends ConsumerStatefulWidget {
  const AppLaunchGate({super.key});

  @override
  ConsumerState<AppLaunchGate> createState() => _AppLaunchGateState();
}

class _AppLaunchGateState extends ConsumerState<AppLaunchGate> {
  @override
  Widget build(BuildContext context) {
    final session = ref.watch(sessionControllerProvider);

    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || session.isLoading) {
        return;
      }

      final destination = session.isAuthenticated ? '/app/live' : '/auth';
      final currentLocation = GoRouterState.of(context).uri.toString();
      if (currentLocation != destination) {
        context.go(destination);
      }
    });

    return Scaffold(
      body: DecoratedBox(
        decoration: const BoxDecoration(
          gradient: LinearGradient(
            begin: Alignment.topLeft,
            end: Alignment.bottomRight,
            colors: [
              AppColors.bg,
              AppColors.surface,
              AppColors.accentBg,
            ],
          ),
        ),
        child: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 420),
            child: Card(
              child: Padding(
                padding: const EdgeInsets.all(28),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    const AppLogo(),
                    const SizedBox(height: 18),
                    Text(
                      'NEXO',
                      style:
                          Theme.of(context).textTheme.headlineSmall?.copyWith(
                                fontWeight: FontWeight.w700,
                              ),
                    ),
                    const SizedBox(height: 12),
                    Text(
                      session.isLoading
                          ? 'Preparing source storage, routing, and playback services.'
                          : 'Redirecting to the correct experience.',
                      textAlign: TextAlign.center,
                      style: Theme.of(context).textTheme.bodyLarge,
                    ),
                    const SizedBox(height: 24),
                    const CircularProgressIndicator(),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
