import 'dart:io';
import 'dart:math' as math;
import 'dart:async';

import 'package:flutter/material.dart';

import '../models/models.dart';
import '../models/account_expiry.dart';
import '../theme/app_theme.dart';
import 'mobile_chrome.dart';

class AccountAvatarPreset {
  final IconData icon;
  final List<Color> colors;

  const AccountAvatarPreset(this.icon, this.colors);
}

const accountAvatarPresets = <AccountAvatarPreset>[
  AccountAvatarPreset(
      Icons.face_rounded, [Color(0xFF00D4FF), Color(0xFF1769FF)]),
  AccountAvatarPreset(Icons.sentiment_very_satisfied_rounded,
      [Color(0xFFFFC857), Color(0xFFFF6B35)]),
  AccountAvatarPreset(
      Icons.rocket_launch_rounded, [Color(0xFF8B5CF6), Color(0xFF4F46E5)]),
  AccountAvatarPreset(
      Icons.pets_rounded, [Color(0xFF34D399), Color(0xFF059669)]),
  AccountAvatarPreset(
      Icons.sports_esports_rounded, [Color(0xFFFF4D8D), Color(0xFFBE185D)]),
  AccountAvatarPreset(
      Icons.movie_filter_rounded, [Color(0xFF38BDF8), Color(0xFF0369A1)]),
  AccountAvatarPreset(
      Icons.auto_awesome_rounded, [Color(0xFFF472B6), Color(0xFF7C3AED)]),
  AccountAvatarPreset(
      Icons.person_rounded, [Color(0xFF64748B), Color(0xFF1E293B)]),
];

class AccountAvatar extends StatelessWidget {
  final Account account;
  final double size;
  final bool selected;

  const AccountAvatar({
    super.key,
    required this.account,
    required this.size,
    this.selected = false,
  });

  @override
  Widget build(BuildContext context) {
    final preset = accountAvatarPresets[
        account.avatarId.clamp(0, accountAvatarPresets.length - 1)];
    final customPath = account.avatarPath.trim();
    final customFile = customPath.isEmpty ? null : File(customPath);
    final hasCustom = customFile?.existsSync() ?? false;
    final pixelSize = math.min(
      512,
      math.max(96, (size * MediaQuery.devicePixelRatioOf(context)).round()),
    );

    return AnimatedContainer(
      duration: MobileUi.isActive(context)
          ? MobileUi.duration(context, 140)
          : const Duration(milliseconds: 140),
      width: size,
      height: size,
      padding: EdgeInsets.all(selected ? 3 : 0),
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(size * 0.24),
        border: selected
            ? Border.all(color: Colors.white, width: 2.4)
            : Border.all(color: AppColors.border, width: 0.7),
        boxShadow: selected && !MobileUi.isActive(context)
            ? [
                BoxShadow(
                  color: AppColors.accent.withValues(alpha: 0.34),
                  blurRadius: 22,
                  spreadRadius: 2,
                ),
              ]
            : null,
      ),
      child: ClipRRect(
        borderRadius: BorderRadius.circular(size * 0.21),
        child: hasCustom
            ? Image.file(
                customFile!,
                width: double.infinity,
                height: double.infinity,
                fit: BoxFit.cover,
                cacheWidth: pixelSize,
                // Decodificar solo por un eje conserva la proporción original.
                // BoxFit.cover realiza después el recorte centrado del avatar.
                filterQuality: FilterQuality.medium,
                errorBuilder: (_, __, ___) => _PresetAvatar(
                  preset: preset,
                  iconSize: size * 0.46,
                ),
              )
            : _PresetAvatar(preset: preset, iconSize: size * 0.46),
      ),
    );
  }
}

class _PresetAvatar extends StatelessWidget {
  final AccountAvatarPreset preset;
  final double iconSize;

  const _PresetAvatar({required this.preset, required this.iconSize});

  @override
  Widget build(BuildContext context) {
    return DecoratedBox(
      decoration: BoxDecoration(
        gradient: LinearGradient(
          colors: preset.colors,
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
        ),
      ),
      child: Center(
        child: Icon(preset.icon, size: iconSize, color: Colors.white),
      ),
    );
  }
}

String accountRemainingShort(Account account, {DateTime? now}) =>
    AccountExpirySnapshot.forAccount(account, now: now ?? DateTime.now())
        .shortLabel;

Color accountExpiryColor(AccountExpiryLevel level) => switch (level) {
      AccountExpiryLevel.healthy => AppColors.success,
      AccountExpiryLevel.warning => AppColors.warning,
      AccountExpiryLevel.critical ||
      AccountExpiryLevel.expired =>
        AppColors.error,
      AccountExpiryLevel.unlimited => AppColors.accent,
    };
Color accountRemainingColor(Account account,
        {DateTime? now}) =>
    accountExpiryColor(
        AccountExpirySnapshot.forAccount(account, now: now ?? DateTime.now())
            .level);

class AccountExpiryBadge extends StatelessWidget {
  final Account account;
  final bool compact;
  final bool condensed;
  final DateTime Function()? clock;
  const AccountExpiryBadge(
      {super.key,
      required this.account,
      this.compact = false,
      this.condensed = false,
      this.clock});
  @override
  Widget build(BuildContext context) => _ExpiryClock(
      account: account,
      clock: clock,
      builder: (context, expiry) {
        final color = accountExpiryColor(expiry.level);
        final badge = Semantics(
            label: expiry.description,
            child: ExcludeSemantics(
                child: Container(
              key: const ValueKey('account-expiry-badge'),
              padding: EdgeInsets.symmetric(
                  horizontal: compact ? 6 : 9, vertical: compact ? 3 : 5),
              decoration: BoxDecoration(
                  color: AppColors.surface,
                  borderRadius: BorderRadius.circular(8),
                  border: Border.all(color: color.withValues(alpha: 0.6))),
              child: Text(condensed ? expiry.condensedLabel : expiry.shortLabel,
                  maxLines: 1,
                  style: TextStyle(
                      color: color,
                      fontSize: compact ? 11 : 13,
                      fontWeight: FontWeight.w800)),
            )));
        final date = account.expiresAt;
        String two(int value) => value.toString().padLeft(2, '0');
        return Tooltip(
            message: date == null
                ? expiry.description
                : '${expiry.description} · Vence el ${two(date.day)}/${two(date.month)}/${date.year} ${two(date.hour)}:${two(date.minute)}',
            child: badge);
      });
}

/// One top notice for every navigation route; the player keeps its full area.
class AccountExpiryFrame extends StatelessWidget {
  final Account? account;
  final Widget child;
  final bool playbackActive;
  final DateTime Function()? clock;
  const AccountExpiryFrame(
      {super.key,
      this.account,
      required this.child,
      this.playbackActive = false,
      this.clock});
  @override
  Widget build(BuildContext context) {
    if (account == null || playbackActive) return child;
    return _ExpiryClock(
        account: account!,
        clock: clock,
        builder: (context, expiry) {
          final show = expiry.showWarning;
          return Column(children: [
            if (show)
              SafeArea(
                  bottom: false,
                  child: Material(
                      color: AppColors.bg,
                      child: _ExpiryNotice(account: account!, expiry: expiry))),
            Expanded(
                key: const ValueKey('expiry-app-content'),
                child: MediaQuery.removePadding(
                    context: context, removeTop: show, child: child)),
          ]);
        });
  }
}

class _ExpiryNotice extends StatelessWidget {
  final Account account;
  final AccountExpirySnapshot expiry;
  const _ExpiryNotice({required this.account, required this.expiry});
  @override
  Widget build(BuildContext context) {
    final color = accountExpiryColor(expiry.level);
    final expired = expiry.level == AccountExpiryLevel.expired;
    return Container(
        key: const ValueKey('account-expiry-notice'),
        width: double.infinity,
        margin: const EdgeInsets.fromLTRB(14, 8, 14, 8),
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
        decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(14),
            gradient: LinearGradient(
                colors: [color.withValues(alpha: 0.15), AppColors.surface]),
            border: Border.all(color: color.withValues(alpha: 0.65))),
        child: Row(children: [
          Icon(expired ? Icons.error_outline_rounded : Icons.schedule_rounded,
              color: color, size: 28),
          const SizedBox(width: 14),
          Expanded(
              child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                Text(
                    expired
                        ? 'Tu cuenta está vencida'
                        : 'Tu cuenta vence pronto',
                    style: TextStyle(
                        color: color,
                        fontSize: 15,
                        fontWeight: FontWeight.w800)),
                const SizedBox(height: 3),
                Text(
                    expired
                        ? '${account.name} · Revisa tu cuenta.'
                        : '${account.name} · Quedan ${expiry.description}.',
                    style: const TextStyle(
                        color: AppColors.textPrimary,
                        fontSize: 13,
                        height: 1.35)),
              ])),
        ]));
  }
}

class _ExpiryClock extends StatefulWidget {
  final Account account;
  final DateTime Function()? clock;
  final Widget Function(BuildContext, AccountExpirySnapshot) builder;
  const _ExpiryClock(
      {required this.account, required this.builder, this.clock});
  @override
  State<_ExpiryClock> createState() => _ExpiryClockState();
}

class _ExpiryClockState extends State<_ExpiryClock>
    with WidgetsBindingObserver {
  Timer? _timer;
  bool _resumed = true;
  bool _visible = true;
  DateTime get _now => (widget.clock ?? DateTime.now)();
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _visible = TickerMode.valuesOf(context).enabled;
    _schedule();
  }

  @override
  void didUpdateWidget(covariant _ExpiryClock oldWidget) {
    super.didUpdateWidget(oldWidget);
    _schedule();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    _resumed = state == AppLifecycleState.resumed;
    if (_resumed && mounted) setState(() {});
    _schedule();
  }

  void _schedule() {
    _timer?.cancel();
    if (!_resumed || !_visible) return;
    final remaining = widget.account.expiresAt?.difference(_now);
    if (remaining == null || remaining <= Duration.zero) return;
    final delay = remaining < const Duration(minutes: 1)
        ? remaining + const Duration(seconds: 1)
        : const Duration(minutes: 1);
    _timer = Timer(delay, () {
      if (!mounted) return;
      setState(() {});
      _schedule();
    });
  }

  @override
  void dispose() {
    _timer?.cancel();
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => widget.builder(
      context, AccountExpirySnapshot.forAccount(widget.account, now: _now));
}

String lastUpdateShort(DateTime? value) {
  if (value == null) return 'Última actualización: pendiente';
  final now = DateTime.now();
  final local = value.toLocal();
  final sameDay = now.year == local.year &&
      now.month == local.month &&
      now.day == local.day;
  final hour = local.hour.toString().padLeft(2, '0');
  final minute = local.minute.toString().padLeft(2, '0');
  if (sameDay) return 'Última actualización: hoy $hour:$minute';
  final day = local.day.toString().padLeft(2, '0');
  final month = local.month.toString().padLeft(2, '0');
  return 'Última actualización: $day/$month $hour:$minute';
}

class ExpiryWarningController {
  // AccountExpiryFrame now owns the persistent top notice without a modal.
  static Future<void> showIfNeeded(
    BuildContext context,
    Account account,
  ) async {}
}
