import 'package:nexo_player/core/routing/app_router.dart';
import 'package:nexo_player/core/theme/nexo_theme.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

class NexoApp extends ConsumerWidget {
  const NexoApp({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final router = ref.watch(appRouterProvider);

    return MaterialApp.router(
      title: 'NEXO',
      debugShowCheckedModeBanner: false,
      theme: buildNexoTheme(),
      routerConfig: router,
    );
  }
}
