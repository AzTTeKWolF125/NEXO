import 'dart:async';

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import '../config/app_build_config.dart';
import '../config/device_mode.dart';
import '../models/models.dart';
import '../services/api_service.dart';
import '../services/app_cache_service.dart';
import '../services/content_refresh_service.dart';
import '../services/m3u_service.dart';
import '../services/native_continue_watching_service.dart';
import '../services/offline_download_service.dart';
import '../services/provider_endpoint_service.dart';
import '../services/xtream_login_service.dart';
import '../state/app_state.dart';
import '../theme/app_theme.dart';
import '../widgets/tv_controls.dart';
import '../widgets/account_profile.dart';
import '../widgets/mobile_chrome.dart';
import 'account_selection_screen.dart';
import 'channels_only_screen.dart';
import 'dashboard_screen.dart';
import 'demo_mode_screen.dart';
import 'home_screen.dart';
import 'local_files_screen.dart';

class LoginScreen extends StatefulWidget {
  const LoginScreen({super.key});

  @override
  State<LoginScreen> createState() => _LoginScreenState();
}

class _LoginScreenState extends State<LoginScreen> {
  final _nameCtrl = TextEditingController(text: 'Mi Cuenta');
  final _urlCtrl = TextEditingController();
  final _userCtrl = TextEditingController();
  final _passCtrl = TextEditingController();
  final _nameFocus = FocusNode(debugLabel: 'login_name_tv');
  final _urlFocus = FocusNode(debugLabel: 'login_url_tv');
  final _userFocus = FocusNode(debugLabel: 'login_user_tv');
  final _passFocus = FocusNode(debugLabel: 'login_pass_tv');
  final _passVisibilityFocus = FocusNode(
    debugLabel: 'login_pass_visibility_tv',
  );

  bool _loading = false;
  bool _maintenanceBusy = false;
  bool _obscurePass = true;
  bool _channelsOnly = false;
  String _loginType = 'xtream';
  bool _choosingLoginType = true;
  bool get _showXtreamLocal => AppBuildConfig.allowsXtreamLocal;
  bool get _isPrivateXtream => _loginType == 'xtream_local';
  bool get _needsXtreamUrl =>
      !_isPrivateXtream || !ProviderEndpointService.isConfigured;

  @override
  void dispose() {
    _nameFocus.dispose();
    _urlFocus.dispose();
    _userFocus.dispose();
    _passFocus.dispose();
    _passVisibilityFocus.dispose();
    _nameCtrl.dispose();
    _urlCtrl.dispose();
    _userCtrl.dispose();
    _passCtrl.dispose();
    super.dispose();
  }

  Future<void> _login() async {
    if (_loginType == 'm3u') {
      await _loginM3u();
      return;
    }
    if (_loginType == 'local') {
      await _loginLocal();
      return;
    }

    final typedUrl = _urlCtrl.text.trim();
    final user = _userCtrl.text.trim();
    final pass = _passCtrl.text.trim();
    final privateXtream = _isPrivateXtream;
    final needsXtreamUrl = _needsXtreamUrl;
    final name =
        _nameCtrl.text.trim().isEmpty ? 'Mi Cuenta' : _nameCtrl.text.trim();

    if (user.isEmpty || pass.isEmpty) {
      _snack('Completa usuario y contraseña');
      return;
    }

    if (needsXtreamUrl && typedUrl.isEmpty) {
      _snack(privateXtream
          ? 'Ingresa la URL del servidor privado'
          : 'Ingresa la URL del servidor Xtream');
      return;
    }

    setState(() => _loading = true);

    List<String> candidates;
    try {
      candidates = privateXtream
          ? await ProviderEndpointService.resolve(enteredUrl: typedUrl)
          : <String>[
              XtreamLoginService.normalizeBaseUrl(typedUrl),
            ].where((value) => value.isNotEmpty).toList(growable: false);
    } catch (_) {
      candidates = const [];
    }

    if (!mounted) return;
    if (candidates.isEmpty) {
      setState(() => _loading = false);
      _snack(
        !needsXtreamUrl
            ? 'Servidor privado no disponible'
            : privateXtream
                ? 'Ingresa una URL válida del servidor privado'
                : 'Ingresa URL del servidor Xtream',
      );
      return;
    }

    Account? account;
    Map<String, dynamic>? info;

    for (final baseUrl in candidates) {
      final candidate = Account(
        name: name,
        baseUrl: baseUrl,
        username: user,
        password: pass,
        accountType: privateXtream ? 'xtream_managed' : 'xtream',
        channelsOnly: _channelsOnly,
      );
      // Generic Xtream profiles can still be saved to retry offline. Private
      // access requires explicit authorization from the selected endpoint.
      if (!privateXtream) account ??= candidate;
      final api = ApiService(candidate);
      final response = await api.getUserInfo();
      if (!mounted) return;
      if (response != null &&
          (!privateXtream || XtreamLoginService.isAuthorized(response))) {
        account = candidate;
        info = response;
        break;
      }
    }

    if (!mounted) return;
    setState(() => _loading = false);

    if (account != null) {
      final enrichedAccount =
          info == null ? account : account.withUserInfo(info);
      final state = context.read<AppState>();
      final isNewAccount = !state.accounts.any(
        (candidate) => candidate.accountKey == enrichedAccount.accountKey,
      );
      await state.addAccount(enrichedAccount);

      if (!mounted) return;
      _openHome(enrichedAccount, state);
      if (isNewAccount) {
        unawaited(
          ContentRefreshService.refreshAll(
            account: enrichedAccount,
            state: state,
          ).then<void>((_) {}, onError: (_, __) {}),
        );
      }
    } else {
      _snack('Credenciales inválidas o servidor no disponible');
    }
  }

  Future<void> _loginM3u() async {
    final url = _urlCtrl.text.trim();
    final name =
        _nameCtrl.text.trim().isEmpty ? 'Lista M3U' : _nameCtrl.text.trim();

    if (url.isEmpty) {
      _snack('Ingresa la URL M3U');
      return;
    }
    if (!url.startsWith('http://') && !url.startsWith('https://')) {
      _snack('La lista M3U debe iniciar con http:// o https://');
      return;
    }

    setState(() => _loading = true);
    final parsed = await M3uService.parsePlaylist(url);
    if (!mounted) return;
    setState(() => _loading = false);

    final streams = parsed['streams'] ?? const [];
    if (streams.isEmpty) {
      _snack('No se encontraron canales en la lista M3U');
      return;
    }

    final account = Account(
      name: name,
      baseUrl: url,
      username: 'm3u_${DateTime.now().millisecondsSinceEpoch}',
      password: '',
      accountType: 'm3u',
      m3uUrl: url,
      channelsOnly: _channelsOnly,
    );

    final state = context.read<AppState>();
    await state.addAccount(account);
    state.setAccountCache(
      account,
      'live_cats',
      parsed['categories'] ?? [],
      scheduleSave: false,
    );
    state.setAccountCache(
      account,
      'live_streams',
      streams,
      scheduleSave: false,
    );
    state.setAccountCache(account, 'vod_cats', const [], scheduleSave: false);
    state.setAccountCache(
      account,
      'vod_streams',
      const [],
      scheduleSave: false,
    );
    state.setAccountCache(
      account,
      'series_cats',
      const [],
      scheduleSave: false,
    );
    state.setAccountCache(account, 'series', const [], scheduleSave: false);
    await state.markContentRefreshed(account);
    await state.flushPersistentCache();

    if (!mounted) return;
    _openHome(account, state);
  }

  Future<void> _loginLocal() async {
    final name =
        _nameCtrl.text.trim().isEmpty ? 'Datos locales' : _nameCtrl.text.trim();
    final account = Account(
      name: name,
      baseUrl: '',
      username: 'local_${DateTime.now().millisecondsSinceEpoch}',
      password: '',
      accountType: 'local',
    );
    final state = context.read<AppState>();
    await state.addAccount(account);
    if (!mounted) return;
    _openHome(account, state);
  }

  void _openHome(Account account, AppState state) {
    Navigator.pushReplacement(
      context,
      MaterialPageRoute(
        builder: (_) {
          final isTv = !DeviceMode.isDesktopPlatform &&
              (state.uiMode == 'tv' ||
                  (state.uiMode == 'auto' && DeviceMode.isTv(context)));
          if (account.isLocal) {
            return LocalFilesScreen(appState: state);
          }
          if (account.channelsOnly) {
            return ChannelsOnlyScreen(account: account, state: state);
          }
          if (isTv) return const HomeScreen();
          return DashboardScreen(account: account, state: state);
        },
      ),
    );
  }

  Future<void> _openSavedAccount(AppState state, int index) async {
    if (index < 0 || index >= state.accounts.length) return;
    final account = state.accounts[index];
    await state.switchAccount(index);
    if (!mounted) return;
    _openHome(account, state);
  }

  Future<void> _deleteSavedAccount(AppState state, int index) async {
    if (index < 0 || index >= state.accounts.length) return;
    final account = state.accounts[index];
    final confirmed = await showDialog<bool>(
          context: context,
          builder: (dialogContext) => AlertDialog(
            backgroundColor: AppColors.card,
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(16),
            ),
            title: const Text(
              'Eliminar cuenta',
              style: TextStyle(color: AppColors.textPrimary),
            ),
            content: Text(
              'Eliminar "${account.name}"?',
              style: const TextStyle(color: AppColors.textSecondary),
            ),
            actions: [
              SizedBox(
                width: 112,
                child: TvFocusButton(
                  label: 'Cancelar',
                  height: 40,
                  onPressed: () => Navigator.pop(dialogContext, false),
                ),
              ),
              SizedBox(
                width: 112,
                child: TvFocusButton(
                  label: 'Eliminar',
                  height: 40,
                  filled: true,
                  accentColor: AppColors.error,
                  onPressed: () => Navigator.pop(dialogContext, true),
                ),
              ),
            ],
          ),
        ) ??
        false;
    if (!confirmed) return;

    await state.removeAccount(index);
    if (!mounted) return;
    if (state.accounts.isEmpty) {
      _resetLoginForm();
      return;
    }
    Navigator.pushReplacement(
      context,
      MaterialPageRoute(builder: (_) => const AccountSelectionScreen()),
    );
  }

  void _snack(String msg) {
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(msg)));
  }

  bool get _busy => _loading || _maintenanceBusy;

  String get _loginTypeTitle {
    switch (_loginType) {
      case 'm3u':
        return 'M3U List';
      case 'local':
        return 'Data Local';
      case 'xtream_local':
        return 'Acceso privado';
      default:
        return 'Xtream Codes';
    }
  }

  IconData get _loginTypeIcon {
    switch (_loginType) {
      case 'm3u':
        return Icons.playlist_play_rounded;
      case 'local':
        return Icons.folder_rounded;
      case 'xtream_local':
        return Icons.lan_rounded;
      default:
        return Icons.dns_rounded;
    }
  }

  void _chooseLoginType(String id) {
    if (id == 'demo') {
      if (!AppBuildConfig.allowsDemo) return;
      Navigator.of(
        context,
      ).push(MaterialPageRoute(builder: (_) => const DemoModeScreen()));
      return;
    }
    setState(() {
      _loginType = id;
      _choosingLoginType = false;
      _userCtrl.clear();
      _passCtrl.clear();
      _urlCtrl.clear();
      _nameCtrl.text = id == 'm3u'
          ? 'Lista M3U'
          : id == 'local'
              ? 'Datos locales'
              : id == 'xtream_local'
                  ? 'ACCESO PRIVADO'
                  : 'Mi Cuenta';
    });
  }

  void _backToLoginTypes() {
    if (_busy) return;
    setState(() => _choosingLoginType = true);
  }

  void _resetLoginForm() {
    _nameCtrl.text = 'Mi Cuenta';
    _urlCtrl.clear();
    _userCtrl.clear();
    _passCtrl.clear();
    _choosingLoginType = true;
    _channelsOnly = false;
  }

  Future<void> _clearAppCache() async {
    if (_busy) return;

    setState(() => _maintenanceBusy = true);
    try {
      final state = context.read<AppState>();
      final result = await AppCacheService.clearAppCache();
      await state.markCacheCleaned();

      if (!mounted) return;
      final failureNote =
          result.failedEntries > 0 ? ' Algunos archivos estaban en uso.' : '';
      _snack(
        'Cache limpiado: ${result.freedLabel} en ${result.deletedFiles} archivos.$failureNote',
      );
    } catch (_) {
      if (!mounted) return;
      _snack('No se pudo limpiar el cache');
    } finally {
      if (mounted) {
        setState(() => _maintenanceBusy = false);
      }
    }
  }

  Future<void> _clearAppData() async {
    if (_busy) return;

    final confirmed = await showDialog<bool>(
          context: context,
          builder: (dialogContext) => AlertDialog(
            backgroundColor: AppColors.card,
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(18),
            ),
            title: const Text(
              'Borrar datos de la app',
              style: TextStyle(color: AppColors.textPrimary),
            ),
            content: const Text(
              'Se eliminaran cuentas guardadas, historial, favoritos, descargas offline y cache local.',
              style: TextStyle(color: AppColors.textSecondary, height: 1.4),
            ),
            actions: [
              SizedBox(
                width: 120,
                child: TvFocusButton(
                  label: 'Cancelar',
                  height: 40,
                  onPressed: () => Navigator.pop(dialogContext, false),
                ),
              ),
              SizedBox(
                width: 140,
                child: TvFocusButton(
                  label: 'Borrar todo',
                  height: 40,
                  filled: true,
                  accentColor: AppColors.error,
                  onPressed: () => Navigator.pop(dialogContext, true),
                ),
              ),
            ],
          ),
        ) ??
        false;

    if (!confirmed) return;
    if (!mounted) return;

    setState(() => _maintenanceBusy = true);
    try {
      final appState = context.read<AppState>();
      await NativeContinueWatchingService.clearNativeHistory();
      await OfflineDownloadService.instance.clearAll();
      await AppCacheService.clearAppCache();
      await appState.resetAppData();
      _resetLoginForm();

      if (!mounted) return;
      _snack('Se borraron todos los datos locales de la app');
    } catch (_) {
      if (!mounted) return;
      _snack('No se pudieron borrar los datos de la app');
    } finally {
      if (mounted) {
        setState(() => _maintenanceBusy = false);
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final state = context.watch<AppState>();
    final isTvMode = !DeviceMode.isDesktopPlatform &&
        (state.uiMode == 'tv' ||
            (state.uiMode == 'auto' && DeviceMode.isTv(context)));

    if (MobileUi.isActive(context)) return _mobileAccess(state);

    return Scaffold(
      backgroundColor: AppColors.bg,
      body: Stack(
        children: [
          if (isTvMode) const _LoginBrandPanel(),
          SafeArea(
              child: Align(
            alignment: isTvMode ? Alignment.topRight : Alignment.center,
            child: SingleChildScrollView(
              padding: EdgeInsets.fromLTRB(
                isTvMode ? 24 : 24,
                isTvMode ? 18 : 24,
                isTvMode ? 78 : 24,
                isTvMode ? 18 : 24,
              ),
              child: ConstrainedBox(
                constraints: BoxConstraints(maxWidth: isTvMode ? 500 : 430),
                child: FocusTraversalGroup(
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      if (!isTvMode)
                        Container(
                          width: isTvMode ? 96 : 84,
                          height: isTvMode ? 96 : 84,
                          decoration: BoxDecoration(
                            borderRadius: BorderRadius.circular(22),
                            gradient: const LinearGradient(
                              colors: [
                                AppColors.gradient1,
                                AppColors.gradient2,
                              ],
                            ),
                            boxShadow: [
                              BoxShadow(
                                color: AppColors.gradient2.withValues(
                                  alpha: 0.30,
                                ),
                                blurRadius: 18,
                                spreadRadius: 2,
                              ),
                            ],
                          ),
                          child: Padding(
                            padding: const EdgeInsets.all(10),
                            child: ClipRRect(
                              borderRadius: BorderRadius.circular(14),
                              child: Image.asset(
                                'nexoLogoApp.png',
                                fit: BoxFit.cover,
                                errorBuilder: (_, __, ___) => const Icon(
                                  Icons.play_circle_fill_rounded,
                                  size: 50,
                                  color: Colors.white,
                                ),
                              ),
                            ),
                          ),
                        ),
                      if (!isTvMode) const SizedBox(height: 18),
                      if (!isTvMode)
                        ShaderMask(
                          shaderCallback: (bounds) => const LinearGradient(
                            colors: [AppColors.gradient1, AppColors.gradient2],
                          ).createShader(bounds),
                          child: Text(
                            'NEXO',
                            style: TextStyle(
                              fontSize: isTvMode ? 30 : 24,
                              fontWeight: FontWeight.w900,
                              color: Colors.white,
                              letterSpacing: 1.8,
                            ),
                          ),
                        ),
                      if (_choosingLoginType)
                        _loginTypeChooser(isTvMode)
                      else
                        _selectedLoginTypeHeader(isTvMode),
                      if (!state.activeSessionAuthorized &&
                          state.activeSessionMessage != null) ...[
                        const SizedBox(height: 16),
                        Container(
                          width: double.infinity,
                          padding: const EdgeInsets.all(14),
                          decoration: BoxDecoration(
                            color: AppColors.error.withValues(alpha: 0.14),
                            borderRadius: BorderRadius.circular(14),
                            border: Border.all(
                              color: AppColors.error.withValues(alpha: 0.55),
                              width: 0.8,
                            ),
                          ),
                          child: Row(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              const Padding(
                                padding: EdgeInsets.only(top: 1),
                                child: Icon(
                                  Icons.shield_outlined,
                                  color: AppColors.error,
                                  size: 18,
                                ),
                              ),
                              const SizedBox(width: 10),
                              Expanded(
                                child: Text(
                                  state.activeSessionMessage!,
                                  style: TextStyle(
                                    color: AppColors.textPrimary,
                                    fontSize: isTvMode ? 12.5 : 12,
                                    fontWeight: FontWeight.w600,
                                  ),
                                ),
                              ),
                            ],
                          ),
                        ),
                      ],
                      const SizedBox(height: 14),
                      _screenModePanel(state, isTvMode),
                      if (!_choosingLoginType) ...[
                        if (_loginType != 'local') ...[
                          const SizedBox(height: 14),
                          _channelsOnlyToggle(isTvMode),
                        ],
                        const SizedBox(height: 18),
                        Container(
                          padding: EdgeInsets.all(isTvMode ? 20 : 22),
                          decoration: BoxDecoration(
                            color: AppColors.surface,
                            borderRadius: BorderRadius.circular(20),
                            border: Border.all(
                              color: AppColors.border,
                              width: 0.5,
                            ),
                          ),
                          child: isTvMode ? _tvLoginForm() : _mobileLoginForm(),
                        ),
                      ],
                      Consumer<AppState>(
                        builder: (_, state, __) {
                          if (state.accounts.isEmpty) {
                            return const SizedBox.shrink();
                          }

                          return Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              const SizedBox(height: 24),
                              const Text(
                                'Cuentas guardadas',
                                style: TextStyle(
                                  color: AppColors.textSecondary,
                                  fontSize: 13,
                                  fontWeight: FontWeight.w500,
                                ),
                              ),
                              const SizedBox(height: 10),
                              ...state.accounts.asMap().entries.map((e) {
                                final i = e.key;
                                final acc = e.value;

                                return Container(
                                  margin: const EdgeInsets.only(bottom: 8),
                                  child: isTvMode
                                      ? TvFocusableAction(
                                          onPressed: () =>
                                              _openSavedAccount(state, i),
                                          onLongPress: () =>
                                              _deleteSavedAccount(state, i),
                                          builder: (context, focused) {
                                            return AnimatedContainer(
                                              duration: const Duration(
                                                milliseconds: 140,
                                              ),
                                              decoration: BoxDecoration(
                                                color: AppColors.card,
                                                borderRadius:
                                                    BorderRadius.circular(12),
                                                border: Border.all(
                                                  color: focused
                                                      ? AppColors.accent
                                                      : AppColors.border,
                                                  width: focused ? 1.2 : 0.5,
                                                ),
                                              ),
                                              child: ListTile(
                                                leading: Container(
                                                  width: 38,
                                                  height: 38,
                                                  decoration:
                                                      const BoxDecoration(
                                                    color: AppColors.accentBg,
                                                    shape: BoxShape.circle,
                                                  ),
                                                  child: const Icon(
                                                    Icons.person,
                                                    color: AppColors.accent,
                                                    size: 20,
                                                  ),
                                                ),
                                                title: Text(
                                                  acc.name,
                                                  style: const TextStyle(
                                                    color:
                                                        AppColors.textPrimary,
                                                    fontSize: 14,
                                                    fontWeight: FontWeight.w500,
                                                  ),
                                                ),
                                                subtitle: Text(
                                                  acc.isLocal
                                                      ? 'Archivos locales'
                                                      : acc.isM3u
                                                          ? acc.m3uUrl
                                                          : acc.isXtreamLocalPreset
                                                              ? 'Acceso privado de red local'
                                                              : acc.baseUrl,
                                                  style: const TextStyle(
                                                    color: AppColors.textHint,
                                                    fontSize: 12,
                                                  ),
                                                  overflow:
                                                      TextOverflow.ellipsis,
                                                ),
                                                trailing: const Row(
                                                  mainAxisSize:
                                                      MainAxisSize.min,
                                                  children: [
                                                    Text(
                                                      'OK',
                                                      style: TextStyle(
                                                        color: AppColors.accent,
                                                        fontSize: 12,
                                                        fontWeight:
                                                            FontWeight.w700,
                                                      ),
                                                    ),
                                                    SizedBox(width: 6),
                                                    Icon(
                                                      Icons
                                                          .chevron_right_rounded,
                                                      color: AppColors.textHint,
                                                      size: 18,
                                                    ),
                                                  ],
                                                ),
                                                dense: true,
                                                contentPadding:
                                                    const EdgeInsets.symmetric(
                                                  horizontal: 12,
                                                  vertical: 4,
                                                ),
                                              ),
                                            );
                                          },
                                        )
                                      : Container(
                                          decoration: BoxDecoration(
                                            color: AppColors.card,
                                            borderRadius: BorderRadius.circular(
                                              12,
                                            ),
                                            border: Border.all(
                                              color: AppColors.border,
                                              width: 0.5,
                                            ),
                                          ),
                                          child: ListTile(
                                            leading: Container(
                                              width: 38,
                                              height: 38,
                                              decoration: const BoxDecoration(
                                                color: AppColors.accentBg,
                                                shape: BoxShape.circle,
                                              ),
                                              child: const Icon(
                                                Icons.person,
                                                color: AppColors.accent,
                                                size: 20,
                                              ),
                                            ),
                                            title: Text(
                                              acc.name,
                                              style: const TextStyle(
                                                color: AppColors.textPrimary,
                                                fontSize: 14,
                                                fontWeight: FontWeight.w500,
                                              ),
                                            ),
                                            subtitle: Text(
                                              acc.isLocal
                                                  ? 'Archivos locales'
                                                  : acc.isM3u
                                                      ? acc.m3uUrl
                                                      : acc.isXtreamLocalPreset
                                                          ? 'Acceso privado de red local'
                                                          : acc.baseUrl,
                                              style: const TextStyle(
                                                color: AppColors.textHint,
                                                fontSize: 12,
                                              ),
                                              overflow: TextOverflow.ellipsis,
                                            ),
                                            trailing: IconButton(
                                              icon: const Icon(
                                                Icons.delete_outline,
                                                color: AppColors.textHint,
                                                size: 18,
                                              ),
                                              onPressed: () =>
                                                  _deleteSavedAccount(state, i),
                                            ),
                                            onTap: () =>
                                                _openSavedAccount(state, i),
                                            dense: true,
                                            contentPadding:
                                                const EdgeInsets.symmetric(
                                              horizontal: 12,
                                              vertical: 4,
                                            ),
                                          ),
                                        ),
                                );
                              }),
                            ],
                          );
                        },
                      ),
                    ],
                  ),
                ),
              ),
            ),
          )),
        ],
      ),
    );
  }

  String _mobileSavedSubtitle(Account account) {
    if (account.isLocal) return 'Archivos locales';
    if (account.isM3u) return 'Lista M3U';
    final host = Uri.tryParse(account.baseUrl)?.host ?? '';
    return host.isNotEmpty ? host : 'Cuenta Xtream';
  }

  Widget _mobileAccess(AppState state) => MobileChromeScope(
        child: Scaffold(
          key: const ValueKey('mobile-login'),
          backgroundColor: AppColors.bg,
          body: MobileCanvas(
              child: SafeArea(
            child: SingleChildScrollView(
              keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
              padding: const EdgeInsets.fromLTRB(20, 24, 20, 24),
              child: Center(
                  child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 480),
                child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      MobileEnter(
                          child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                            Row(children: [
                              ClipRRect(
                                  borderRadius: BorderRadius.circular(13),
                                  child: Image.asset('nexoLogoApp.png',
                                      width: 48,
                                      height: 48,
                                      fit: BoxFit.cover,
                                      errorBuilder: (_, __, ___) => const Icon(
                                          Icons.play_circle_fill_rounded,
                                          color: AppColors.accent,
                                          size: 48))),
                              const SizedBox(width: 13),
                              const Expanded(
                                  child: Text('NEXO',
                                      style: TextStyle(
                                          fontSize: 23,
                                          fontWeight: FontWeight.w900,
                                          letterSpacing: 1.6))),
                            ]),
                            const SizedBox(height: 30),
                            const Text('Conecta tu cuenta',
                                style: TextStyle(
                                    fontSize: 29,
                                    fontWeight: FontWeight.w900,
                                    height: 1.15)),
                            const SizedBox(height: 9),
                            const Text('Tu biblioteca empieza aquí.',
                                style: TextStyle(
                                    color: AppColors.textSecondary,
                                    fontSize: 15,
                                    height: 1.4)),
                          ])),
                      if (_choosingLoginType)
                        _loginTypeChooser(false)
                      else ...[
                        const SizedBox(height: 22),
                        _selectedLoginTypeHeader(false),
                      ],
                      if (!state.activeSessionAuthorized &&
                          state.activeSessionMessage != null) ...[
                        const SizedBox(height: 14),
                        MobileSurface(
                            child: Row(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                              const Icon(Icons.shield_outlined,
                                  color: AppColors.error),
                              const SizedBox(width: 12),
                              Expanded(
                                  child: Text(state.activeSessionMessage!,
                                      style: const TextStyle(
                                          fontSize: 14, height: 1.4))),
                            ])),
                      ],
                      const SizedBox(height: 16),
                      _screenModePanel(state, false),
                      if (!_choosingLoginType) ...[
                        if (_loginType != 'local') ...[
                          const SizedBox(height: 14),
                          _channelsOnlyToggle(false),
                        ],
                        const SizedBox(height: 18),
                        MobileSurface(
                            padding: const EdgeInsets.all(18),
                            child: _mobileLoginForm()),
                      ],
                      if (state.accounts.isNotEmpty) ...[
                        const SizedBox(height: 28),
                        const MobileSectionHeader(title: 'Cuentas guardadas'),
                        for (var index = 0;
                            index < state.accounts.length;
                            index++)
                          Padding(
                              padding: const EdgeInsets.only(bottom: 10),
                              child: MobileSurface(
                                padding: EdgeInsets.zero,
                                child: ListTile(
                                  contentPadding: const EdgeInsets.symmetric(
                                      horizontal: 15, vertical: 8),
                                  leading: AccountAvatar(
                                      account: state.accounts[index], size: 42),
                                  title: Text(state.accounts[index].name,
                                      style: const TextStyle(
                                          fontWeight: FontWeight.w700,
                                          fontSize: 16)),
                                  subtitle: Text(
                                      _mobileSavedSubtitle(
                                          state.accounts[index]),
                                      style: const TextStyle(
                                          fontSize: 13,
                                          color: AppColors.textSecondary)),
                                  onTap: () => _openSavedAccount(state, index),
                                  trailing: IconButton(
                                      tooltip: 'Eliminar cuenta guardada',
                                      onPressed: () =>
                                          _deleteSavedAccount(state, index),
                                      icon: const Icon(
                                          Icons.delete_outline_rounded,
                                          color: AppColors.textSecondary)),
                                ),
                              )),
                      ],
                    ]),
              )),
            ),
          )),
        ),
      );

  Widget _mobileLoginForm() {
    if (_loginType == 'm3u') {
      return Column(
        children: [
          _field(
            _nameCtrl,
            'Nombre de la lista',
            Icons.label_outline,
            focusNode: _nameFocus,
            nextFocusNode: _urlFocus,
          ),
          const SizedBox(height: 14),
          _field(
            _urlCtrl,
            'URL M3U',
            Icons.playlist_play_rounded,
            hint: 'https://servidor/lista.m3u',
            focusNode: _urlFocus,
            keyboardType: TextInputType.url,
          ),
          const SizedBox(height: 24),
          _connectButtonMobile(),
          const SizedBox(height: 12),
          _maintenanceRowMobile(),
        ],
      );
    }

    if (_loginType == 'local') {
      return Column(
        children: [
          _field(
            _nameCtrl,
            'Nombre de biblioteca',
            Icons.folder_outlined,
            focusNode: _nameFocus,
          ),
          const SizedBox(height: 24),
          _connectButtonMobile(label: 'Entrar a datos locales'),
          const SizedBox(height: 12),
          _maintenanceRowMobile(),
        ],
      );
    }

    return Column(
      children: [
        _field(
          _nameCtrl,
          _loginType == 'xtream_local'
              ? 'Nombre de la lista'
              : 'Nombre de la cuenta',
          Icons.label_outline,
          focusNode: _nameFocus,
          nextFocusNode: _needsXtreamUrl ? _urlFocus : _userFocus,
        ),
        if (_needsXtreamUrl) ...[
          const SizedBox(height: 14),
          _field(
            _urlCtrl,
            'URL del servidor',
            Icons.dns_outlined,
            hint: 'http://servidor.com:8080',
            focusNode: _urlFocus,
            nextFocusNode: _userFocus,
            keyboardType: TextInputType.url,
          ),
        ],
        const SizedBox(height: 14),
        _field(
          _userCtrl,
          'Usuario',
          Icons.person_outline,
          focusNode: _userFocus,
          nextFocusNode: _passFocus,
        ),
        const SizedBox(height: 14),
        TextFormField(
          controller: _passCtrl,
          focusNode: _passFocus,
          obscureText: _obscurePass,
          textInputAction: TextInputAction.done,
          onFieldSubmitted: (_) {
            if (!_loading) _login();
          },
          textCapitalization: TextCapitalization.none,
          autocorrect: false,
          enableSuggestions: false,
          style: const TextStyle(color: AppColors.textPrimary),
          decoration: InputDecoration(
            labelText: 'Contrase\u00f1a',
            prefixIcon: const Icon(
              Icons.lock_outline,
              color: AppColors.textHint,
              size: 20,
            ),
            suffixIcon: IconButton(
              tooltip:
                  _obscurePass ? 'Mostrar contraseña' : 'Ocultar contraseña',
              icon: Icon(
                _obscurePass
                    ? Icons.visibility_off_outlined
                    : Icons.visibility_outlined,
                color: AppColors.textHint,
                size: 20,
              ),
              onPressed: () {
                setState(() => _obscurePass = !_obscurePass);
              },
            ),
          ),
        ),
        const SizedBox(height: 24),
        SizedBox(
          width: double.infinity,
          height: 52,
          child: ElevatedButton(
            onPressed: _busy ? null : _login,
            child: _loading
                ? const SizedBox(
                    width: 22,
                    height: 22,
                    child: CircularProgressIndicator(
                      color: Colors.black,
                      strokeWidth: 2,
                    ),
                  )
                : const Text('Conectar'),
          ),
        ),
        const SizedBox(height: 12),
        Row(
          children: [
            Expanded(
              child: OutlinedButton.icon(
                onPressed: _busy ? null : _clearAppCache,
                icon: const Icon(Icons.cached_rounded),
                label: const Text('Borrar cache'),
              ),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: OutlinedButton.icon(
                onPressed: _busy ? null : _clearAppData,
                icon: const Icon(Icons.delete_sweep_outlined),
                label: const Text('Borrar datos'),
              ),
            ),
          ],
        ),
      ],
    );
  }

  Widget _screenModePanel(AppState state, bool isTvMode) {
    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: AppColors.surface,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: AppColors.border, width: 0.5),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            'Formato de pantalla',
            style: TextStyle(
              color: AppColors.textPrimary,
              fontSize: isTvMode ? 14 : 13,
              fontWeight: FontWeight.w700,
            ),
          ),
          const SizedBox(height: 10),
          Row(
            children: [
              _modeChip(
                label: 'Auto',
                selected: state.uiMode == 'auto',
                onTap: () => state.setUiMode('auto'),
                tvMode: isTvMode,
              ),
              const SizedBox(width: 8),
              _modeChip(
                label: 'TV',
                selected: state.uiMode == 'tv',
                onTap: () => state.setUiMode('tv'),
                tvMode: isTvMode,
              ),
              const SizedBox(width: 8),
              _modeChip(
                label: 'Celular',
                selected: state.uiMode == 'mobile',
                onTap: () => state.setUiMode('mobile'),
                tvMode: isTvMode,
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _channelsOnlyToggle(bool isTvMode) {
    return TvFocusableAction(
      onPressed: () => setState(() => _channelsOnly = !_channelsOnly),
      builder: (context, focused) => AnimatedContainer(
        duration: const Duration(milliseconds: 140),
        width: double.infinity,
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 11),
        decoration: BoxDecoration(
          color: _channelsOnly ? AppColors.accentBg : AppColors.surface,
          borderRadius: BorderRadius.circular(14),
          border: Border.all(
            color: focused
                ? Colors.white
                : _channelsOnly
                    ? AppColors.accent
                    : AppColors.border,
            width: focused ? 2 : 0.8,
          ),
        ),
        child: Row(
          children: [
            Icon(
              Icons.live_tv_rounded,
              color: _channelsOnly ? AppColors.accent : AppColors.textHint,
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    'Modo Solo canales',
                    style: TextStyle(
                      color: focused ? Colors.white : AppColors.textPrimary,
                      fontSize: isTvMode ? 14 : 13.5,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                  const SizedBox(height: 2),
                  const Text(
                    'Inicia directamente en la lista de canales',
                    style: TextStyle(
                      color: AppColors.textSecondary,
                      fontSize: 11.5,
                    ),
                  ),
                ],
              ),
            ),
            IgnorePointer(
              child: Switch.adaptive(
                value: _channelsOnly,
                onChanged: (_) {},
                activeTrackColor: AppColors.accent,
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _loginTypeChooser(bool tvMode) {
    final choices = [
      if (AppBuildConfig.allowsDemo)
        (
          id: 'demo',
          title: 'Explorar modo demostración',
          icon: Icons.visibility_outlined,
        ),
      (id: 'xtream', title: 'Xtream Codes', icon: Icons.dns_rounded),
      if (_showXtreamLocal)
        (id: 'xtream_local', title: 'ACCESO PRIVADO', icon: Icons.lan_rounded),
      (id: 'm3u', title: 'M3U List', icon: Icons.playlist_play_rounded),
      (id: 'local', title: 'Data Local', icon: Icons.folder_rounded),
    ];

    return Padding(
      padding: EdgeInsets.only(top: tvMode ? 0 : 18),
      child: Container(
        width: double.infinity,
        padding: EdgeInsets.all(tvMode ? 18 : 14),
        decoration: BoxDecoration(
          color: AppColors.surface,
          borderRadius: BorderRadius.circular(tvMode ? 22 : 18),
          border: Border.all(color: AppColors.border, width: 0.6),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              'Escoge el tipo de acceso',
              style: TextStyle(
                color: AppColors.textPrimary,
                fontSize: tvMode ? 18 : 16,
                fontWeight: FontWeight.w900,
              ),
            ),
            const SizedBox(height: 14),
            if (tvMode)
              Column(
                children: [
                  for (var i = 0; i < choices.length; i++) ...[
                    _loginChoiceCard(
                      id: choices[i].id,
                      title: choices[i].title,
                      icon: choices[i].icon,
                      tvMode: true,
                    ),
                    if (i != choices.length - 1) const SizedBox(height: 10),
                  ],
                ],
              )
            else
              Column(
                children: [
                  for (var i = 0; i < choices.length; i++) ...[
                    _loginChoiceCard(
                      id: choices[i].id,
                      title: choices[i].title,
                      icon: choices[i].icon,
                      tvMode: false,
                    ),
                    if (i != choices.length - 1) const SizedBox(height: 10),
                  ],
                ],
              ),
          ],
        ),
      ),
    );
  }

  Widget _loginChoiceCard({
    required String id,
    required String title,
    required IconData icon,
    required bool tvMode,
  }) {
    if (!tvMode && MobileUi.isActive(context)) {
      return Material(
          color: Colors.transparent,
          child: InkWell(
            borderRadius: BorderRadius.circular(18),
            onTap: () => _chooseLoginType(id),
            child: MobileSurface(
              radius: 18,
              padding: const EdgeInsets.all(14),
              child: Row(children: [
                Container(
                    padding: const EdgeInsets.all(11),
                    decoration: BoxDecoration(
                        color: AppColors.accentBg,
                        borderRadius: BorderRadius.circular(12)),
                    child: Icon(icon, color: AppColors.accent, size: 24)),
                const SizedBox(width: 14),
                Expanded(
                    child: Text(title,
                        style: const TextStyle(
                            fontSize: 16,
                            fontWeight: FontWeight.w800,
                            height: 1.25))),
                const SizedBox(width: 8),
                const Icon(Icons.arrow_forward_rounded,
                    color: AppColors.accent, size: 20),
              ]),
            ),
          ));
    }
    Widget content(bool focused) {
      return AnimatedContainer(
        duration: const Duration(milliseconds: 140),
        height: tvMode ? 62 : 58,
        padding: const EdgeInsets.symmetric(horizontal: 14),
        decoration: BoxDecoration(
          color: focused ? AppColors.accent : AppColors.card,
          borderRadius: BorderRadius.circular(16),
          border: Border.all(
            color: focused ? Colors.white : AppColors.border,
            width: focused ? 1.8 : 0.6,
          ),
          boxShadow: focused
              ? [
                  BoxShadow(
                    color: AppColors.accent.withValues(alpha: 0.22),
                    blurRadius: 18,
                    spreadRadius: 1,
                  ),
                ]
              : null,
        ),
        child: Row(
          children: [
            Container(
              width: tvMode ? 42 : 38,
              height: tvMode ? 42 : 38,
              decoration: BoxDecoration(
                color: focused ? Colors.black : AppColors.accentBg,
                borderRadius: BorderRadius.circular(13),
              ),
              child: Icon(
                icon,
                color: focused ? AppColors.accent : AppColors.accent,
                size: tvMode ? 23 : 21,
              ),
            ),
            const SizedBox(width: 13),
            Expanded(
              child: Column(
                mainAxisAlignment: MainAxisAlignment.center,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    title,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      color: focused ? Colors.black : AppColors.textPrimary,
                      fontSize: tvMode ? 15 : 14,
                      fontWeight: FontWeight.w900,
                    ),
                  ),
                ],
              ),
            ),
            Icon(
              Icons.chevron_right_rounded,
              color: focused ? Colors.black : AppColors.textHint,
              size: 22,
            ),
          ],
        ),
      );
    }

    if (tvMode) {
      return TvFocusableAction(
        autofocus: id == 'demo',
        onPressed: () => _chooseLoginType(id),
        builder: (_, focused) => content(focused),
      );
    }

    return InkWell(
      borderRadius: BorderRadius.circular(16),
      onTap: () => _chooseLoginType(id),
      child: content(false),
    );
  }

  Widget _selectedLoginTypeHeader(bool tvMode) {
    final body = AnimatedContainer(
      duration: const Duration(milliseconds: 140),
      width: double.infinity,
      padding: EdgeInsets.all(tvMode ? 14 : 12),
      decoration: BoxDecoration(
        color: AppColors.surface,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: AppColors.border, width: 0.6),
      ),
      child: Row(
        children: [
          Container(
            width: tvMode ? 42 : 38,
            height: tvMode ? 42 : 38,
            decoration: BoxDecoration(
              color: AppColors.accentBg,
              borderRadius: BorderRadius.circular(13),
            ),
            child: Icon(_loginTypeIcon, color: AppColors.accent, size: 22),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  _loginTypeTitle,
                  style: TextStyle(
                    color: AppColors.textPrimary,
                    fontSize: tvMode ? 15 : 14,
                    fontWeight: FontWeight.w900,
                  ),
                ),
              ],
            ),
          ),
          SizedBox(
            height: 38,
            child: tvMode
                ? TvFocusButton(
                    icon: Icons.swap_horiz_rounded,
                    label: 'Cambiar',
                    onPressed: _backToLoginTypes,
                  )
                : TextButton.icon(
                    onPressed: _backToLoginTypes,
                    icon: const Icon(Icons.swap_horiz_rounded, size: 18),
                    label: const Text('Cambiar'),
                  ),
          ),
        ],
      ),
    );

    return Padding(
      padding: EdgeInsets.only(top: tvMode ? 0 : 18),
      child: body,
    );
  }

  Widget _connectButtonMobile({String label = 'Conectar'}) {
    return SizedBox(
      width: double.infinity,
      height: 52,
      child: ElevatedButton(
        onPressed: _busy ? null : _login,
        child: _loading
            ? const SizedBox(
                width: 22,
                height: 22,
                child: CircularProgressIndicator(
                  color: Colors.black,
                  strokeWidth: 2,
                ),
              )
            : Text(label),
      ),
    );
  }

  Widget _maintenanceRowMobile() {
    return Row(
      children: [
        Expanded(
          child: OutlinedButton.icon(
            onPressed: _busy ? null : _clearAppCache,
            icon: const Icon(Icons.cached_rounded),
            label: const Text('Borrar cache'),
          ),
        ),
        const SizedBox(width: 10),
        Expanded(
          child: OutlinedButton.icon(
            onPressed: _busy ? null : _clearAppData,
            icon: const Icon(Icons.delete_sweep_outlined),
            label: const Text('Borrar datos'),
          ),
        ),
      ],
    );
  }

  Widget _field(
    TextEditingController ctrl,
    String label,
    IconData icon, {
    String? hint,
    FocusNode? focusNode,
    FocusNode? nextFocusNode,
    TextInputType? keyboardType,
    bool obscureText = false,
  }) {
    final effectiveKeyboard = keyboardType ??
        (label == 'URL del servidor' ? TextInputType.url : TextInputType.text);
    final imeAction =
        nextFocusNode != null ? TextInputAction.next : TextInputAction.done;

    return TextFormField(
      controller: ctrl,
      focusNode: focusNode,
      keyboardType: effectiveKeyboard,
      textInputAction: imeAction,
      onFieldSubmitted: (_) {
        if (nextFocusNode != null) {
          FocusScope.of(context).requestFocus(nextFocusNode);
        }
      },
      textCapitalization: TextCapitalization.none,
      autocorrect: false,
      enableSuggestions: !obscureText,
      obscureText: obscureText,
      style: const TextStyle(color: AppColors.textPrimary),
      decoration: InputDecoration(
        labelText: label,
        hintText: hint,
        prefixIcon: Icon(icon, color: AppColors.textHint, size: 20),
      ),
    );
  }

  Widget _modeChip({
    required String label,
    required bool selected,
    required VoidCallback onTap,
    bool tvMode = false,
  }) {
    if (tvMode) {
      return Expanded(
        child: TvFocusableAction(
          onPressed: onTap,
          builder: (context, focused) {
            return AnimatedContainer(
              duration: const Duration(milliseconds: 140),
              height: 42,
              alignment: Alignment.center,
              decoration: BoxDecoration(
                color: selected ? AppColors.accentBg : AppColors.card,
                borderRadius: BorderRadius.circular(10),
                border: Border.all(
                  color:
                      focused || selected ? AppColors.accent : AppColors.border,
                  width: focused || selected ? 1.2 : 0.5,
                ),
                boxShadow: focused
                    ? [
                        BoxShadow(
                          color: AppColors.accent.withValues(alpha: 0.16),
                          blurRadius: 12,
                          spreadRadius: 1,
                        ),
                      ]
                    : null,
              ),
              child: Text(
                label,
                style: TextStyle(
                  color: selected ? AppColors.accent : AppColors.textSecondary,
                  fontSize: 13,
                  fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
                ),
              ),
            );
          },
        ),
      );
    }

    return Expanded(
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(10),
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 140),
          height: 38,
          alignment: Alignment.center,
          decoration: BoxDecoration(
            color: selected ? AppColors.accentBg : AppColors.card,
            borderRadius: BorderRadius.circular(10),
            border: Border.all(
              color: selected ? AppColors.accent : AppColors.border,
              width: selected ? 1.0 : 0.5,
            ),
          ),
          child: Text(
            label,
            style: TextStyle(
              color: selected ? AppColors.accent : AppColors.textSecondary,
              fontSize: 12,
              fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
            ),
          ),
        ),
      ),
    );
  }

  Widget _tvLoginForm() {
    if (_loginType == 'm3u') return _tvM3uLoginForm();
    if (_loginType == 'local') return _tvLocalLoginForm();

    return Column(
      children: [
        Container(
          width: double.infinity,
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
          decoration: BoxDecoration(
            color: AppColors.card,
            borderRadius: BorderRadius.circular(12),
            border: Border.all(color: AppColors.border, width: 0.5),
          ),
          child: const Text(
            'Escribe directamente en el campo seleccionado. Usa Siguiente para continuar sin cerrar el teclado.',
            style: TextStyle(
              color: AppColors.textSecondary,
              fontSize: 13,
              fontWeight: FontWeight.w500,
            ),
          ),
        ),
        const SizedBox(height: 14),
        TvNativeInputField(
          controller: _nameCtrl,
          focusNode: _nameFocus,
          nextFocusNode: _needsXtreamUrl ? _urlFocus : _userFocus,
          label: _loginType == 'xtream_local'
              ? 'Nombre de la lista'
              : 'Nombre de la cuenta',
          icon: Icons.label_outline,
          hint: _loginType == 'xtream_local' ? 'ACCESO PRIVADO' : 'Mi Cuenta',
          textInputAction: TextInputAction.next,
          onChanged: (_) => setState(() {}),
        ),
        if (_needsXtreamUrl) ...[
          const SizedBox(height: 14),
          TvNativeInputField(
            controller: _urlCtrl,
            focusNode: _urlFocus,
            nextFocusNode: _userFocus,
            label: 'URL del servidor',
            icon: Icons.dns_outlined,
            hint: 'http://servidor.com:8080',
            autofocus: true,
            keyboardType: TextInputType.url,
            textInputAction: TextInputAction.next,
            onChanged: (_) => setState(() {}),
          ),
        ],
        const SizedBox(height: 14),
        TvNativeInputField(
          controller: _userCtrl,
          focusNode: _userFocus,
          nextFocusNode: _passFocus,
          label: 'Usuario',
          icon: Icons.person_outline,
          hint: 'Ingresa tu usuario',
          keyboardType: TextInputType.text,
          textInputAction: TextInputAction.next,
          onChanged: (_) => setState(() {}),
        ),
        const SizedBox(height: 14),
        TvNativeInputField(
          controller: _passCtrl,
          focusNode: _passFocus,
          label: 'Contrase\u00f1a',
          icon: Icons.lock_outline,
          hint: 'Ingresa tu contrase\u00f1a',
          obscureText: _obscurePass,
          keyboardType: TextInputType.visiblePassword,
          textInputAction: TextInputAction.done,
          onChanged: (_) => setState(() {}),
          onDone: _loading ? null : _login,
        ),
        const SizedBox(height: 10),
        Align(
          alignment: Alignment.centerRight,
          child: SizedBox(
            height: 42,
            child: TvFocusButton(
              focusNode: _passVisibilityFocus,
              icon: _obscurePass
                  ? Icons.visibility_outlined
                  : Icons.visibility_off_outlined,
              label: _obscurePass ? 'Ver contrase\u00f1a' : 'Ocultar',
              onPressed: () {
                setState(() => _obscurePass = !_obscurePass);
              },
            ),
          ),
        ),
        const SizedBox(height: 24),
        TvFocusableAction(
          onPressed: _busy ? () {} : _login,
          builder: (context, focused) {
            return AnimatedContainer(
              duration: const Duration(milliseconds: 140),
              width: double.infinity,
              height: 54,
              alignment: Alignment.center,
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(14),
                gradient: LinearGradient(
                  colors: _loading
                      ? const [Color(0xFF68717D), Color(0xFF8592A3)]
                      : const [AppColors.gradient1, AppColors.gradient2],
                ),
                border: Border.all(
                  color: focused ? Colors.white : Colors.transparent,
                  width: focused ? 1.6 : 0,
                ),
                boxShadow: focused
                    ? [
                        BoxShadow(
                          color: AppColors.gradient2.withValues(alpha: 0.30),
                          blurRadius: 18,
                          spreadRadius: 1,
                        ),
                      ]
                    : null,
              ),
              child: _loading
                  ? const SizedBox(
                      width: 22,
                      height: 22,
                      child: CircularProgressIndicator(
                        color: Colors.black,
                        strokeWidth: 2,
                      ),
                    )
                  : const Text(
                      'Conectar',
                      style: TextStyle(
                        color: Colors.black,
                        fontSize: 15,
                        fontWeight: FontWeight.w800,
                      ),
                    ),
            );
          },
        ),
        const SizedBox(height: 12),
        Row(
          children: [
            Expanded(
              child: SizedBox(
                height: 46,
                child: TvFocusButton(
                  onPressed: _busy ? null : _clearAppCache,
                  icon: Icons.cached_rounded,
                  label: 'Borrar cache',
                ),
              ),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: SizedBox(
                height: 46,
                child: TvFocusButton(
                  onPressed: _busy ? null : _clearAppData,
                  icon: Icons.delete_sweep_outlined,
                  label: 'Borrar datos',
                  accentColor: AppColors.warning,
                ),
              ),
            ),
          ],
        ),
      ],
    );
  }

  Widget _tvM3uLoginForm() {
    return Column(
      children: [
        TvNativeInputField(
          controller: _nameCtrl,
          focusNode: _nameFocus,
          nextFocusNode: _urlFocus,
          label: 'Nombre de la lista',
          icon: Icons.label_outline,
          hint: 'Mi lista',
          textInputAction: TextInputAction.next,
          onChanged: (_) => setState(() {}),
        ),
        const SizedBox(height: 14),
        TvNativeInputField(
          controller: _urlCtrl,
          focusNode: _urlFocus,
          label: 'URL M3U',
          icon: Icons.playlist_play_rounded,
          hint: 'https://servidor/lista.m3u',
          autofocus: true,
          keyboardType: TextInputType.url,
          textInputAction: TextInputAction.done,
          onChanged: (_) => setState(() {}),
          onDone: _loading ? null : _login,
        ),
        const SizedBox(height: 22),
        _tvSubmitButton('Cargar M3U'),
        const SizedBox(height: 12),
        _tvMaintenanceRow(),
      ],
    );
  }

  Widget _tvLocalLoginForm() {
    return Column(
      children: [
        TvNativeInputField(
          controller: _nameCtrl,
          focusNode: _nameFocus,
          label: 'Nombre de biblioteca',
          icon: Icons.folder_outlined,
          hint: 'Datos locales',
          autofocus: true,
          textInputAction: TextInputAction.done,
          onChanged: (_) => setState(() {}),
          onDone: _loading ? null : _login,
        ),
        const SizedBox(height: 12),
        Container(
          width: double.infinity,
          padding: const EdgeInsets.all(12),
          decoration: BoxDecoration(
            color: AppColors.card,
            borderRadius: BorderRadius.circular(12),
            border: Border.all(color: AppColors.border, width: 0.5),
          ),
          child: Text(
            DeviceMode.supportsOfflineDownloads
                ? 'Accede a descargas y contenido guardado en este dispositivo.'
                : 'Accede al contenido guardado en este dispositivo.',
            style: const TextStyle(
              color: AppColors.textSecondary,
              fontSize: 12.5,
              height: 1.35,
            ),
          ),
        ),
        const SizedBox(height: 22),
        _tvSubmitButton('Entrar a datos locales'),
        const SizedBox(height: 12),
        _tvMaintenanceRow(),
      ],
    );
  }

  Widget _tvSubmitButton(String label) {
    return TvFocusableAction(
      onPressed: _busy ? () {} : _login,
      builder: (context, focused) {
        return AnimatedContainer(
          duration: const Duration(milliseconds: 140),
          width: double.infinity,
          height: 54,
          alignment: Alignment.center,
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(14),
            gradient: LinearGradient(
              colors: _loading
                  ? const [Color(0xFF68717D), Color(0xFF8592A3)]
                  : const [AppColors.gradient1, AppColors.gradient2],
            ),
            border: Border.all(
              color: focused ? Colors.white : Colors.transparent,
              width: focused ? 1.6 : 0,
            ),
          ),
          child: _loading
              ? const SizedBox(
                  width: 22,
                  height: 22,
                  child: CircularProgressIndicator(
                    color: Colors.black,
                    strokeWidth: 2,
                  ),
                )
              : Text(
                  label,
                  style: const TextStyle(
                    color: Colors.black,
                    fontSize: 15,
                    fontWeight: FontWeight.w800,
                  ),
                ),
        );
      },
    );
  }

  Widget _tvMaintenanceRow() {
    return Row(
      children: [
        Expanded(
          child: SizedBox(
            height: 46,
            child: TvFocusButton(
              onPressed: _busy ? null : _clearAppCache,
              icon: Icons.cached_rounded,
              label: 'Borrar cache',
            ),
          ),
        ),
        const SizedBox(width: 10),
        Expanded(
          child: SizedBox(
            height: 46,
            child: TvFocusButton(
              onPressed: _busy ? null : _clearAppData,
              icon: Icons.delete_sweep_outlined,
              label: 'Borrar datos',
              accentColor: AppColors.warning,
            ),
          ),
        ),
      ],
    );
  }
}

class _LoginBrandPanel extends StatelessWidget {
  const _LoginBrandPanel();

  @override
  Widget build(BuildContext context) {
    return Positioned.fill(
      child: IgnorePointer(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(72, 0, 560, 0),
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            crossAxisAlignment: CrossAxisAlignment.center,
            children: [
              Container(
                width: 176,
                height: 176,
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(42),
                  gradient: const LinearGradient(
                    colors: [AppColors.gradient1, AppColors.gradient2],
                  ),
                  boxShadow: [
                    BoxShadow(
                      color: AppColors.gradient2.withValues(alpha: 0.28),
                      blurRadius: 28,
                    ),
                  ],
                ),
                child: Padding(
                  padding: const EdgeInsets.all(16),
                  child: ClipRRect(
                    borderRadius: BorderRadius.circular(28),
                    child: Image.asset(
                      'nexoLogoApp.png',
                      fit: BoxFit.cover,
                      errorBuilder: (_, __, ___) => const Icon(
                        Icons.play_circle_fill_rounded,
                        size: 90,
                        color: Colors.white,
                      ),
                    ),
                  ),
                ),
              ),
              const SizedBox(height: 24),
              ShaderMask(
                shaderCallback: (bounds) => const LinearGradient(
                  colors: [AppColors.gradient1, AppColors.gradient2],
                ).createShader(bounds),
                child: const Text(
                  'NEXO',
                  style: TextStyle(
                    color: Colors.white,
                    fontSize: 40,
                    fontWeight: FontWeight.w900,
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
