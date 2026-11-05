import 'package:nexo_player/features/auth/presentation/controllers/auth_controller.dart';
import 'package:nexo_player/features/auth/presentation/controllers/session_controller.dart';
import 'package:nexo_player/shared/widgets/feature_placeholder.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:intl/intl.dart';

class AuthScreen extends ConsumerStatefulWidget {
  const AuthScreen({super.key});

  @override
  ConsumerState<AuthScreen> createState() => _AuthScreenState();
}

class _AuthScreenState extends ConsumerState<AuthScreen> {
  final _xtreamFormKey = GlobalKey<FormState>();
  final _m3uFormKey = GlobalKey<FormState>();

  final _xtreamNameController = TextEditingController();
  final _xtreamServerController = TextEditingController();
  final _xtreamUserController = TextEditingController();
  final _xtreamPasswordController = TextEditingController();

  final _m3uNameController = TextEditingController();
  final _m3uUrlController = TextEditingController();
  final _m3uEpgController = TextEditingController();

  @override
  void dispose() {
    _xtreamNameController.dispose();
    _xtreamServerController.dispose();
    _xtreamUserController.dispose();
    _xtreamPasswordController.dispose();
    _m3uNameController.dispose();
    _m3uUrlController.dispose();
    _m3uEpgController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final authState = ref.watch(authControllerProvider);
    final session = ref.watch(sessionControllerProvider);
    final theme = Theme.of(context);

    if (session.isAuthenticated) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) {
          context.go('/app/live');
        }
      });
    }

    return DefaultTabController(
      length: 2,
      child: Scaffold(
        body: DecoratedBox(
          decoration: const BoxDecoration(
            gradient: LinearGradient(
              begin: Alignment.topCenter,
              end: Alignment.bottomCenter,
              colors: [
                Color(0xFF09060F),
                Color(0xFF2A102D),
                Color(0xFF120C1B),
              ],
            ),
          ),
          child: SafeArea(
            child: Center(
              child: SingleChildScrollView(
                padding: const EdgeInsets.all(20),
                child: ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 1080),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      const FeaturePlaceholder(
                        title: 'Get started',
                        description:
                            'Validate a source (Xtream or M3U) or import a playlist to begin.',
                        highlights: [
                          'Source onboarding',
                          'Import playlists',
                          'Session persistence',
                        ],
                      ),
                      const SizedBox(height: 24),
                      Card(
                        child: Padding(
                          padding: const EdgeInsets.all(24),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.stretch,
                            children: [
                              Text(
                                'Source Onboarding',
                                style: theme.textTheme.headlineSmall?.copyWith(
                                  fontWeight: FontWeight.w700,
                                ),
                              ),
                              const SizedBox(height: 8),
                              Text(
                                'Choose the source style you want to validate first. The saved source becomes the active session for the new app shell.',
                                style: theme.textTheme.bodyLarge,
                              ),
                              const SizedBox(height: 24),
                              const TabBar(
                                tabs: [
                                  Tab(text: 'Xtream Codes'),
                                  Tab(text: 'M3U Playlist'),
                                ],
                              ),
                              const SizedBox(height: 24),
                              SizedBox(
                                height: 460,
                                child: TabBarView(
                                  children: [
                                    _buildXtreamForm(context, authState),
                                    _buildM3uForm(context, authState),
                                  ],
                                ),
                              ),
                              if (authState.errorMessage != null) ...[
                                const SizedBox(height: 16),
                                Text(
                                  authState.errorMessage!,
                                  style: theme.textTheme.bodyMedium?.copyWith(
                                    color: theme.colorScheme.error,
                                    fontWeight: FontWeight.w600,
                                  ),
                                ),
                              ],
                            ],
                          ),
                        ),
                      ),
                      const SizedBox(height: 24),
                      _buildLatestPreview(context, authState),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildXtreamForm(BuildContext context, AuthState authState) {
    return Form(
      key: _xtreamFormKey,
      child: ListView(
        children: [
          TextFormField(
            controller: _xtreamNameController,
            textInputAction: TextInputAction.next,
            decoration: const InputDecoration(
              labelText: 'Display name',
              hintText: 'Living room provider',
            ),
          ),
          const SizedBox(height: 16),
          TextFormField(
            controller: _xtreamServerController,
            textInputAction: TextInputAction.next,
            decoration: const InputDecoration(
              labelText: 'Server URL',
              hintText: 'http://portal.example.com',
            ),
            validator: (value) => value == null || value.trim().isEmpty
                ? 'Server URL is required.'
                : null,
          ),
          const SizedBox(height: 16),
          TextFormField(
            controller: _xtreamUserController,
            textInputAction: TextInputAction.next,
            decoration: const InputDecoration(
              labelText: 'Username',
              hintText: 'client001',
            ),
            validator: (value) => value == null || value.trim().isEmpty
                ? 'Username is required.'
                : null,
          ),
          const SizedBox(height: 16),
          TextFormField(
            controller: _xtreamPasswordController,
            obscureText: true,
            decoration: const InputDecoration(
              labelText: 'Password',
            ),
            onFieldSubmitted: (_) => _submitXtream(),
            validator: (value) =>
                value == null || value.isEmpty ? 'Password is required.' : null,
          ),
          const SizedBox(height: 24),
          FilledButton.icon(
            onPressed: authState.isSubmitting ? null : _submitXtream,
            icon: authState.isSubmitting
                ? const SizedBox.square(
                    dimension: 18,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  )
                : const Icon(Icons.lock_open_rounded),
            label: const Text('Validate Xtream source'),
          ),
        ],
      ),
    );
  }

  Widget _buildM3uForm(BuildContext context, AuthState authState) {
    return Form(
      key: _m3uFormKey,
      child: ListView(
        children: [
          TextFormField(
            controller: _m3uNameController,
            textInputAction: TextInputAction.next,
            decoration: const InputDecoration(
              labelText: 'Display name',
              hintText: 'Backup playlist',
            ),
          ),
          const SizedBox(height: 16),
          TextFormField(
            controller: _m3uUrlController,
            textInputAction: TextInputAction.next,
            decoration: const InputDecoration(
              labelText: 'Playlist URL',
              hintText: 'https://provider.example.com/playlist.m3u',
            ),
            validator: (value) => value == null || value.trim().isEmpty
                ? 'Playlist URL is required.'
                : null,
          ),
          const SizedBox(height: 16),
          TextFormField(
            controller: _m3uEpgController,
            decoration: const InputDecoration(
              labelText: 'EPG URL',
              hintText: 'Optional XMLTV source',
            ),
            onFieldSubmitted: (_) => _submitM3u(),
          ),
          const SizedBox(height: 24),
          FilledButton.icon(
            onPressed: authState.isSubmitting ? null : _submitM3u,
            icon: authState.isSubmitting
                ? const SizedBox.square(
                    dimension: 18,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  )
                : const Icon(Icons.playlist_add_check_circle_outlined),
            label: const Text('Import M3U source'),
          ),
        ],
      ),
    );
  }

  Widget _buildLatestPreview(BuildContext context, AuthState authState) {
    final theme = Theme.of(context);
    final xtreamPreview = authState.xtreamPreview;
    final m3uPreview = authState.m3uPreview;

    if (xtreamPreview == null && m3uPreview == null) {
      return const SizedBox.shrink();
    }

    if (xtreamPreview != null) {
      return Card(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                'Latest Xtream validation',
                style: theme.textTheme.titleLarge
                    ?.copyWith(fontWeight: FontWeight.w700),
              ),
              const SizedBox(height: 12),
              Text('Base URL: ${xtreamPreview.normalizedBaseUrl}'),
              const SizedBox(height: 8),
              Text('User: ${xtreamPreview.displayName}'),
              const SizedBox(height: 8),
              Text('Status: ${xtreamPreview.status}'),
              if (xtreamPreview.expiresAt != null) ...[
                const SizedBox(height: 8),
                Text(
                  'Expires: ${DateFormat.yMMMd().add_jm().format(xtreamPreview.expiresAt!)}',
                ),
              ],
              const SizedBox(height: 14),
              Wrap(
                spacing: 10,
                runSpacing: 10,
                children: xtreamPreview.allowedOutputFormats
                    .map((item) => Chip(label: Text(item.toUpperCase())))
                    .toList(growable: false),
              ),
            ],
          ),
        ),
      );
    }

    return Card(
      child: Padding(
        padding: const EdgeInsets.all(24),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              'Latest M3U import preview',
              style: theme.textTheme.titleLarge
                  ?.copyWith(fontWeight: FontWeight.w700),
            ),
            const SizedBox(height: 12),
            Text('Playlist: ${m3uPreview!.resolvedPlaylistUrl}'),
            if ((m3uPreview.resolvedEpgUrl ?? '').isNotEmpty) ...[
              const SizedBox(height: 8),
              Text('EPG: ${m3uPreview.resolvedEpgUrl}'),
            ],
            const SizedBox(height: 12),
            Wrap(
              spacing: 10,
              runSpacing: 10,
              children: [
                Chip(label: Text('${m3uPreview.channelsCount} channels')),
                Chip(label: Text('${m3uPreview.categoriesCount} categories')),
                Chip(
                    label: Text('${m3uPreview.catchupChannelsCount} catch-up')),
              ],
            ),
            if (m3uPreview.sampleChannels.isNotEmpty) ...[
              const SizedBox(height: 14),
              Text(
                'Sample channels: ${m3uPreview.sampleChannels.join(', ')}',
              ),
            ],
          ],
        ),
      ),
    );
  }

  Future<void> _submitXtream() async {
    if (!_xtreamFormKey.currentState!.validate()) {
      return;
    }

    final success =
        await ref.read(authControllerProvider.notifier).submitXtream(
              name: _xtreamNameController.text,
              serverUrl: _xtreamServerController.text,
              username: _xtreamUserController.text,
              password: _xtreamPasswordController.text,
            );

    if (!mounted) {
      return;
    }

    if (success) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Xtream source validated and activated.')),
      );
      context.go('/app/live');
    }
  }

  Future<void> _submitM3u() async {
    if (!_m3uFormKey.currentState!.validate()) {
      return;
    }

    final success = await ref.read(authControllerProvider.notifier).submitM3u(
          name: _m3uNameController.text,
          playlistUrl: _m3uUrlController.text,
          epgUrl: _m3uEpgController.text,
        );

    if (!mounted) {
      return;
    }

    if (success) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('M3U source imported and activated.')),
      );
      context.go('/app/live');
    }
  }
}
