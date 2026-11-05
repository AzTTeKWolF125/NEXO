import 'package:nexo_player/features/auth/presentation/controllers/session_controller.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:intl/intl.dart';

class SettingsScreen extends ConsumerWidget {
  const SettingsScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final session = ref.watch(sessionControllerProvider);
    final controller = ref.read(sessionControllerProvider.notifier);
    final theme = Theme.of(context);

    return ListView(
      padding: const EdgeInsets.all(20),
      children: [
        Card(
          child: Padding(
            padding: const EdgeInsets.all(24),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'Saved sources',
                  style: theme.textTheme.headlineSmall?.copyWith(
                    fontWeight: FontWeight.w700,
                  ),
                ),
                const SizedBox(height: 8),
                Text(
                  'Manage your saved sources for playback and routing.',
                  style: theme.textTheme.bodyLarge,
                ),
                const SizedBox(height: 20),
                if (session.sources.isEmpty)
                  const Text('No sources saved yet.')
                else
                  ...session.sources.map(
                    (source) => ListTile(
                      contentPadding: EdgeInsets.zero,
                      title: Text(source.name),
                      subtitle: Text(
                        source.isXtream ? source.serverUrl : source.m3uUrl,
                      ),
                      trailing: Wrap(
                        spacing: 10,
                        crossAxisAlignment: WrapCrossAlignment.center,
                        children: [
                          if (source.expiresAt != null)
                            Text(
                              DateFormat.yMMMd().format(source.expiresAt!),
                              style: theme.textTheme.bodySmall,
                            ),
                          ChoiceChip(
                            label: Text(
                                source.isActive ? 'Active' : 'Make active'),
                            selected: source.isActive,
                            onSelected: source.isActive
                                ? null
                                : (_) => controller.activateSource(source.id),
                          ),
                        ],
                      ),
                    ),
                  ),
                const SizedBox(height: 16),
                OutlinedButton.icon(
                  onPressed: session.activeSource == null
                      ? null
                      : () async {
                          await controller.signOut();
                          if (context.mounted) {
                            context.go('/auth');
                          }
                        },
                  icon: const Icon(Icons.logout_rounded),
                  label: const Text('Sign out active source'),
                ),
              ],
            ),
          ),
        ),
      ],
    );
  }
}
