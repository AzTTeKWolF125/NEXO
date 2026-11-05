import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../config/app_build_config.dart';
import '../config/device_mode.dart';
import '../models/models.dart';
import '../state/app_state.dart';
import '../theme/app_theme.dart';
import '../widgets/account_profile.dart';
import '../widgets/account_editor.dart';
import '../widgets/tv_controls.dart';
import '../widgets/mobile_chrome.dart';
import 'dashboard_screen.dart';
import 'channels_only_screen.dart';
import 'demo_mode_screen.dart';
import 'home_screen.dart';
import 'local_files_screen.dart';
import 'login_screen.dart';

class AccountSelectionScreen extends StatefulWidget {
  const AccountSelectionScreen({super.key});

  @override
  State<AccountSelectionScreen> createState() => _AccountSelectionScreenState();
}

class _AccountSelectionScreenState extends State<AccountSelectionScreen> {
  bool _editing = false;

  void _openAddAccount(BuildContext context) {
    Navigator.pushReplacement(
      context,
      MaterialPageRoute(builder: (_) => const LoginScreen()),
    );
  }

  void _openDemo(BuildContext context) {
    if (!AppBuildConfig.allowsDemo) return;
    Navigator.push(
      context,
      MaterialPageRoute(builder: (_) => const DemoModeScreen()),
    );
  }

  Future<void> _openAccount(
    BuildContext context,
    AppState state,
    int index,
  ) async {
    await state.switchAccount(index);
    if (!context.mounted) return;
    final account = state.activeAccount;
    if (account == null) return;

    final isTv = !DeviceMode.isDesktopPlatform &&
        (state.uiMode == 'tv' ||
            (state.uiMode == 'auto' && DeviceMode.isTv(context)));
    Navigator.of(context).pushReplacement(
      MaterialPageRoute(
        builder: (_) {
          if (account.isLocal) return LocalFilesScreen(appState: state);
          if (account.channelsOnly) {
            return ChannelsOnlyScreen(account: account, state: state);
          }
          if (isTv) return const HomeScreen();
          return DashboardScreen(account: account, state: state);
        },
      ),
    );
  }

  Future<void> _editProfile(
    BuildContext context,
    AppState state,
    int index,
    Account account,
  ) async {
    await editAccountProfile(context, state,
        account: account, allowDelete: true);
  }

  @override
  Widget build(BuildContext context) {
    final state = context.watch<AppState>();
    final isTv = !DeviceMode.isDesktopPlatform &&
        (state.uiMode == 'tv' ||
            (state.uiMode == 'auto' && DeviceMode.isTv(context)));

    if (MobileUi.isActive(context)) return _mobileProfiles(context, state);

    return Scaffold(
      backgroundColor: AppColors.bg,
      body: SafeArea(
        child: Center(
          child: SingleChildScrollView(
            padding: EdgeInsets.symmetric(
              horizontal: isTv ? 42 : 20,
              vertical: isTv ? 30 : 22,
            ),
            child: ConstrainedBox(
              constraints: BoxConstraints(maxWidth: isTv ? 1040 : 620),
              child: FocusTraversalGroup(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    const _BrandMark(),
                    const SizedBox(height: 20),
                    Text(
                      _editing ? 'Administrar perfiles' : '¿Quién está viendo?',
                      textAlign: TextAlign.center,
                      style: TextStyle(
                        color: AppColors.textPrimary,
                        fontSize: isTv ? 30 : 24,
                        fontWeight: FontWeight.w800,
                      ),
                    ),
                    if (!state.activeSessionAuthorized &&
                        state.activeSessionMessage != null) ...[
                      const SizedBox(height: 14),
                      _SessionMessage(message: state.activeSessionMessage!),
                    ],
                    const SizedBox(height: 24),
                    if (state.accounts.isEmpty)
                      _EmptyProfiles(onAdd: () => _openAddAccount(context))
                    else
                      LayoutBuilder(
                        builder: (context, constraints) {
                          final columns = isTv
                              ? (state.accounts.length >= 4 ? 4 : 3)
                              : (constraints.maxWidth >= 520 ? 3 : 2);
                          return GridView.builder(
                            shrinkWrap: true,
                            physics: const NeverScrollableScrollPhysics(),
                            itemCount: state.accounts.length,
                            gridDelegate:
                                SliverGridDelegateWithFixedCrossAxisCount(
                              crossAxisCount: columns,
                              crossAxisSpacing: isTv ? 24 : 14,
                              mainAxisSpacing: isTv ? 20 : 14,
                              mainAxisExtent: isTv ? 190 : 166,
                            ),
                            itemBuilder: (context, index) {
                              final account = state.accounts[index];
                              return _ProfileCard(
                                account: account,
                                isTv: isTv,
                                editing: _editing,
                                autofocus: index == 0,
                                onPressed: () => _editing
                                    ? _editProfile(
                                        context,
                                        state,
                                        index,
                                        account,
                                      )
                                    : _openAccount(context, state, index),
                                onEdit: () => _editProfile(
                                  context,
                                  state,
                                  index,
                                  account,
                                ),
                              );
                            },
                          );
                        },
                      ),
                    const SizedBox(height: 22),
                    Wrap(
                      alignment: WrapAlignment.center,
                      spacing: 12,
                      runSpacing: 10,
                      children: [
                        if (state.accounts.isNotEmpty)
                          SizedBox(
                            width: isTv ? 220 : 190,
                            child: TvFocusButton(
                              icon: _editing
                                  ? Icons.check_rounded
                                  : Icons.edit_rounded,
                              label: _editing ? 'Listo' : 'Administrar',
                              height: isTv ? 52 : 48,
                              filled: _editing,
                              onPressed: () =>
                                  setState(() => _editing = !_editing),
                            ),
                          ),
                        SizedBox(
                          width: isTv ? 220 : 190,
                          child: TvFocusButton(
                            icon: Icons.add_rounded,
                            label: 'Agregar cuenta',
                            height: isTv ? 52 : 48,
                            onPressed: () => _openAddAccount(context),
                          ),
                        ),
                        if (AppBuildConfig.allowsDemo)
                          SizedBox(
                            width: isTv ? 220 : 190,
                            child: TvFocusButton(
                              icon: Icons.visibility_outlined,
                              label: 'Modo demo',
                              height: isTv ? 52 : 48,
                              onPressed: () => _openDemo(context),
                            ),
                          ),
                      ],
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _mobileProfiles(BuildContext context, AppState state) =>
      MobileChromeScope(
        child: Scaffold(
          key: const ValueKey('mobile-profile-picker'),
          backgroundColor: AppColors.bg,
          appBar: MobileTopBar(
              title: 'Perfiles',
              eyebrow: 'NEXO',
              height: 72 +
                  (MediaQuery.textScalerOf(context).scale(23) - 23)
                          .clamp(0.0, 48.0) *
                      1.6),
          body: MobileCanvas(
            child: SafeArea(
                top: false,
                child: CustomScrollView(slivers: [
                  const SliverPadding(
                    padding: EdgeInsets.fromLTRB(22, 28, 22, 24),
                    sliver: SliverToBoxAdapter(
                        child: MobileEnter(
                            child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text('¿Quién está viendo?',
                            style: TextStyle(
                                fontSize: 29,
                                fontWeight: FontWeight.w900,
                                height: 1.15)),
                        SizedBox(height: 10),
                        Text('Elige tu perfil para continuar.',
                            style: TextStyle(
                                color: AppColors.textSecondary,
                                fontSize: 15,
                                height: 1.4)),
                      ],
                    ))),
                  ),
                  SliverPadding(
                    padding: const EdgeInsets.symmetric(horizontal: 20),
                    sliver: SliverList.builder(
                      itemCount: state.accounts.length,
                      itemBuilder: (context, index) {
                        final account = state.accounts[index];
                        return Padding(
                          padding: const EdgeInsets.only(bottom: 12),
                          child: Material(
                              color: Colors.transparent,
                              child: InkWell(
                                key: ValueKey('mobile-profile-$index'),
                                borderRadius: BorderRadius.circular(22),
                                onTap: () => _editing
                                    ? _editProfile(
                                        context, state, index, account)
                                    : _openAccount(context, state, index),
                                onLongPress: () => _editProfile(
                                    context, state, index, account),
                                child: MobileSurface(
                                  emphasized: _editing,
                                  child: Row(children: [
                                    AccountAvatar(account: account, size: 58),
                                    const SizedBox(width: 15),
                                    Expanded(
                                        child: Column(
                                      crossAxisAlignment:
                                          CrossAxisAlignment.start,
                                      children: [
                                        Text(account.name,
                                            style: const TextStyle(
                                                fontWeight: FontWeight.w800,
                                                fontSize: 18)),
                                        const SizedBox(height: 8),
                                        AccountExpiryBadge(account: account),
                                      ],
                                    )),
                                    IconButton(
                                      tooltip: 'Editar ${account.name}',
                                      onPressed: () => _editProfile(
                                          context, state, index, account),
                                      icon: Icon(
                                          _editing
                                              ? Icons.edit_rounded
                                              : Icons.more_horiz_rounded,
                                          color: AppColors.accent),
                                    ),
                                  ]),
                                ),
                              )),
                        );
                      },
                    ),
                  ),
                  SliverPadding(
                    padding: const EdgeInsets.fromLTRB(20, 10, 20, 28),
                    sliver: SliverToBoxAdapter(
                        child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        FilledButton.icon(
                            style: FilledButton.styleFrom(
                                backgroundColor: AppColors.accent,
                                foregroundColor: AppColors.bg,
                                padding:
                                    const EdgeInsets.symmetric(vertical: 17),
                                shape: RoundedRectangleBorder(
                                    borderRadius: BorderRadius.circular(16))),
                            onPressed: () => _openAddAccount(context),
                            icon: const Icon(Icons.add_rounded),
                            label: const Text('Agregar cuenta')),
                        if (state.accounts.isNotEmpty) ...[
                          const SizedBox(height: 10),
                          OutlinedButton.icon(
                            onPressed: () =>
                                setState(() => _editing = !_editing),
                            icon: Icon(_editing
                                ? Icons.check_rounded
                                : Icons.edit_outlined),
                            label: Text(_editing ? 'Listo' : 'Administrar'),
                          ),
                        ],
                        if (AppBuildConfig.allowsDemo) ...[
                          const SizedBox(height: 10),
                          TextButton.icon(
                              onPressed: () => _openDemo(context),
                              icon: const Icon(Icons.visibility_outlined),
                              label: const Text('Modo demo')),
                        ],
                      ],
                    )),
                  ),
                ])),
          ),
        ),
      );
}

class _BrandMark extends StatelessWidget {
  const _BrandMark();

  @override
  Widget build(BuildContext context) {
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        ClipRRect(
          borderRadius: BorderRadius.circular(14),
          child: Image.asset(
            'nexoLogoApp.png',
            width: 52,
            height: 52,
            fit: BoxFit.cover,
            errorBuilder: (_, __, ___) => const Icon(
              Icons.play_circle_fill_rounded,
              color: AppColors.accent,
              size: 46,
            ),
          ),
        ),
        const SizedBox(width: 12),
        const Text(
          'NEXO',
          style: TextStyle(
            color: AppColors.textPrimary,
            fontSize: 24,
            fontWeight: FontWeight.w900,
            letterSpacing: 1.2,
          ),
        ),
      ],
    );
  }
}

class _ProfileCard extends StatelessWidget {
  final Account account;
  final bool isTv;
  final bool editing;
  final bool autofocus;
  final VoidCallback onPressed;
  final VoidCallback onEdit;

  const _ProfileCard({
    required this.account,
    required this.isTv,
    required this.editing,
    required this.autofocus,
    required this.onPressed,
    required this.onEdit,
  });

  @override
  Widget build(BuildContext context) {
    final avatarSize = isTv ? 116.0 : 100.0;
    return TvFocusableAction(
      autofocus: autofocus,
      ensureVisible: true,
      onPressed: onPressed,
      onLongPress: onEdit,
      builder: (context, focused) => AnimatedScale(
        duration: const Duration(milliseconds: 140),
        scale: focused ? 1.06 : 1,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            AccountExpiryBadge(account: account, compact: !isTv),
            const SizedBox(height: 8),
            Stack(
              clipBehavior: Clip.none,
              children: [
                AccountAvatar(
                  account: account,
                  size: avatarSize,
                  selected: focused,
                ),
                if (editing)
                  Positioned(
                    right: -5,
                    bottom: -5,
                    child: Container(
                      width: 34,
                      height: 34,
                      decoration: BoxDecoration(
                        color: AppColors.accent,
                        shape: BoxShape.circle,
                        border: Border.all(color: AppColors.bg, width: 3),
                      ),
                      child: const Icon(
                        Icons.edit_rounded,
                        color: Colors.black,
                        size: 17,
                      ),
                    ),
                  ),
              ],
            ),
            const SizedBox(height: 8),
            Text(
              account.name,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              textAlign: TextAlign.center,
              style: TextStyle(
                color: focused ? Colors.white : AppColors.textSecondary,
                fontSize: isTv ? 16 : 14,
                fontWeight: focused ? FontWeight.w800 : FontWeight.w600,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _EmptyProfiles extends StatelessWidget {
  final VoidCallback onAdd;

  const _EmptyProfiles({required this.onAdd});

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      width: 210,
      child: TvFocusButton(
        icon: Icons.person_add_alt_1_rounded,
        label: 'Crear perfil',
        filled: true,
        autofocus: true,
        onPressed: onAdd,
      ),
    );
  }
}

class _SessionMessage extends StatelessWidget {
  final String message;

  const _SessionMessage({required this.message});

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: AppColors.error.withValues(alpha: 0.14),
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: AppColors.error.withValues(alpha: 0.55)),
      ),
      child: Text(
        message,
        textAlign: TextAlign.center,
        style: const TextStyle(
          color: AppColors.textPrimary,
          fontSize: 12.5,
          fontWeight: FontWeight.w600,
        ),
      ),
    );
  }
}
