import 'package:flutter/material.dart';
import 'package:package_info_plus/package_info_plus.dart';

import '../config/device_mode.dart';
import '../models/models.dart';
import '../services/app_cache_service.dart';
import '../services/native_continue_watching_service.dart';
import '../services/player_manager.dart';
import '../state/app_state.dart';
import '../theme/app_theme.dart';
import '../widgets/common.dart';
import '../widgets/account_profile.dart';
import '../widgets/account_editor.dart';
import '../widgets/tv_controls.dart';
import '../widgets/play_update_button.dart';
import '../widgets/mobile_chrome.dart';
import 'account_selection_screen.dart';
import 'channels_only_screen.dart';
import 'dashboard_screen.dart';
import 'home_screen.dart';
import 'login_screen.dart';
import 'local_files_screen.dart';

Color _settingsHint(BuildContext context) =>
    MobileUi.isActive(context) ? AppColors.textSecondary : AppColors.textHint;

class SettingsScreen extends StatelessWidget {
  final AppState state;

  const SettingsScreen({super.key, required this.state});

  Future<void> _switchAndOpenAccount(
    BuildContext context,
    int index,
    Account account,
  ) async {
    final navigator = Navigator.of(context);
    await state.switchAccount(index);
    if (!context.mounted) return;

    final isTv = !DeviceMode.isDesktopPlatform &&
        (state.uiMode == 'tv' ||
            (state.uiMode == 'auto' && DeviceMode.isTv(context)));
    navigator.pushAndRemoveUntil(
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
      (_) => false,
    );
  }

  Future<void> _setChannelsOnly(
    BuildContext context,
    bool enabled,
  ) async {
    final account = state.activeAccount;
    if (account == null || account.isLocal) return;
    final index = state.accounts.indexWhere(
      (candidate) => candidate.continueAccountKey == account.continueAccountKey,
    );
    if (index < 0) return;

    final updated = account.copyWith(channelsOnly: enabled);
    await state.updateAccount(index, updated);
    if (!context.mounted || !enabled) return;
    Navigator.of(context).pushAndRemoveUntil(
      MaterialPageRoute(
        builder: (_) => ChannelsOnlyScreen(account: updated, state: state),
      ),
      (_) => false,
    );
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
        listenable: state, builder: (context, _) => _buildContent(context));
  }

  Widget _buildContent(BuildContext context) {
    return MobileChromeScope(
        child: FocusTraversalGroup(
      child: Scaffold(
        backgroundColor: AppColors.bg,
        appBar: AppBar(
          leading: const SafeBackButton(),
          title: const Text('Ajustes'),
        ),
        body: MobileCanvas(
            child: _ScrollEdgeFadeList(
          child: ListView(
            padding: const EdgeInsets.all(16),
            children: [
              _sectionHeader('Cuentas'),
              ...state.accounts.asMap().entries.map((e) {
                final i = e.key;
                final acc = e.value;
                final isActive = state.activeAccountKey == acc.accountKey;

                return _card(
                  child: ListTile(
                    onTap: () => _showEditAccountDialog(context, i, acc),
                    leading: AccountAvatar(
                      account: acc,
                      size: 42,
                      selected: isActive,
                    ),
                    title: Text(
                      acc.name,
                      style: const TextStyle(
                        color: AppColors.textPrimary,
                        fontSize: 14,
                        fontWeight: FontWeight.w500,
                      ),
                    ),
                    subtitle: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          acc.isLocal
                              ? 'Archivos locales'
                              : acc.isM3u
                                  ? acc.m3uUrl
                                  : acc.isXtreamLocalPreset
                                      ? 'Acceso privado de red local'
                                      : acc.baseUrl,
                          style: TextStyle(
                            color: _settingsHint(context),
                            fontSize: 12,
                          ),
                          overflow: TextOverflow.ellipsis,
                        ),
                        const SizedBox(height: 3),
                        Text(
                          _accountExpiryText(acc),
                          style: TextStyle(
                            color: _isExpired(acc)
                                ? AppColors.error
                                : AppColors.textSecondary,
                            fontSize: 11.5,
                            fontWeight: FontWeight.w600,
                          ),
                          overflow: TextOverflow.ellipsis,
                        ),
                      ],
                    ),
                    trailing: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        if (isActive)
                          Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 8,
                              vertical: 3,
                            ),
                            decoration: BoxDecoration(
                              color: AppColors.accentBg,
                              borderRadius: BorderRadius.circular(6),
                            ),
                            child: const Text(
                              'Activa',
                              style: TextStyle(
                                color: AppColors.accent,
                                fontSize: 11,
                              ),
                            ),
                          )
                        else
                          SizedBox(
                            width: 76,
                            child: TvFocusButton(
                              label: 'Usar',
                              height: 34,
                              padding:
                                  const EdgeInsets.symmetric(horizontal: 10),
                              onPressed: () =>
                                  _switchAndOpenAccount(context, i, acc),
                            ),
                          ),
                        const SizedBox(width: 8),
                        _FocusIconAction(
                          icon: Icons.edit_outlined,
                          color: AppColors.accent,
                          onPressed: () =>
                              _showEditAccountDialog(context, i, acc),
                        ),
                        const SizedBox(width: 8),
                        _FocusIconAction(
                          icon: Icons.delete_outline,
                          color: AppColors.error,
                          onPressed: () => _confirmDelete(context, i, acc.name),
                        ),
                      ],
                    ),
                    contentPadding: const EdgeInsets.symmetric(
                      horizontal: 12,
                      vertical: 4,
                    ),
                  ),
                );
              }),
              const SizedBox(height: 8),
              SizedBox(
                width: double.infinity,
                child: TvFocusButton(
                  icon: Icons.manage_accounts_rounded,
                  label: 'Administrar perfiles',
                  height: 50,
                  onPressed: () => Navigator.of(context).pushAndRemoveUntil(
                    MaterialPageRoute(
                      builder: (_) => const AccountSelectionScreen(),
                    ),
                    (_) => false,
                  ),
                ),
              ),
              const SizedBox(height: 8),
              SizedBox(
                width: double.infinity,
                child: TvFocusButton(
                  icon: Icons.add,
                  label: 'Agregar cuenta',
                  height: 50,
                  onPressed: () => Navigator.pushReplacement(
                    context,
                    MaterialPageRoute(builder: (_) => const LoginScreen()),
                  ),
                ),
              ),
              const SizedBox(height: 24),
              _sectionHeader('Vista'),
              if (state.activeAccount != null &&
                  !state.activeAccount!.isLocal) ...[
                AnimatedBuilder(
                  animation: state,
                  builder: (context, _) {
                    final enabled = state.activeAccount?.channelsOnly ?? false;
                    return _card(
                      child: TvFocusableAction(
                        onPressed: () => _setChannelsOnly(context, !enabled),
                        builder: (context, focused) => AnimatedContainer(
                          duration: const Duration(milliseconds: 120),
                          decoration: BoxDecoration(
                            color: focused
                                ? AppColors.accentBg
                                : Colors.transparent,
                            borderRadius: BorderRadius.circular(12),
                            border: Border.all(
                              color: focused
                                  ? AppColors.accent
                                  : Colors.transparent,
                              width: focused ? 2 : 0,
                            ),
                          ),
                          child: ListTile(
                            leading: Icon(
                              Icons.live_tv_rounded,
                              color: enabled
                                  ? AppColors.accent
                                  : AppColors.textSecondary,
                            ),
                            title: const Text(
                              'Modo Solo canales',
                              style: TextStyle(
                                color: AppColors.textPrimary,
                                fontWeight: FontWeight.w700,
                              ),
                            ),
                            subtitle: const Text(
                              'Abre directamente la lista de canales y oculta las demas secciones.',
                              style: TextStyle(color: AppColors.textSecondary),
                            ),
                            trailing: IgnorePointer(
                              child: Switch(
                                value: enabled,
                                onChanged: (_) {},
                                activeThumbColor: AppColors.accent,
                              ),
                            ),
                          ),
                        ),
                      ),
                    );
                  },
                ),
                const SizedBox(height: 12),
              ],
              _card(
                child: Padding(
                  padding: const EdgeInsets.all(14),
                  child: AnimatedBuilder(
                    animation: state,
                    builder: (context, _) {
                      return Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          const Row(
                            children: [
                              Icon(
                                Icons.devices_rounded,
                                color: AppColors.textSecondary,
                                size: 20,
                              ),
                              SizedBox(width: 10),
                              Expanded(
                                child: Text(
                                  'Tipo de interfaz',
                                  style: TextStyle(
                                    color: AppColors.textPrimary,
                                    fontSize: 14,
                                    fontWeight: FontWeight.w700,
                                  ),
                                ),
                              ),
                            ],
                          ),
                          const SizedBox(height: 6),
                          Text(
                            'Cambia esto si el dispositivo se ve muy grande o muy pequeno.',
                            style: TextStyle(
                              color: _settingsHint(context),
                              fontSize: 12,
                            ),
                          ),
                          const SizedBox(height: 12),
                          Row(
                            children: [
                              Expanded(
                                child: _uiModeButton(
                                  context: context,
                                  mode: 'auto',
                                  icon: Icons.auto_awesome_rounded,
                                  label: 'Auto',
                                ),
                              ),
                              const SizedBox(width: 8),
                              Expanded(
                                child: _uiModeButton(
                                  context: context,
                                  mode: 'tv',
                                  icon: Icons.tv_rounded,
                                  label: 'TV',
                                ),
                              ),
                              const SizedBox(width: 8),
                              Expanded(
                                child: _uiModeButton(
                                  context: context,
                                  mode: 'mobile',
                                  icon: Icons.smartphone_rounded,
                                  label: 'Celular',
                                ),
                              ),
                            ],
                          ),
                        ],
                      );
                    },
                  ),
                ),
              ),
              const SizedBox(height: 24),
              _sectionHeader('Reproduccion'),
              _card(child: _AdvancedPlaybackSection()),
              const SizedBox(height: 24),
              _sectionHeader('Cache y datos'),
              _card(
                child: Column(
                  children: [
                    _AutoMaintenanceTile(state: state),
                    const Divider(height: 1, color: AppColors.border),
                    _settingTile(
                      icon: Icons.cached,
                      title: 'Limpiar cache temporal',
                      subtitle:
                          'Borra imagenes temporales sin eliminar catalogos',
                      trailing: SizedBox(
                        width: 112,
                        child: TvFocusButton(
                          label: 'Limpiar',
                          height: 38,
                          accentColor: AppColors.warning,
                          padding: const EdgeInsets.symmetric(horizontal: 10),
                          onPressed: () async {
                            try {
                              final result =
                                  await AppCacheService.clearAppCache();
                              await state.markCacheCleaned();
                              if (!context.mounted) return;

                              final failureNote = result.failedEntries > 0
                                  ? ' Algunos archivos estaban en uso.'
                                  : '';

                              ScaffoldMessenger.of(context).showSnackBar(
                                SnackBar(
                                  content: Text(
                                    'Cache limpiado: ${result.freedLabel} en ${result.deletedFiles} archivos.$failureNote',
                                  ),
                                ),
                              );
                            } catch (_) {
                              if (!context.mounted) return;
                              ScaffoldMessenger.of(context).showSnackBar(
                                const SnackBar(
                                  content: Text(
                                    'No se pudo limpiar el cache de la app',
                                  ),
                                ),
                              );
                            }
                          },
                        ),
                      ),
                    ),
                    const Divider(height: 1, color: AppColors.border),
                    _settingTile(
                      icon: Icons.history,
                      title: 'Limpiar historial',
                      subtitle: 'Elimina todo el historial de reproduccion',
                      trailing: SizedBox(
                        width: 104,
                        child: TvFocusButton(
                          label: 'Borrar',
                          height: 38,
                          accentColor: AppColors.error,
                          padding: const EdgeInsets.symmetric(horizontal: 10),
                          onPressed: () => _confirmClearHistory(context),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 24),
              _sectionHeader('Acerca de'),
              _card(
                child: const Column(
                  children: [
                    _AppVersionTile(),
                    Padding(
                        padding: EdgeInsets.all(12), child: PlayUpdateButton()),
                  ],
                ),
              ),
              const SizedBox(height: 32),
            ],
          ),
        )),
      ),
    ));
  }

  Widget _sectionHeader(String title) => Builder(
      builder: (context) => MobileUi.isActive(context)
          ? MobileSectionHeader(title: title)
          : Padding(
              padding: const EdgeInsets.only(bottom: 10),
              child: Text(
                title.toUpperCase(),
                style: TextStyle(
                  color: _settingsHint(context),
                  fontSize: 11,
                  fontWeight: FontWeight.w600,
                  letterSpacing: 1.2,
                ),
              ),
            ));

  Widget _card({required Widget child}) => Builder(
      builder: (context) => MobileUi.isActive(context)
          ? Padding(
              padding: const EdgeInsets.only(bottom: 10),
              child: MobileSurface(padding: EdgeInsets.zero, child: child),
            )
          : Container(
              margin: const EdgeInsets.only(bottom: 8),
              decoration: BoxDecoration(
                color: AppColors.card,
                borderRadius: BorderRadius.circular(14),
                border: Border.all(color: AppColors.border, width: 0.5),
              ),
              child: child,
            ));

  Widget _uiModeButton({
    required BuildContext context,
    required String mode,
    required IconData icon,
    required String label,
  }) {
    final selected = state.uiMode == mode;
    final color = selected ? AppColors.accent : AppColors.textSecondary;
    return Focus(
      child: Builder(
        builder: (context) {
          final focused = Focus.of(context).hasFocus;
          return InkWell(
            borderRadius: BorderRadius.circular(8),
            onTap: () async {
              await state.setUiMode(mode);
              if (!context.mounted) return;
              ScaffoldMessenger.of(context)
                ..hideCurrentSnackBar()
                ..showSnackBar(
                  SnackBar(content: Text('Vista cambiada a $label')),
                );
            },
            child: AnimatedContainer(
              duration: const Duration(milliseconds: 140),
              height: 46,
              decoration: BoxDecoration(
                color: selected
                    ? AppColors.accentBg
                    : AppColors.surface.withValues(alpha: 0.78),
                borderRadius: BorderRadius.circular(8),
                border: Border.all(
                  color: focused
                      ? AppColors.textPrimary
                      : selected
                          ? AppColors.accent
                          : AppColors.border,
                  width: focused ? 1.4 : 1,
                ),
              ),
              child: Row(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  Icon(icon, color: color, size: 18),
                  const SizedBox(width: 6),
                  Flexible(
                    child: Text(
                      label,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        color: selected
                            ? AppColors.textPrimary
                            : AppColors.textSecondary,
                        fontSize: 12.5,
                        fontWeight:
                            selected ? FontWeight.w800 : FontWeight.w600,
                      ),
                    ),
                  ),
                ],
              ),
            ),
          );
        },
      ),
    );
  }

  String _accountExpiryText(Account acc) {
    final expiry = acc.expiresAt;
    if (expiry == null) return 'Caduca: sin fecha reportada';

    String two(int n) => n.toString().padLeft(2, '0');
    final label =
        '${two(expiry.day)}/${two(expiry.month)}/${expiry.year} ${two(expiry.hour)}:${two(expiry.minute)}';
    if (_isExpired(acc)) return 'Caduca: $label (vencida)';
    return 'Caduca: $label';
  }

  bool _isExpired(Account acc) {
    final expiry = acc.expiresAt;
    return expiry != null && expiry.isBefore(DateTime.now());
  }

  Widget _settingTile({
    required IconData icon,
    required String title,
    String? subtitle,
    Widget? trailing,
  }) {
    return Builder(
        builder: (context) => Padding(
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
              child: Row(
                children: [
                  Container(
                    width: 36,
                    height: 36,
                    decoration: BoxDecoration(
                      color: AppColors.surface,
                      borderRadius: BorderRadius.circular(8),
                    ),
                    child: Icon(icon, color: AppColors.textSecondary, size: 18),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          title,
                          style: const TextStyle(
                            color: AppColors.textPrimary,
                            fontSize: 14,
                            fontWeight: FontWeight.w500,
                          ),
                        ),
                        if (subtitle != null)
                          Text(
                            subtitle,
                            style: TextStyle(
                              color: _settingsHint(context),
                              fontSize: 12,
                              height: 1.4,
                            ),
                          ),
                      ],
                    ),
                  ),
                  if (trailing != null) trailing,
                ],
              ),
            ));
  }

  Future<void> _showEditAccountDialog(
    BuildContext context,
    int index,
    Account account,
  ) async {
    final updated = await editAccountProfile(context, state, account: account);

    if (updated == null || !context.mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text('Cuenta actualizada: ${updated.name}')),
    );
  }

  void _confirmDelete(BuildContext context, int index, String name) {
    showDialog(
      context: context,
      builder: (_) => AlertDialog(
        backgroundColor: AppColors.card,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
        title: const Text(
          'Eliminar cuenta',
          style: TextStyle(color: AppColors.textPrimary),
        ),
        content: Text(
          'Eliminar "$name"?',
          style: const TextStyle(color: AppColors.textSecondary),
        ),
        actions: [
          SizedBox(
            width: 110,
            child: TvFocusButton(
              label: 'Cancelar',
              height: 40,
              onPressed: () => Navigator.pop(context),
            ),
          ),
          SizedBox(
            width: 110,
            child: TvFocusButton(
              label: 'Eliminar',
              height: 40,
              accentColor: AppColors.error,
              filled: true,
              onPressed: () async {
                final wasActive =
                    state.activeAccountKey == state.accounts[index].accountKey;
                await state.removeAccount(index);
                if (!context.mounted) return;
                Navigator.pop(context);
                if (!wasActive) return;
                Navigator.of(context).pushAndRemoveUntil(
                  MaterialPageRoute(
                    builder: (_) => state.accounts.isEmpty
                        ? const LoginScreen()
                        : const AccountSelectionScreen(),
                  ),
                  (_) => false,
                );
              },
            ),
          ),
        ],
      ),
    );
  }

  void _confirmClearHistory(BuildContext context) {
    showDialog(
      context: context,
      builder: (_) => AlertDialog(
        backgroundColor: AppColors.card,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
        title: const Text(
          'Limpiar historial',
          style: TextStyle(color: AppColors.textPrimary),
        ),
        content: const Text(
          'Se borrara todo el historial de reproduccion.',
          style: TextStyle(color: AppColors.textSecondary),
        ),
        actions: [
          SizedBox(
            width: 110,
            child: TvFocusButton(
              label: 'Cancelar',
              height: 40,
              onPressed: () => Navigator.pop(context),
            ),
          ),
          SizedBox(
            width: 110,
            child: TvFocusButton(
              label: 'Limpiar',
              height: 40,
              accentColor: AppColors.error,
              filled: true,
              onPressed: () async {
                await NativeContinueWatchingService.clearNativeHistory();
                await state.clearHistory();
                if (!context.mounted) return;
                Navigator.pop(context);
              },
            ),
          ),
        ],
      ),
    );
  }
}

/// Envuelve una lista scrolleable con un difuminado en los bordes que solo
/// aparece cuando de verdad hay contenido oculto arriba o abajo. Antes el
/// difuminado se mostraba siempre, lo que en la parte superior terminaba
/// tapando el titulo de la primera tarjeta (ej. el nombre de la cuenta)
/// incluso estando ya al inicio del scroll, dando la falsa impresion de que
/// el texto seguia cortado.
class _ScrollEdgeFadeList extends StatefulWidget {
  final Widget child;

  const _ScrollEdgeFadeList({required this.child});

  @override
  State<_ScrollEdgeFadeList> createState() => _ScrollEdgeFadeListState();
}

class _ScrollEdgeFadeListState extends State<_ScrollEdgeFadeList> {
  bool _canScrollUp = false;
  bool _canScrollDown = false;

  bool _handleMetrics(ScrollMetrics metrics) {
    final canUp = metrics.pixels > metrics.minScrollExtent + 1;
    final canDown = metrics.pixels < metrics.maxScrollExtent - 1;
    if (canUp != _canScrollUp || canDown != _canScrollDown) {
      setState(() {
        _canScrollUp = canUp;
        _canScrollDown = canDown;
      });
    }
    return false;
  }

  @override
  Widget build(BuildContext context) {
    return Stack(
      children: [
        NotificationListener<ScrollMetricsNotification>(
          onNotification: (n) => _handleMetrics(n.metrics),
          child: NotificationListener<ScrollNotification>(
            onNotification: (n) => _handleMetrics(n.metrics),
            child: widget.child,
          ),
        ),
        if (_canScrollUp) _edgeFadeOverlay(alignment: Alignment.topCenter),
        if (_canScrollDown) _edgeFadeOverlay(alignment: Alignment.bottomCenter),
      ],
    );
  }
}

Widget _edgeFadeOverlay({required Alignment alignment}) {
  final isTop = alignment == Alignment.topCenter;
  return Positioned(
    left: 0,
    right: 0,
    top: isTop ? 0 : null,
    bottom: isTop ? null : 0,
    height: 18,
    child: IgnorePointer(
      child: Container(
        decoration: BoxDecoration(
          gradient: LinearGradient(
            begin: isTop ? Alignment.topCenter : Alignment.bottomCenter,
            end: isTop ? Alignment.bottomCenter : Alignment.topCenter,
            colors: [
              AppColors.bg.withValues(alpha: 0.85),
              AppColors.bg.withValues(alpha: 0.0),
            ],
          ),
        ),
      ),
    ),
  );
}

class _AutoMaintenanceTile extends StatelessWidget {
  final AppState state;

  const _AutoMaintenanceTile({required this.state});

  static const _options = [30, 60, 320, 12 * 60, 24 * 60, 48 * 60];

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: state,
      builder: (context, _) {
        return Padding(
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
          child: Row(
            children: [
              Container(
                width: 36,
                height: 36,
                decoration: BoxDecoration(
                  color: AppColors.surface,
                  borderRadius: BorderRadius.circular(8),
                ),
                child: const Icon(
                  Icons.schedule_rounded,
                  color: AppColors.textSecondary,
                  size: 18,
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Text(
                      'Mantenimiento automatico',
                      style: TextStyle(
                        color: AppColors.textPrimary,
                        fontSize: 14,
                        fontWeight: FontWeight.w500,
                      ),
                    ),
                    Text(
                      'Recarga contenido y limpia cache cada ${state.autoRefreshLabel}',
                      style: TextStyle(
                        color: _settingsHint(context),
                        fontSize: 12,
                        height: 1.4,
                      ),
                    ),
                  ],
                ),
              ),
              SizedBox(
                width: 96,
                child: TvFocusButton(
                  label: state.autoRefreshLabel,
                  height: 38,
                  padding: const EdgeInsets.symmetric(horizontal: 10),
                  onPressed: () => _showOptions(context),
                ),
              ),
            ],
          ),
        );
      },
    );
  }

  void _showOptions(BuildContext context) {
    showModalBottomSheet<void>(
      context: context,
      backgroundColor: AppColors.card,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(18)),
      ),
      builder: (sheetContext) {
        return SafeArea(
          child: FocusTraversalGroup(
            child: Padding(
              padding: const EdgeInsets.fromLTRB(16, 14, 16, 20),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Text(
                    'Recarga automatica',
                    style: TextStyle(
                      color: AppColors.textPrimary,
                      fontSize: 16,
                      fontWeight: FontWeight.w800,
                    ),
                  ),
                  const SizedBox(height: 12),
                  for (final minutes in _options)
                    Padding(
                      padding: const EdgeInsets.only(bottom: 8),
                      child: TvFocusButton(
                        autofocus: minutes == state.autoRefreshMinutes,
                        icon: minutes == state.autoRefreshMinutes
                            ? Icons.check_circle_rounded
                            : Icons.schedule_rounded,
                        label: 'Cada ${_labelForMinutes(minutes)}',
                        height: 44,
                        filled: minutes == state.autoRefreshMinutes,
                        onPressed: () async {
                          await state.setAutoRefreshMinutes(minutes);
                          if (sheetContext.mounted) {
                            Navigator.pop(sheetContext);
                          }
                        },
                      ),
                    ),
                ],
              ),
            ),
          ),
        );
      },
    );
  }

  String _labelForMinutes(int minutes) {
    if (minutes < 60) return '$minutes min';
    if (minutes % 60 != 0) return '$minutes min';
    final hours = minutes ~/ 60;
    return '$hours h';
  }
}

// Ambos ajustes ya son automaticos por defecto (decodificador "Automatico"
// y buffer "Baja latencia"). Se ocultan detras de un desplegable colapsado
// para no confundir al usuario comun; solo quien necesite diagnosticar un
// canal especifico los abre.
class _AdvancedPlaybackSection extends StatefulWidget {
  @override
  State<_AdvancedPlaybackSection> createState() =>
      _AdvancedPlaybackSectionState();
}

class _AdvancedPlaybackSectionState extends State<_AdvancedPlaybackSection> {
  bool _expanded = false;

  @override
  Widget build(BuildContext context) {
    return Column(
      children: [
        TvFocusableAction(
          onPressed: () => setState(() => _expanded = !_expanded),
          builder: (context, focused) => AnimatedContainer(
            duration: const Duration(milliseconds: 140),
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
            color: focused ? AppColors.accentBg : Colors.transparent,
            child: Row(
              children: [
                Container(
                  width: 36,
                  height: 36,
                  decoration: BoxDecoration(
                    color: AppColors.surface,
                    borderRadius: BorderRadius.circular(8),
                  ),
                  child: const Icon(
                    Icons.tune_rounded,
                    color: AppColors.textSecondary,
                    size: 18,
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        'Avanzado (automatico)',
                        style: TextStyle(
                          color: AppColors.textPrimary,
                          fontSize: 14,
                          fontWeight: FontWeight.w500,
                        ),
                      ),
                      Text(
                        'Ya optimizado solo. Abre esto unicamente para '
                        'diagnosticar un canal puntual.',
                        style: TextStyle(
                          color: _settingsHint(context),
                          fontSize: 12,
                          height: 1.4,
                        ),
                      ),
                    ],
                  ),
                ),
                Icon(
                  _expanded
                      ? Icons.expand_less_rounded
                      : Icons.expand_more_rounded,
                  color: _settingsHint(context),
                ),
              ],
            ),
          ),
        ),
        if (_expanded) ...[
          const Divider(height: 1, color: AppColors.border),
          _DecoderSettingsTile(),
          const Divider(height: 1, color: AppColors.border),
          _LiveFormatSettingsTile(),
          const Divider(height: 1, color: AppColors.border),
          _LiveBufferSettingsTile(),
        ],
      ],
    );
  }
}

class _DecoderSettingsTile extends StatefulWidget {
  @override
  State<_DecoderSettingsTile> createState() => _DecoderSettingsTileState();
}

class _DecoderSettingsTileState extends State<_DecoderSettingsTile> {
  String _mode = 'auto';

  @override
  void initState() {
    super.initState();
    PlayerManager.instance.getDecoderMode().then((value) {
      if (mounted) setState(() => _mode = value);
    });
  }

  String get _label => switch (_mode) {
        'hardware' => 'Hardware',
        'software' => 'Software',
        _ => 'Automático · Perfil TV en vivo',
      };

  Future<void> _showOptions() async {
    final selected = await showModalBottomSheet<String>(
      context: context,
      backgroundColor: AppColors.card,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(18)),
      ),
      builder: (sheetContext) => SafeArea(
        child: FocusTraversalGroup(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(16, 14, 16, 20),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Text(
                  'Decodificador de video',
                  style: TextStyle(
                    color: AppColors.textPrimary,
                    fontSize: 16,
                    fontWeight: FontWeight.w800,
                  ),
                ),
                const SizedBox(height: 8),
                Text(
                  'Se aplicará al abrir el siguiente canal, película o episodio.',
                  style: TextStyle(color: _settingsHint(context), fontSize: 12),
                ),
                const SizedBox(height: 14),
                _option(
                  sheetContext,
                  'auto',
                  'Automático · Perfil TV en vivo',
                  Icons.auto_awesome_rounded,
                ),
                const SizedBox(height: 8),
                _option(
                  sheetContext,
                  'hardware',
                  'Hardware',
                  Icons.memory_rounded,
                ),
                const SizedBox(height: 8),
                _option(
                  sheetContext,
                  'software',
                  'Software',
                  Icons.developer_board_rounded,
                ),
              ],
            ),
          ),
        ),
      ),
    );
    if (selected == null || selected == _mode) return;
    await PlayerManager.instance.setDecoderMode(selected);
    if (!mounted) return;
    setState(() => _mode = selected);
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(
        SnackBar(content: Text('Decodificador cambiado a $_label')),
      );
  }

  Widget _option(
    BuildContext sheetContext,
    String value,
    String label,
    IconData icon,
  ) {
    final selected = _mode == value;
    return TvFocusButton(
      autofocus: selected,
      icon: selected ? Icons.check_circle_rounded : icon,
      label: label,
      height: 46,
      filled: selected,
      onPressed: () => Navigator.pop(sheetContext, value),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
      child: Row(
        children: [
          Container(
            width: 36,
            height: 36,
            decoration: BoxDecoration(
              color: AppColors.surface,
              borderRadius: BorderRadius.circular(8),
            ),
            child: const Icon(
              Icons.memory_rounded,
              color: AppColors.textSecondary,
              size: 18,
            ),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'Decodificador de video',
                  style: TextStyle(
                    color: AppColors.textPrimary,
                    fontSize: 14,
                    fontWeight: FontWeight.w500,
                  ),
                ),
                Text(
                  'Auto usa un perfil optimizado en TV en vivo y hardware en cine/series.',
                  style: TextStyle(
                    color: _settingsHint(context),
                    fontSize: 12,
                    height: 1.4,
                  ),
                ),
              ],
            ),
          ),
          SizedBox(
            width: 132,
            child: TvFocusButton(
              label: _label,
              height: 40,
              onPressed: _showOptions,
            ),
          ),
        ],
      ),
    );
  }
}

class _LiveFormatSettingsTile extends StatefulWidget {
  @override
  State<_LiveFormatSettingsTile> createState() =>
      _LiveFormatSettingsTileState();
}

class _LiveFormatSettingsTileState extends State<_LiveFormatSettingsTile> {
  String _format = 'auto';

  @override
  void initState() {
    super.initState();
    PlayerManager.instance.getLiveStreamFormat().then((value) {
      if (mounted) setState(() => _format = value);
    });
  }

  String get _label => switch (_format) {
        'ts' => 'TS',
        'hls' => 'HLS',
        _ => 'Automatico',
      };

  String get _subtitle => switch (_format) {
        'ts' => 'Fuerza TS para menor latencia.',
        'hls' => 'Fuerza HLS para servidores que no entregan TS.',
        _ => 'Prueba TS primero y usa HLS solo como respaldo.',
      };

  Future<void> _showOptions() async {
    final selected = await showModalBottomSheet<String>(
      context: context,
      backgroundColor: AppColors.card,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(18)),
      ),
      builder: (sheetContext) => SafeArea(
        child: FocusTraversalGroup(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(16, 14, 16, 20),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Text(
                  'Formato de TV en vivo',
                  style: TextStyle(
                    color: AppColors.textPrimary,
                    fontSize: 16,
                    fontWeight: FontWeight.w800,
                  ),
                ),
                const SizedBox(height: 8),
                Text(
                  'Se aplica al abrir el siguiente canal.',
                  style: TextStyle(color: _settingsHint(context), fontSize: 12),
                ),
                const SizedBox(height: 14),
                _option(
                  sheetContext,
                  'auto',
                  'Automatico (TS con respaldo HLS)',
                  Icons.auto_awesome_rounded,
                ),
                const SizedBox(height: 8),
                _option(
                  sheetContext,
                  'ts',
                  'TS',
                  Icons.bolt_rounded,
                ),
                const SizedBox(height: 8),
                _option(
                  sheetContext,
                  'hls',
                  'HLS',
                  Icons.segment_rounded,
                ),
              ],
            ),
          ),
        ),
      ),
    );
    if (selected == null || selected == _format) return;
    await PlayerManager.instance.setLiveStreamFormat(selected);
    if (!mounted) return;
    setState(() => _format = selected);
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(
        SnackBar(content: Text('Formato live cambiado a $_label')),
      );
  }

  Widget _option(
    BuildContext sheetContext,
    String value,
    String label,
    IconData icon,
  ) {
    final selected = _format == value;
    return TvFocusButton(
      autofocus: selected,
      icon: selected ? Icons.check_circle_rounded : icon,
      label: label,
      height: 46,
      filled: selected,
      onPressed: () => Navigator.pop(sheetContext, value),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
      child: Row(
        children: [
          Container(
            width: 36,
            height: 36,
            decoration: BoxDecoration(
              color: AppColors.surface,
              borderRadius: BorderRadius.circular(8),
            ),
            child: const Icon(
              Icons.swap_horiz_rounded,
              color: AppColors.textSecondary,
              size: 18,
            ),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Text(
                  'Formato de TV en vivo',
                  style: TextStyle(
                    color: AppColors.textPrimary,
                    fontSize: 14,
                    fontWeight: FontWeight.w500,
                  ),
                ),
                Text(
                  _subtitle,
                  style: TextStyle(
                    color: _settingsHint(context),
                    fontSize: 12,
                    height: 1.4,
                  ),
                ),
              ],
            ),
          ),
          SizedBox(
            width: 132,
            child: TvFocusButton(
              label: _label,
              height: 40,
              onPressed: _showOptions,
            ),
          ),
        ],
      ),
    );
  }
}

class _LiveBufferSettingsTile extends StatefulWidget {
  @override
  State<_LiveBufferSettingsTile> createState() =>
      _LiveBufferSettingsTileState();
}

class _LiveBufferSettingsTileState extends State<_LiveBufferSettingsTile> {
  String _mode = 'low_latency';

  @override
  void initState() {
    super.initState();
    PlayerManager.instance.getLiveBufferMode().then((value) {
      if (mounted) setState(() => _mode = value);
    });
  }

  String get _label => switch (_mode) {
        'low_latency' => 'Pequeño · menor demora',
        'stable' => 'Grande · más margen',
        _ => 'Mediano · equilibrado',
      };

  String get _subtitle => switch (_mode) {
        'low_latency' =>
          'Menos retraso live; puede rebufferizar si el canal es inestable.',
        'stable' =>
          'Más buffer para canales pesados; puede sumar unos segundos.',
        _ => 'Más margen de buffer sin priorizar tanto el retraso.',
      };

  Future<void> _showOptions() async {
    final selected = await showModalBottomSheet<String>(
      context: context,
      backgroundColor: AppColors.card,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(18)),
      ),
      builder: (sheetContext) => SafeArea(
        child: FocusTraversalGroup(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(16, 14, 16, 20),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Text(
                  'Tamaño de buffer live',
                  style: TextStyle(
                    color: AppColors.textPrimary,
                    fontSize: 16,
                    fontWeight: FontWeight.w800,
                  ),
                ),
                const SizedBox(height: 8),
                Text(
                  'Se aplica al abrir el siguiente canal.',
                  style: TextStyle(color: _settingsHint(context), fontSize: 12),
                ),
                const SizedBox(height: 14),
                _option(
                  sheetContext,
                  'low_latency',
                  'Pequeño · menor demora',
                  Icons.flash_on_rounded,
                ),
                const SizedBox(height: 8),
                _option(
                  sheetContext,
                  'balanced',
                  'Mediano · equilibrado',
                  Icons.tune_rounded,
                ),
                const SizedBox(height: 8),
                _option(
                  sheetContext,
                  'stable',
                  'Grande · más margen',
                  Icons.shield_rounded,
                ),
              ],
            ),
          ),
        ),
      ),
    );
    if (selected == null || selected == _mode) return;
    await PlayerManager.instance.setLiveBufferMode(selected);
    if (!mounted) return;
    setState(() => _mode = selected);
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(
        SnackBar(content: Text('Buffer live cambiado a $_label')),
      );
  }

  Widget _option(
    BuildContext sheetContext,
    String value,
    String label,
    IconData icon,
  ) {
    final selected = _mode == value;
    return TvFocusButton(
      autofocus: selected,
      icon: selected ? Icons.check_circle_rounded : icon,
      label: label,
      height: 46,
      filled: selected,
      onPressed: () => Navigator.pop(sheetContext, value),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
      child: Row(
        children: [
          Container(
            width: 36,
            height: 36,
            decoration: BoxDecoration(
              color: AppColors.surface,
              borderRadius: BorderRadius.circular(8),
            ),
            child: const Icon(
              Icons.speed_rounded,
              color: AppColors.textSecondary,
              size: 18,
            ),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Text(
                  'Tamaño de buffer live',
                  style: TextStyle(
                    color: AppColors.textPrimary,
                    fontSize: 14,
                    fontWeight: FontWeight.w500,
                  ),
                ),
                Text(
                  _subtitle,
                  style: TextStyle(
                    color: _settingsHint(context),
                    fontSize: 12,
                    height: 1.4,
                  ),
                ),
              ],
            ),
          ),
          SizedBox(
            width: 132,
            child: TvFocusButton(
              label: _label,
              height: 40,
              onPressed: _showOptions,
            ),
          ),
        ],
      ),
    );
  }
}

class _FocusIconAction extends StatelessWidget {
  final IconData icon;
  final Color color;
  final VoidCallback onPressed;

  const _FocusIconAction({
    required this.icon,
    required this.color,
    required this.onPressed,
  });

  @override
  Widget build(BuildContext context) {
    return TvFocusableAction(
      onPressed: onPressed,
      ensureVisible: true,
      builder: (context, focused) => AnimatedContainer(
        duration: const Duration(milliseconds: 140),
        width: 38,
        height: 38,
        decoration: BoxDecoration(
          color: focused ? AppColors.accentBg : Colors.transparent,
          borderRadius: BorderRadius.circular(10),
          border: Border.all(
            color: focused ? Colors.white : color.withValues(alpha: 0.55),
            width: focused ? 2.4 : 0.8,
          ),
          boxShadow: focused
              ? [
                  BoxShadow(
                    color: Colors.white.withValues(alpha: 0.28),
                    blurRadius: 16,
                    spreadRadius: 2,
                  ),
                ]
              : null,
        ),
        child: Icon(icon, color: color, size: 19),
      ),
    );
  }
}

class _AppVersionTile extends StatefulWidget {
  const _AppVersionTile();

  @override
  State<_AppVersionTile> createState() => _AppVersionTileState();
}

class _AppVersionTileState extends State<_AppVersionTile> {
  String _subtitle = 'Cargando version...';

  @override
  void initState() {
    super.initState();
    PackageInfo.fromPlatform().then((info) {
      if (!mounted) return;
      setState(() {
        _subtitle = 'Versión ${info.version} (${info.buildNumber})';
      });
    }).catchError((_) {
      if (!mounted) return;
      setState(() => _subtitle = 'Versión no disponible');
    });
  }

  @override
  Widget build(BuildContext context) {
    return _InfoTile(
      icon: Icons.live_tv,
      title: 'NEXO',
      subtitle: _subtitle,
    );
  }
}

class _InfoTile extends StatelessWidget {
  final IconData icon;
  final String title;
  final String subtitle;

  const _InfoTile({
    required this.icon,
    required this.title,
    required this.subtitle,
  });

  Widget _content(BuildContext context, bool focused) {
    return AnimatedContainer(
      duration: const Duration(milliseconds: 120),
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
      color: focused ? AppColors.accentBg : Colors.transparent,
      child: Row(
        children: [
          Container(
            width: 36,
            height: 36,
            decoration: BoxDecoration(
              color: AppColors.surface,
              borderRadius: BorderRadius.circular(8),
            ),
            child: Icon(icon, color: AppColors.textSecondary, size: 18),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  title,
                  style: const TextStyle(
                    color: AppColors.textPrimary,
                    fontSize: 14,
                    fontWeight: FontWeight.w500,
                  ),
                ),
                Text(
                  subtitle,
                  style: TextStyle(
                    color: _settingsHint(context),
                    fontSize: 12,
                    height: 1.4,
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    // Puramente informativo (sin accion), pero se hace enfocable igual: sin
    // un objetivo intermedio aqui, la navegacion direccional con D-pad se
    // quedaba atascada en el ultimo boton de "Cache y datos" y no llegaba al
    // registro de errores mas abajo en pantallas largas.
    if (!DeviceMode.isTv(context)) return _content(context, false);
    return TvFocusableAction(
      onPressed: () {},
      builder: (context, focused) => _content(context, focused),
    );
  }
}
