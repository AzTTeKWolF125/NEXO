import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';

import '../config/device_mode.dart';
import '../models/models.dart';
import '../services/account_avatar_storage.dart';
import '../services/android_tv_watch_next_service.dart';
import '../services/api_service.dart';
import '../services/xtream_login_service.dart';
import '../state/app_state.dart';
import '../theme/app_theme.dart';
import 'account_profile.dart';
import 'tv_controls.dart';
import 'mobile_chrome.dart';

Future<Account?> editAccountProfile(
  BuildContext context,
  AppState state, {
  Account? account,
  bool allowDelete = false,
}) async {
  final original = account ?? state.activeAccount;
  if (original == null) return null;
  final navigator = Navigator.of(context);
  Account? persistedAccount;
  final updated = await showDialog<Account>(
    context: context,
    barrierDismissible: false,
    builder: (dialogContext) => AccountEditorDialog(
      initialAccount: original,
      onSave: (candidate) async {
        final index = state.accounts.indexWhere(
            (entry) => entry.continueAccountKey == original.continueAccountKey);
        if (index < 0) throw StateError('El perfil ya no está disponible.');
        await state.updateAccount(index, candidate);
        persistedAccount = state.accounts[index];
        unawaited(AndroidTvWatchNextService.reconcile(
            allowedAccountIds: state.accounts
                .map((entry) => entry.launcherAccountId)
                .toList()));
      },
      onDelete: allowDelete
          ? () async {
              Navigator.pop(dialogContext);
              final confirmed = await showDialog<bool>(
                  context: context,
                  builder: (confirmationContext) => AlertDialog(
                        title: const Text('Eliminar perfil'),
                        content: Text('¿Eliminar ${original.name}?'),
                        actions: [
                          TextButton(
                              onPressed: () =>
                                  Navigator.pop(confirmationContext, false),
                              child: const Text('Cancelar')),
                          TextButton(
                              onPressed: () =>
                                  Navigator.pop(confirmationContext, true),
                              child: const Text('Eliminar')),
                        ],
                      ));
              if (confirmed != true) return;
              final index = state.accounts.indexWhere((entry) =>
                  entry.continueAccountKey == original.continueAccountKey);
              if (index >= 0) await state.removeAccount(index);
              unawaited(AndroidTvWatchNextService.reconcile(
                  allowedAccountIds: state.accounts
                      .map((entry) => entry.launcherAccountId)
                      .toList()));
            }
          : null,
    ),
  );
  if (updated == null || !context.mounted) return updated;
  final effectiveAccount = persistedAccount ?? updated;
  if (original.baseUrl != effectiveAccount.baseUrl ||
      original.username != effectiveAccount.username ||
      original.password != effectiveAccount.password ||
      original.m3uUrl != effectiveAccount.m3uUrl) {
    // Catalog routes already mounted with the old credentials must be rebuilt.
    navigator.popUntil((route) => route.isFirst);
  }
  return effectiveAccount;
}

class AccountEditorDialog extends StatefulWidget {
  final Account initialAccount;
  final Future<void> Function(Account) onSave;
  final Future<void> Function()? onDelete;
  final Future<Map<String, dynamic>?> Function(Account)? validateCredentials;

  const AccountEditorDialog({
    super.key,
    required this.initialAccount,
    required this.onSave,
    this.onDelete,
    this.validateCredentials,
  });

  @override
  State<AccountEditorDialog> createState() => _AccountEditorDialogState();
}

class _AccountEditorDialogState extends State<AccountEditorDialog> {
  late final TextEditingController _name;
  late final TextEditingController _server;
  late final TextEditingController _user;
  late final TextEditingController _password;
  late int _avatarId;
  late String _avatarPath;
  String? _pendingAvatar;
  bool _adoptedAvatar = false;
  bool _saving = false;
  bool _obscure = true;
  String? _error;

  @override
  void initState() {
    super.initState();
    final initial = widget.initialAccount;
    _name = TextEditingController(text: initial.name);
    _server = TextEditingController(
        text: initial.isM3u ? initial.m3uUrl : initial.baseUrl);
    _user = TextEditingController(text: initial.username);
    _password = TextEditingController(text: initial.password);
    _avatarId = initial.avatarId;
    _avatarPath = initial.avatarPath;
  }

  @override
  void dispose() {
    _name.dispose();
    _server.dispose();
    _user.dispose();
    _password.dispose();
    if (!_adoptedAvatar && _pendingAvatar != null) {
      unawaited(AccountAvatarStorage.deleteIfManaged(_pendingAvatar!));
    }
    super.dispose();
  }

  Account get _preview => widget.initialAccount.copyWith(
      name: _name.text.trim().isEmpty
          ? widget.initialAccount.name
          : _name.text.trim(),
      avatarId: _avatarId,
      avatarPath: _avatarPath,
      clearAvatarPath: _avatarPath.isEmpty);

  Future<void> _pickPhoto() async {
    setState(() => _error = null);
    try {
      final selected = await AccountAvatarStorage.pickFromGallery();
      if (selected == null) return;
      if (!mounted) {
        await AccountAvatarStorage.deleteIfManaged(selected);
        return;
      }
      final previous = _pendingAvatar;
      setState(() {
        _pendingAvatar = selected;
        _avatarPath = selected;
      });
      if (previous != null && previous != selected) {
        await AccountAvatarStorage.deleteIfManaged(previous);
      }
    } catch (error) {
      if (!mounted) return;
      setState(() => _error = error is FileSystemException
          ? error.message
          : 'No se pudo seleccionar la foto.');
    }
  }

  void _chooseAvatar(int index) {
    final pending = _pendingAvatar;
    setState(() {
      _avatarId = index;
      _avatarPath = '';
      _pendingAvatar = null;
    });
    if (pending != null) {
      unawaited(AccountAvatarStorage.deleteIfManaged(pending));
    }
  }

  Future<void> _save() async {
    if (_saving) return;
    final original = widget.initialAccount;
    final name = _name.text.trim();
    final server = original.isXtream
        ? XtreamLoginService.normalizeBaseUrl(_server.text)
        : _server.text.trim();
    final user = _user.text.trim();
    final password = _password.text;
    if (name.isEmpty ||
        (original.isXtream &&
            (server.isEmpty || user.isEmpty || password.isEmpty)) ||
        (original.isM3u && server.isEmpty)) {
      setState(() => _error = 'Completa los datos del perfil y del servidor.');
      return;
    }
    var candidate = _preview.copyWith(
        name: name,
        baseUrl: original.isXtream ? server : original.baseUrl,
        m3uUrl: original.isM3u ? server : original.m3uUrl,
        username: original.isXtream ? user : original.username,
        password: original.isXtream ? password : original.password);
    final changedCredentials = original.isXtream &&
        (candidate.baseUrl != original.baseUrl ||
            candidate.username != original.username ||
            candidate.password != original.password);
    setState(() {
      _saving = true;
      _error = null;
    });
    try {
      if (changedCredentials) {
        final info = await (widget.validateCredentials?.call(candidate) ??
            ApiService(candidate).getUserInfo());
        if (!mounted) return;
        if (!XtreamLoginService.isAuthorized(info)) {
          setState(() {
            _saving = false;
            _error =
                'No se pudo validar el acceso. Revisa el servidor, usuario y contraseña. Tus datos anteriores se conservan.';
          });
          return;
        }
        candidate = candidate.withUserInfo(info!);
      }
      await widget.onSave(candidate);
      _adoptedAvatar = true;
      if (mounted) Navigator.pop(context, candidate);
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _saving = false;
        _error = 'No se pudo guardar el perfil. Inténtalo de nuevo.';
      });
    }
  }

  Widget _field(String id, String label, TextEditingController controller,
      IconData icon, bool television,
      {bool password = false, bool url = false}) {
    if (television) {
      return TvInputFieldTile(
          key: ValueKey('profile-$id'),
          controller: controller,
          label: label,
          hint: label,
          icon: icon,
          obscureText: password && _obscure,
          preserveWhitespace: password,
          ensureVisible: true,
          keyboardType: url ? TextInputType.url : TextInputType.text,
          onChanged: (_) => setState(() {}));
    }
    return TextField(
        key: ValueKey('profile-$id'),
        controller: controller,
        enabled: !_saving,
        autocorrect: false,
        enableSuggestions: !password && !url,
        obscureText: password && _obscure,
        keyboardType: url ? TextInputType.url : TextInputType.text,
        onChanged: (_) => setState(() {}),
        decoration: InputDecoration(labelText: label, prefixIcon: Icon(icon)));
  }

  @override
  Widget build(BuildContext context) {
    final television =
        !DeviceMode.isDesktopPlatform && DeviceMode.isTv(context);
    return MobileChromeScope(
        child: PopScope(
            canPop: !_saving,
            child: AlertDialog(
              title: const Text('Editar perfil'),
              shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(22)),
              content: SizedBox(
                  width: television ? 620 : 480,
                  child: SingleChildScrollView(
                      child: IgnorePointer(
                          ignoring: _saving,
                          child: ExcludeFocus(
                              excluding: _saving,
                              child: Column(
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    AccountAvatar(account: _preview, size: 76),
                                    const SizedBox(height: 16),
                                    _field('name', 'Nombre del perfil', _name,
                                        Icons.badge_outlined, television),
                                    if (!widget.initialAccount.isLocal) ...[
                                      const SizedBox(height: 12),
                                      _field(
                                          'server',
                                          widget.initialAccount.isM3u
                                              ? 'URL de la lista M3U'
                                              : 'Servidor',
                                          _server,
                                          Icons.dns_outlined,
                                          television,
                                          url: true),
                                    ],
                                    if (widget.initialAccount.isXtream) ...[
                                      const SizedBox(height: 12),
                                      _field('user', 'Usuario', _user,
                                          Icons.person_outline, television),
                                      const SizedBox(height: 12),
                                      _field(
                                          'password',
                                          'Contraseña',
                                          _password,
                                          Icons.lock_outline,
                                          television,
                                          password: true),
                                      Align(
                                          alignment: Alignment.centerRight,
                                          child: TextButton.icon(
                                              onPressed: () => setState(
                                                  () => _obscure = !_obscure),
                                              icon: Icon(_obscure
                                                  ? Icons.visibility_outlined
                                                  : Icons
                                                      .visibility_off_outlined),
                                              label: Text(_obscure
                                                  ? 'Mostrar contraseña'
                                                  : 'Ocultar contraseña'))),
                                    ],
                                    const SizedBox(height: 16),
                                    Wrap(
                                        spacing: 10,
                                        runSpacing: 10,
                                        children: [
                                          for (var index = 0;
                                              index <
                                                  accountAvatarPresets.length;
                                              index++)
                                            SizedBox(
                                                width: 48,
                                                height: 48,
                                                child: TvFocusableAction(
                                                    ensureVisible: true,
                                                    onPressed: () =>
                                                        _chooseAvatar(index),
                                                    builder: (_, focused) =>
                                                        AccountAvatar(
                                                            account: _preview
                                                                .copyWith(
                                                                    avatarId:
                                                                        index,
                                                                    clearAvatarPath:
                                                                        true),
                                                            size: 48,
                                                            selected: focused ||
                                                                (_avatarPath
                                                                        .isEmpty &&
                                                                    _avatarId ==
                                                                        index))))
                                        ]),
                                    const SizedBox(height: 12),
                                    if (MobileUi.isActive(context))
                                      OutlinedButton.icon(
                                          key: const ValueKey('profile-photo'),
                                          onPressed: _pickPhoto,
                                          icon: const Icon(Icons
                                              .add_photo_alternate_outlined),
                                          label: const Text(
                                              'Cambiar foto de perfil'))
                                    else
                                      TvFocusButton(
                                          key: const ValueKey('profile-photo'),
                                          label: 'Cambiar foto de perfil',
                                          icon: Icons
                                              .add_photo_alternate_outlined,
                                          height: 44,
                                          onPressed: _pickPhoto),
                                    if (_error != null) ...[
                                      const SizedBox(height: 12),
                                      Text(_error!,
                                          style: const TextStyle(
                                              color: AppColors.error))
                                    ],
                                  ]))))),
              actions: [
                if (widget.onDelete != null)
                  TextButton.icon(
                      onPressed: _saving ? null : widget.onDelete,
                      icon: const Icon(Icons.delete_outline),
                      label: const Text('Eliminar')),
                TextButton(
                    onPressed: _saving ? null : () => Navigator.pop(context),
                    child: const Text('Cancelar')),
                FilledButton.icon(
                    key: const ValueKey('profile-save'),
                    onPressed: _saving ? null : _save,
                    icon: Icon(_saving
                        ? Icons.hourglass_top_rounded
                        : Icons.save_outlined),
                    label: Text(_saving ? 'Guardando…' : 'Guardar')),
              ],
            )));
  }
}
