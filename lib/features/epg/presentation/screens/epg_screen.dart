import 'package:nexo_player/features/auth/presentation/controllers/session_controller.dart';
import 'package:nexo_player/shared/widgets/feature_placeholder.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

class EpgScreen extends ConsumerWidget {
  const EpgScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final activeSource = ref.watch(sessionControllerProvider).activeSource;

    return Padding(
      padding: const EdgeInsets.all(20),
      child: FeaturePlaceholder(
        title: 'EPG',
        description: 'Channel program guide for the active source.',
        highlights: const [
          'Now / Next',
          'Full guide',
        ],
        trailing: activeSource == null
            ? null
            : Chip(
                label: Text(activeSource.epgUrl.isEmpty
                    ? 'API-backed EPG'
                    : 'Custom EPG source'),
              ),
      ),
    );
  }
}
