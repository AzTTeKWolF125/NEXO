import 'dart:convert';

import 'package:crypto/crypto.dart';

class Account {
  final String name;
  final String baseUrl;
  final String username;
  final String password;
  final String accountType; // xtream | xtream_managed | m3u | local
  final String m3uUrl;
  final String epgUrl;
  final int? expiresAtSeconds;
  final String status;
  final int avatarId;
  final String avatarPath;
  final bool channelsOnly;
  final bool useExactContentIdentity;

  const Account({
    required this.name,
    required this.baseUrl,
    required this.username,
    required this.password,
    this.accountType = 'xtream',
    this.m3uUrl = '',
    this.epgUrl = '',
    this.expiresAtSeconds,
    this.status = '',
    this.avatarId = 0,
    this.avatarPath = '',
    this.channelsOnly = false,
    this.useExactContentIdentity = false,
  });

  bool get isM3u => accountType == 'm3u';
  bool get isLocal => accountType == 'local';
  bool get isXtream =>
      accountType == 'xtream' || accountType == 'xtream_managed';
  bool get isXtreamLocalPreset => accountType == 'xtream_managed';
  DateTime? get expiresAt {
    final seconds = expiresAtSeconds;
    if (seconds == null || seconds <= 0) return null;
    return DateTime.fromMillisecondsSinceEpoch(
      seconds * 1000,
      isUtc: true,
    ).toLocal();
  }

  bool get hasExpiry => expiresAt != null;

  String get accountKey {
    if (useExactContentIdentity && !isLocal) {
      final rawBase = baseUrl.trim();
      final uri =
          Uri.tryParse(rawBase.contains('://') ? rawBase : 'http://$rawBase');
      final identity = isM3u
          ? <Object>['m3u', m3uUrl, epgUrl]
          : uri != null && uri.host.isNotEmpty
              ? <Object>[
                  'xtream',
                  uri.scheme.toLowerCase(),
                  uri.host.toLowerCase(),
                  uri.port,
                  uri.path.replaceAll(RegExp(r'/+$'), ''),
                  username.trim(),
                ]
              : <Object>['xtream', rawBase, username.trim()];
      final fingerprint = sha256.convert(utf8.encode(jsonEncode(identity)));
      return '${isM3u ? 'm3u' : 'xtream'}|exact:$fingerprint';
    }
    if (isM3u) {
      return 'm3u|${m3uUrl.toLowerCase()}|${epgUrl.toLowerCase()}';
    }
    return legacyAccountKey;
  }

  String get legacyAccountKey {
    if (isM3u) {
      return 'm3u|${m3uUrl.toLowerCase()}|${epgUrl.toLowerCase()}';
    }
    return 'xtream|${baseUrl.toLowerCase()}|${username.toLowerCase()}';
  }

  String get continueAccountKey {
    final label = _identityPart(name);
    if (isM3u) {
      return '$accountKey|profile:$label';
    }
    if (isLocal) {
      return 'local|profile:$label';
    }
    return '$accountKey|profile:$label|p:${_stableFingerprint(password)}';
  }

  /// Identificador opaco y estable para enlaces del launcher de Android TV.
  /// Nunca contiene la URL, el usuario ni la contrasena de la cuenta.
  String get launcherAccountId => _stableFingerprint(continueAccountKey);

  Map<String, dynamic> toJson() => {
        'name': name,
        'baseUrl': baseUrl,
        'username': username,
        'password': password,
        'accountType': accountType,
        'm3uUrl': m3uUrl,
        'epgUrl': epgUrl,
        'expiresAtSeconds': expiresAtSeconds,
        'status': status,
        'avatarId': avatarId,
        'avatarPath': avatarPath,
        'channelsOnly': channelsOnly,
        'useExactContentIdentity': useExactContentIdentity,
      };

  factory Account.fromJson(Map<String, dynamic> j) => Account(
        name: j['name'] ?? 'Cuenta',
        baseUrl: j['baseUrl'] ?? '',
        username: j['username'] ?? '',
        password: j['password'] ?? '',
        accountType: j['accountType'] ?? 'xtream',
        m3uUrl: j['m3uUrl'] ?? '',
        epgUrl: j['epgUrl'] ?? '',
        expiresAtSeconds: _parseNullableInt(j['expiresAtSeconds']),
        status: j['status'] ?? '',
        avatarId: _parseAvatarId(j['avatarId']),
        avatarPath: '${j['avatarPath'] ?? ''}',
        channelsOnly: j['channelsOnly'] == true,
        useExactContentIdentity: j['useExactContentIdentity'] == true,
      );

  Account copyWith({
    String? name,
    String? baseUrl,
    String? username,
    String? password,
    String? accountType,
    String? m3uUrl,
    String? epgUrl,
    int? expiresAtSeconds,
    bool clearExpiry = false,
    String? status,
    int? avatarId,
    String? avatarPath,
    bool clearAvatarPath = false,
    bool? channelsOnly,
    bool? useExactContentIdentity,
  }) {
    return Account(
      name: name ?? this.name,
      baseUrl: baseUrl ?? this.baseUrl,
      username: username ?? this.username,
      password: password ?? this.password,
      accountType: accountType ?? this.accountType,
      m3uUrl: m3uUrl ?? this.m3uUrl,
      epgUrl: epgUrl ?? this.epgUrl,
      expiresAtSeconds:
          clearExpiry ? null : (expiresAtSeconds ?? this.expiresAtSeconds),
      status: status ?? this.status,
      avatarId: avatarId ?? this.avatarId,
      avatarPath: clearAvatarPath ? '' : (avatarPath ?? this.avatarPath),
      channelsOnly: channelsOnly ?? this.channelsOnly,
      useExactContentIdentity:
          useExactContentIdentity ?? this.useExactContentIdentity,
    );
  }

  Account withUserInfo(Map<String, dynamic> info) {
    final userInfo = info['user_info'] is Map
        ? Map<String, dynamic>.from(info['user_info'])
        : <String, dynamic>{};
    final expiry = _parseNullableInt(userInfo['exp_date'] ?? info['exp_date']);
    final nextStatus = '${userInfo['status'] ?? info['status'] ?? status}';
    return copyWith(
      expiresAtSeconds: expiry,
      clearExpiry: expiry == null,
      status: nextStatus,
    );
  }
}

int _parseAvatarId(dynamic value) {
  if (value is int) return value.clamp(0, 7);
  return (int.tryParse('$value') ?? 0).clamp(0, 7);
}

int? _parseNullableInt(dynamic value) {
  if (value == null) return null;
  if (value is int) return value > 0 ? value : null;
  final parsed = int.tryParse('$value');
  if (parsed == null || parsed <= 0) return null;
  return parsed;
}

String _identityPart(String value) {
  final normalized = value.trim().toLowerCase();
  if (normalized.isEmpty) return 'default';
  return base64Url.encode(utf8.encode(normalized)).replaceAll('=', '');
}

String _stableFingerprint(String value) {
  var hash = 0x811c9dc5;
  for (final unit in utf8.encode(value)) {
    hash ^= unit;
    hash = (hash * 0x01000193) & 0xffffffff;
  }
  return hash.toRadixString(16).padLeft(8, '0');
}

class WatchedItem {
  final String id;
  final String title;
  final String imageUrl;
  final String streamUrl;
  final String type; // 'live' | 'vod' | 'series'
  final DateTime watchedAt;
  final int progressSeconds;
  final int durationSeconds;
  final String? parentId; // series_id para episodios
  final String? parentTitle; // nombre de la serie
  final String? accountKey;
  final bool completed;

  const WatchedItem({
    required this.id,
    required this.title,
    required this.imageUrl,
    required this.streamUrl,
    required this.type,
    required this.watchedAt,
    this.progressSeconds = 0,
    this.durationSeconds = 0,
    this.parentId,
    this.parentTitle,
    this.accountKey,
    this.completed = false,
  });

  double get progress => durationSeconds > 0
      ? (progressSeconds / durationSeconds).clamp(0.0, 1.0)
      : 0;

  Map<String, dynamic> toJson() => {
        'id': id,
        'title': title,
        'imageUrl': imageUrl,
        'streamUrl': streamUrl,
        'type': type,
        'watchedAt': watchedAt.toIso8601String(),
        'progressSeconds': progressSeconds,
        'durationSeconds': durationSeconds,
        'parentId': parentId,
        'parentTitle': parentTitle,
        'accountKey': accountKey,
        'completed': completed,
      };

  factory WatchedItem.fromJson(Map<String, dynamic> j) => WatchedItem(
        id: j['id'] ?? '',
        title: j['title'] ?? '',
        imageUrl: j['imageUrl'] ?? '',
        streamUrl: j['streamUrl'] ?? '',
        type: j['type'] ?? 'vod',
        watchedAt: DateTime.tryParse(j['watchedAt'] ?? '') ?? DateTime.now(),
        progressSeconds: j['progressSeconds'] ?? 0,
        durationSeconds: j['durationSeconds'] ?? 0,
        parentId: j['parentId'],
        parentTitle: j['parentTitle'],
        accountKey: j['accountKey'],
        completed: j['completed'] ?? false,
      );

  WatchedItem copyWith({
    String? title,
    String? imageUrl,
    String? streamUrl,
    DateTime? watchedAt,
    int? progressSeconds,
    int? durationSeconds,
    String? parentId,
    String? parentTitle,
    String? accountKey,
    bool? completed,
  }) {
    return WatchedItem(
      id: id,
      title: title ?? this.title,
      imageUrl: imageUrl ?? this.imageUrl,
      streamUrl: streamUrl ?? this.streamUrl,
      type: type,
      watchedAt: watchedAt ?? this.watchedAt,
      progressSeconds: progressSeconds ?? this.progressSeconds,
      durationSeconds: durationSeconds ?? this.durationSeconds,
      parentId: parentId ?? this.parentId,
      parentTitle: parentTitle ?? this.parentTitle,
      accountKey: accountKey ?? this.accountKey,
      completed: completed ?? this.completed,
    );
  }
}

class WatchLaterItem {
  final String id;
  final String title;
  final String imageUrl;
  final String type; // 'vod' | 'series'
  final String accountKey;
  final String categoryId;
  final String containerExtension;
  final String rating;
  final DateTime addedAt;

  const WatchLaterItem({
    required this.id,
    required this.title,
    required this.imageUrl,
    required this.type,
    required this.accountKey,
    this.categoryId = '',
    this.containerExtension = '',
    this.rating = '',
    required this.addedAt,
  });

  Map<String, dynamic> toJson() => {
        'id': id,
        'title': title,
        'imageUrl': imageUrl,
        'type': type,
        'accountKey': accountKey,
        'categoryId': categoryId,
        'containerExtension': containerExtension,
        'rating': rating,
        'addedAt': addedAt.toIso8601String(),
      };

  factory WatchLaterItem.fromJson(Map<String, dynamic> json) => WatchLaterItem(
        id: '${json['id'] ?? ''}',
        title: '${json['title'] ?? ''}',
        imageUrl: '${json['imageUrl'] ?? ''}',
        type: '${json['type'] ?? 'vod'}',
        accountKey: '${json['accountKey'] ?? ''}',
        categoryId: '${json['categoryId'] ?? ''}',
        containerExtension: '${json['containerExtension'] ?? ''}',
        rating: '${json['rating'] ?? ''}',
        addedAt:
            DateTime.tryParse('${json['addedAt'] ?? ''}') ?? DateTime.now(),
      );
}

class EpgEntry {
  final String title;
  final String description;
  final DateTime start;
  final DateTime end;

  const EpgEntry({
    required this.title,
    required this.description,
    required this.start,
    required this.end,
  });

  bool get isLive =>
      DateTime.now().isAfter(start) && DateTime.now().isBefore(end);

  double get progress {
    if (!isLive) return 0;
    final total = end.difference(start).inSeconds;
    final elapsed = DateTime.now().difference(start).inSeconds;
    return total > 0 ? (elapsed / total).clamp(0.0, 1.0) : 0;
  }

  factory EpgEntry.fromJson(Map<String, dynamic> j) {
    final startTs = j['start'] ?? j['start_timestamp'];
    final endTs = j['end'] ?? j['stop_timestamp'] ?? j['end_timestamp'];
    final rawTitle = (j['title'] ?? j['name'] ?? 'Sin titulo').toString();
    final rawDesc = (j['description'] ?? j['desc'] ?? '').toString();

    return EpgEntry(
      title: _decodeMaybeBase64(rawTitle),
      description: _decodeMaybeBase64(rawDesc),
      start: _parseDate(startTs),
      end: _parseDate(endTs),
    );
  }

  static DateTime _parseDate(dynamic val) {
    if (val == null) return DateTime.now();
    if (val is int) return DateTime.fromMillisecondsSinceEpoch(val * 1000);

    final str = val.toString().trim();
    if (str.isEmpty) return DateTime.now();

    final unix = int.tryParse(str);
    if (unix != null && unix > 0) {
      return DateTime.fromMillisecondsSinceEpoch(unix * 1000);
    }

    final normalized = str.contains(' ') ? str.replaceFirst(' ', 'T') : str;
    return DateTime.tryParse(normalized) ?? DateTime.now();
  }

  static String _decodeMaybeBase64(String value) {
    final candidate = value.trim();
    if (candidate.isEmpty) return candidate;

    final isB64Like = RegExp(r'^[A-Za-z0-9+/=]+$').hasMatch(candidate);
    if (!isB64Like || candidate.length % 4 != 0) return value;

    try {
      return utf8.decode(base64Decode(candidate));
    } catch (_) {
      return value;
    }
  }
}
