import 'models.dart';

enum AccountExpiryLevel { unlimited, healthy, warning, critical, expired }

class AccountExpirySnapshot {
  final Duration? remaining;
  final AccountExpiryLevel level;
  const AccountExpirySnapshot._(this.remaining, this.level);

  factory AccountExpirySnapshot.forAccount(Account account,
      {required DateTime now}) {
    final expiry = account.expiresAt;
    if (expiry == null) {
      return const AccountExpirySnapshot._(null, AccountExpiryLevel.unlimited);
    }
    final remaining = expiry.difference(now);
    return AccountExpirySnapshot._(
        remaining,
        remaining <= Duration.zero
            ? AccountExpiryLevel.expired
            : remaining > const Duration(days: 10)
                ? AccountExpiryLevel.healthy
                : remaining >= const Duration(days: 5)
                    ? AccountExpiryLevel.warning
                    : AccountExpiryLevel.critical);
  }

  bool get showWarning =>
      remaining != null && remaining! <= const Duration(days: 5);
  int get _minutes => (remaining?.inMinutes ?? 0).clamp(0, 0x7fffffff);
  String get shortLabel {
    if (level == AccountExpiryLevel.unlimited) return '∞';
    if (level == AccountExpiryLevel.expired) return 'Vencida';
    final days = _minutes ~/ 1440;
    final hours = (_minutes % 1440) ~/ 60;
    final minutes = _minutes % 60;
    if (days > 0) return '$days d${hours > 0 ? ' $hours h' : ''}';
    if (hours > 0) return '$hours h${minutes > 0 ? ' $minutes min' : ''}';
    return _minutes == 0 ? '<1 min' : '$_minutes min';
  }

  String get description {
    if (level == AccountExpiryLevel.unlimited) {
      return 'Sin fecha de vencimiento';
    }
    if (level == AccountExpiryLevel.expired) return 'Cuenta vencida';
    final days = _minutes ~/ 1440;
    final hours = (_minutes % 1440) ~/ 60;
    final minutes = _minutes % 60;
    final parts = <String>[
      if (days > 0) '$days ${days == 1 ? 'día' : 'días'}',
      if (hours > 0) '$hours ${hours == 1 ? 'hora' : 'horas'}',
      if (days == 0 && minutes > 0)
        '$minutes ${minutes == 1 ? 'minuto' : 'minutos'}',
    ];
    return parts.isEmpty ? 'menos de un minuto' : parts.join(' y ');
  }

  String get condensedLabel {
    if (level == AccountExpiryLevel.expired) return '0d';
    if (remaining == null) return shortLabel;
    if (_minutes >= 1440) return '${_minutes ~/ 1440}d';
    if (_minutes >= 60) return '${_minutes ~/ 60}h';
    return '${_minutes.clamp(1, 59)}m';
  }
}
