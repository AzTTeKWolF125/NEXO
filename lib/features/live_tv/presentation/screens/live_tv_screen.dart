import 'package:nexo_player/features/auth/presentation/controllers/session_controller.dart';
import 'package:nexo_player/shared/widgets/feature_placeholder.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

class LiveTvScreen extends ConsumerWidget {
  const LiveTvScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final activeSource = ref.watch(sessionControllerProvider).activeSource;

    return ListView(
      padding: const EdgeInsets.all(20),
      children: [
        FeaturePlaceholder(
          title: 'Live TV',
          description: 'Browse and play live channels from the active source.',
          highlights: const [
            'Channel categories',
            'Channel groups',
            'Adaptive playback',
          ],
          trailing: activeSource == null
              ? null
              : Chip(label: Text(activeSource.sourceLabel)),
        ),
        if (activeSource != null) ...[
          const SizedBox(height: 20),
          Card(
            child: Padding(
              padding: const EdgeInsets.all(24),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    activeSource.name,
                    style: Theme.of(context).textTheme.titleLarge?.copyWith(
                          fontWeight: FontWeight.w700,
                        ),
                  ),
                  const SizedBox(height: 10),
                  Text(
                    activeSource.isXtream
                        ? activeSource.serverUrl
                        : activeSource.m3uUrl,
                  ),
                  if (activeSource.allowedOutputFormats.isNotEmpty) ...[
                    const SizedBox(height: 14),
                    Wrap(
                      spacing: 10,
                      runSpacing: 10,
                      children: activeSource.allowedOutputFormats
                          .map((item) => Chip(label: Text(item.toUpperCase())))
                          .toList(growable: false),
                    ),
                  ],
                ],
              ),
            ),
          ),
        ],
      ],
    );
  }
}
