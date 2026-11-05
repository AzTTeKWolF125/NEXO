import 'dart:async';
import 'dart:convert';
import 'dart:developer' as developer;
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/scheduler.dart';
import 'package:path_provider/path_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../config/app_build_config.dart';
import '../config/device_mode.dart';
import '../models/models.dart';
import '../services/api_service.dart';
import '../services/account_avatar_storage.dart';
import '../services/artwork_prefetch_service.dart';
import '../services/content_cache_store.dart';
import '../services/secure_account_storage.dart';

class ContentRefreshStatus {
  final String scope;
  final String accountKey;
  final bool manual;
  final String message;
  final DateTime startedAt;

  const ContentRefreshStatus({
    required this.scope,
    required this.accountKey,
    required this.manual,
    required this.message,
    required this.startedAt,
  });

  ContentRefreshStatus copyWith({String? message}) {
    return ContentRefreshStatus(
      scope: scope,
      accountKey: accountKey,
      manual: manual,
      message: message ?? this.message,
      startedAt: startedAt,
    );
  }
}

class AppState extends ChangeNotifier {
  bool _disposed = false;
  List<Account> _accounts = [];
  int _activeAccountIndex = 0;

  List<Account> get accounts => _accounts;

  Account? get activeAccount {
    if (_accounts.isEmpty || _activeAccountIndex < 0) return null;
    return _accounts[_activeAccountIndex.clamp(0, _accounts.length - 1)];
  }

  List<WatchedItem> _watchHistory = [];
  List<WatchedItem> get watchHistory => _watchHistory;
  List<WatchLaterItem> _watchLater = [];
  List<WatchLaterItem> get watchLater => List.unmodifiable(_watchLater);
  String? get activeAccountKey => activeAccount?.accountKey;
  String? get activeContinueAccountKey => activeAccount?.continueAccountKey;

  final Map<String, List> _cache = {};
  final Map<String, DateTime> _cacheTime = {};
  final Set<String> _dirtyCacheKeys = <String>{};
  Timer? _cacheSaveDebounce;
  Future<void> _cacheSaveQueue = Future<void>.value();
  final ContentCacheStore _contentCacheStore = ContentCacheStore.instance;
  Future<void>? _persistentCacheLoadFuture;
  bool _persistentCacheLoaded = false;
  int _cacheRevision = 0;
  static const List<String> _contentCacheNames = [
    'live_cats',
    'live_streams',
    'vod_cats',
    'vod_streams',
    'series_cats',
    'series',
  ];

  final Map<String, Set<String>> _favoritesByKey = {};
  final Set<String> _removedContinueKeys = {};
  bool _catalogNotificationScheduled = false;
  static const _sessionValidationTtl = Duration(hours: 1);

  int _autoRefreshMinutes = 24 * 60;
  DateTime? _lastContentRefresh;
  final Map<String, DateTime> _lastContentRefreshByAccount = {};
  String _lastContentRefreshScope = '';
  bool _lastContentRefreshManual = false;
  String _lastContentRefreshMessage = '';
  DateTime? _lastCacheCleanup;
  String _uiMode = 'auto';
  bool _activeSessionAuthorized = true;
  String? _activeSessionMessage;
  DateTime? _lastSessionValidation;
  final Map<String, DateTime> _lastSessionValidationByAccount = {};
  bool _validatingActiveAccount = false;
  int _sessionValidationGeneration = 0;
  bool _playbackActive = false;
  final Map<String, ContentRefreshStatus> _contentRefreshStatusByScope = {};
  bool _contentRefreshNotificationScheduled = false;

  bool _parentalEnabled = false;
  String _parentalPin = '';

  int get autoRefreshMinutes => _autoRefreshMinutes;
  int get autoRefreshHours =>
      (_autoRefreshMinutes / 60).round().clamp(1, 48).toInt();
  Duration get autoRefreshInterval => Duration(minutes: _autoRefreshMinutes);
  String get autoRefreshLabel {
    if (_autoRefreshMinutes < 60) return '${_autoRefreshMinutes}m';
    if (_autoRefreshMinutes % 60 != 0) return '${_autoRefreshMinutes}m';
    final hours = _autoRefreshMinutes ~/ 60;
    return '${hours}h';
  }

  DateTime? get lastContentRefresh => _lastContentRefresh;
  String get lastContentRefreshScope => _lastContentRefreshScope;
  bool get lastContentRefreshWasManual => _lastContentRefreshManual;
  String get lastContentRefreshMessage => _lastContentRefreshMessage;
  DateTime? get lastContentRefreshForActiveAccount {
    final key = activeAccountKey;
    if (key == null) return _lastContentRefresh;
    return _lastContentRefreshByAccount[key] ?? _lastContentRefresh;
  }

  DateTime? get lastCacheCleanup => _lastCacheCleanup;
  String get uiMode => _uiMode;
  bool get parentalEnabled => _parentalEnabled;
  bool get hasParentalPin => _parentalPin.isNotEmpty;
  bool get activeSessionAuthorized => _activeSessionAuthorized;
  String? get activeSessionMessage => _activeSessionMessage;
  bool get playbackActive => _playbackActive;
  bool get isRefreshingContent =>
      _contentRefreshStatusByScope.values.any(_isStatusForActiveAccount);

  ContentRefreshStatus? get activeContentRefreshStatus {
    const order = ['live', 'vod', 'series'];
    for (final scope in order) {
      final status = _contentRefreshStatusByScope[scope];
      if (_isStatusForActiveAccount(status)) return status;
    }
    for (final status in _contentRefreshStatusByScope.values) {
      if (_isStatusForActiveAccount(status)) return status;
    }
    return null;
  }

  bool isRefreshingContentScope(String scope) {
    return _isStatusForActiveAccount(_contentRefreshStatusByScope[scope]);
  }

  void setPlaybackActive(bool value) {
    if (_playbackActive == value) return;
    _playbackActive = value;
    // La precarga de caratulas se detiene mientras hay reproduccion para no
    // competir por ancho de banda con el stream, y continua al salir.
    ArtworkPrefetchService.instance.setPlaybackActive(value);
    notifyListeners();
  }

  void _notifyPlaybackSensitiveUi() {
    if (_playbackActive) {
      // Catalog routes remain mounted below the full-screen player. Rebuilding
      // them for history/progress updates repopulates decoded posters every ten
      // seconds and can make Android TV kill the process for memory pressure.
      return;
    }
    notifyListeners();
  }

  String? contentRefreshMessageFor(String scope) {
    final status = _contentRefreshStatusByScope[scope];
    if (!_isStatusForActiveAccount(status)) return null;
    return status!.message;
  }

  bool _isStatusForActiveAccount(ContentRefreshStatus? status) {
    final accountKey = activeAccountKey;
    return status != null &&
        accountKey != null &&
        status.accountKey == accountKey;
  }

  static final List<String> _adultKeywords = [
    'adult',
    '+18',
    '18+',
    'xxx',
    'porn',
    'sexo',
    'erotic',
    'hustler',
    'playboy',
    'venus',
    'redlight',
    'private',
    'hot',
  ];

  List? getCache(String key, {bool allowExpired = false}) {
    final t = _cacheTime[key];
    if (allowExpired ||
        (t != null && DateTime.now().difference(t) < _cacheTtlForKey(key))) {
      return _cache[key];
    }
    return null;
  }

  bool isCacheFresh(String key) {
    final t = _cacheTime[key];
    return t != null && DateTime.now().difference(t) < _cacheTtlForKey(key);
  }

  void setCache(String key, List data, {bool scheduleSave = true}) {
    _cache[key] = data;
    _cacheTime[key] = DateTime.now();
    _dirtyCacheKeys.add(key);
    _cacheRevision++;
    if (scheduleSave) {
      _scheduleCacheSave();
    }
  }

  String _cacheStoreScopeForKey(String key) {
    if (key.startsWith('content|')) {
      final parts = key.split('|');
      return parts.length >= 3 ? parts.sublist(2).join('|') : key;
    }
    return key.contains('|') ? key.split('|').last : key;
  }

  String _cacheStoreAccountForKey(String key) {
    if (key.startsWith('content|')) {
      final parts = key.split('|');
      return parts.length >= 2 ? parts[1] : '';
    }
    return '';
  }

  String contentCacheKey(Account account, String name) {
    final token =
        base64Url.encode(utf8.encode(account.accountKey)).replaceAll('=', '');
    return 'content|$token|$name';
  }

  String _contentCacheKeyForRawAccountKey(String accountKey, String name) {
    final token = base64Url.encode(utf8.encode(accountKey)).replaceAll('=', '');
    return 'content|$token|$name';
  }

  List? getAccountCache(
    Account account,
    String name, {
    bool allowExpired = false,
  }) {
    final key = contentCacheKey(account, name);
    final current = getCache(key, allowExpired: allowExpired);
    if (current != null) return current;
    // Exact identities opt out of ambiguous case-folded and username-only caches.
    if (account.useExactContentIdentity) return null;

    final legacyAccountKey = account.legacyAccountKey;
    if (legacyAccountKey != account.accountKey) {
      final legacyScoped = getCache(
        _contentCacheKeyForRawAccountKey(legacyAccountKey, name),
        allowExpired: allowExpired,
      );
      if (legacyScoped != null) {
        setAccountCache(account, name, legacyScoped);
        return legacyScoped;
      }
    }

    if (_canUseLegacyCache(account)) {
      final legacyKey = _legacyContentCacheKey(account, name);
      final legacy = getCache(legacyKey, allowExpired: allowExpired);
      if (legacy != null) {
        setCache(key, legacy);
        return legacy;
      }
    }
    return null;
  }

  void setAccountCache(
    Account account,
    String name,
    List data, {
    bool scheduleSave = true,
  }) {
    setCache(contentCacheKey(account, name), data, scheduleSave: scheduleSave);
    if (name.startsWith('vod_info_') || name.startsWith('series_info_')) {
      _trimDetailCache(account);
    }
    if (name == 'live_streams' || name == 'vod_streams' || name == 'series') {
      _scheduleCatalogNotification();
    }
  }

  void _scheduleCatalogNotification() {
    if (_catalogNotificationScheduled) return;
    _catalogNotificationScheduled = true;
    scheduleMicrotask(() {
      _catalogNotificationScheduled = false;
      notifyListeners();
    });
  }

  bool isAccountCacheFresh(Account account, String name) {
    return isCacheFresh(contentCacheKey(account, name));
  }

  String _legacyContentCacheKey(Account account, String name) {
    return '${name}_${account.username}';
  }

  bool _canUseLegacyCache(Account account) {
    if (account.username.isEmpty) return false;
    return _accounts
            .where((candidate) => candidate.username == account.username)
            .length <=
        1;
  }

  void _trimDetailCache(Account account) {
    final prefix = contentCacheKey(account, '');
    final detailKeys = _cache.keys
        .where(
          (key) =>
              key.startsWith(prefix) &&
              (key.contains('|vod_info_') || key.contains('|series_info_')),
        )
        .toList()
      ..sort(
        (a, b) =>
            (_cacheTime[b] ?? DateTime.fromMillisecondsSinceEpoch(0)).compareTo(
          _cacheTime[a] ?? DateTime.fromMillisecondsSinceEpoch(0),
        ),
      );
    final removedKeys = detailKeys.skip(30).toList(growable: false);
    for (final key in removedKeys) {
      _cache.remove(key);
      _cacheTime.remove(key);
      _dirtyCacheKeys.remove(key);
    }
    unawaited(_contentCacheStore.deleteKeys(removedKeys));
  }

  Future<void> _purgeAccountContentCache(Account account) async {
    final prefix = contentCacheKey(account, '');
    final legacyPrefix = account.useExactContentIdentity ||
            account.legacyAccountKey == account.accountKey
        ? ''
        : _contentCacheKeyForRawAccountKey(account.legacyAccountKey, '');
    final keys = _cache.keys
        .where(
          (key) =>
              key.startsWith(prefix) ||
              (legacyPrefix.isNotEmpty && key.startsWith(legacyPrefix)) ||
              _contentCacheNames.any(
                (name) => key == _legacyContentCacheKey(account, name),
              ),
        )
        .toList();
    for (final key in keys) {
      _cache.remove(key);
      _cacheTime.remove(key);
      _dirtyCacheKeys.remove(key);
    }
    unawaited(_contentCacheStore.deleteByPrefix(prefix));
    if (legacyPrefix.isNotEmpty) {
      unawaited(_contentCacheStore.deleteByPrefix(legacyPrefix));
    }
    _cacheRevision++;
  }

  Future<void> _migrateAccountContentCache(Account from, Account to) async {
    if (from.accountKey == to.accountKey) return;
    for (final name in _contentCacheNames) {
      final fromKey = contentCacheKey(from, name);
      final toKey = contentCacheKey(to, name);
      final legacyFromKey = _legacyContentCacheKey(from, name);
      final data = _cache[fromKey] ?? _cache[legacyFromKey];
      if (data == null) continue;
      _cache[toKey] = data;
      _cacheTime[toKey] =
          _cacheTime[fromKey] ?? _cacheTime[legacyFromKey] ?? DateTime.now();
      _dirtyCacheKeys.add(toKey);
      _cache.remove(fromKey);
      _cacheTime.remove(fromKey);
      _dirtyCacheKeys.remove(fromKey);
      _cache.remove(legacyFromKey);
      _cacheTime.remove(legacyFromKey);
      _dirtyCacheKeys.remove(legacyFromKey);
    }
    _cacheRevision++;
    _scheduleCacheSave();
  }

  void clearCache({bool notify = true}) {
    _cacheSaveDebounce?.cancel();
    _cache.clear();
    _cacheTime.clear();
    _dirtyCacheKeys.clear();
    _cacheRevision++;
    unawaited(_queueCacheDeletion());
    if (notify) {
      notifyListeners();
    }
  }

  Duration _cacheTtlForKey(String key) {
    final name = key.contains('|') ? key.split('|').last : key;
    if (name.startsWith('live_')) return const Duration(hours: 12);
    if (name.startsWith('vod_')) return const Duration(hours: 24);
    if (name == 'series' || name.startsWith('series_')) {
      return const Duration(hours: 48);
    }
    if (name.startsWith('user_info_')) return const Duration(hours: 6);
    return autoRefreshInterval;
  }

  Future<void> load({bool loadPersistentCache = true}) async {
    final prefs = await SharedPreferences.getInstance();

    final legacyAccountsJson = prefs.getString('accounts');
    final secureAccountsJson = await SecureAccountStorage.readAccounts();
    final accountsJson = _validAccountsJson(secureAccountsJson)
        ? secureAccountsJson
        : legacyAccountsJson;
    if (accountsJson != null) {
      final decoded = _decodeJson(accountsJson);
      if (decoded is List) {
        _accounts = decoded
            .whereType<Map>()
            .map((e) => Account.fromJson(Map<String, dynamic>.from(e)))
            .where(
              (account) =>
                  AppBuildConfig.allowsAccountType(account.accountType),
            )
            .toList();
      }
    }
    if (_accounts.isNotEmpty && secureAccountsJson != accountsJson) {
      final migrated = await SecureAccountStorage.writeAccounts(accountsJson!);
      if (migrated) {
        await prefs.remove('accounts');
        developer.log(
          'accounts_migrated count=${_accounts.length}',
          name: 'NexoSecurity',
        );
      }
    } else if (_validAccountsJson(secureAccountsJson) &&
        legacyAccountsJson != null) {
      await prefs.remove('accounts');
    }

    final savedActiveIndex = prefs.getInt('activeAccountIndex') ?? 0;
    _activeAccountIndex = _accounts.isEmpty
        ? -1
        : savedActiveIndex < 0
            ? -1
            : savedActiveIndex.clamp(0, _accounts.length - 1);

    final historyJson = prefs.getString('watchHistory');
    if (historyJson != null) {
      final decoded = _decodeJson(historyJson);
      if (decoded is List) {
        _watchHistory = decoded
            .whereType<Map>()
            .map((e) => WatchedItem.fromJson(Map<String, dynamic>.from(e)))
            .take(300)
            .toList();
      }
    }
    _migrateContinueHistoryAccountKeys();

    final watchLaterJson = prefs.getString('watchLater');
    if (watchLaterJson != null) {
      final decoded = _decodeJson(watchLaterJson);
      if (decoded is List) {
        _watchLater = decoded
            .whereType<Map>()
            .map(
              (entry) =>
                  WatchLaterItem.fromJson(Map<String, dynamic>.from(entry)),
            )
            .where(
              (item) =>
                  item.id.isNotEmpty &&
                  item.title.isNotEmpty &&
                  (item.type == 'vod' || item.type == 'series'),
            )
            .take(200)
            .toList();
      }
    }

    final favoritesJson = prefs.getString('favoritesByKey');
    if (favoritesJson != null) {
      final decoded = _decodeJson(favoritesJson);
      if (decoded is Map) {
        _favoritesByKey
          ..clear()
          ..addAll(
            decoded.map((k, v) {
              final list = v is List ? v.map((e) => '$e').toSet() : <String>{};
              return MapEntry('$k', list);
            }),
          );
      }
    }

    final removedContinueJson = prefs.getString('removedContinueKeys');
    if (removedContinueJson != null) {
      final decoded = _decodeJson(removedContinueJson);
      if (decoded is List) {
        _removedContinueKeys
          ..clear()
          ..addAll(decoded.map((e) => '$e'));
      }
    }

    _autoRefreshMinutes = (prefs.getInt('autoRefreshMinutes') ??
            ((prefs.getInt('autoRefreshHours') ?? 24) * 60))
        .clamp(30, 48 * 60)
        .toInt();

    final lastRefresh = prefs.getString('lastContentRefresh');
    if (lastRefresh != null) {
      _lastContentRefresh = DateTime.tryParse(lastRefresh);
    }
    _lastContentRefreshScope = prefs.getString('lastContentRefreshScope') ?? '';
    _lastContentRefreshManual =
        prefs.getBool('lastContentRefreshManual') ?? false;
    _lastContentRefreshMessage =
        prefs.getString('lastContentRefreshMessage') ?? '';

    final accountRefreshJson = prefs.getString('lastContentRefreshByAccount');
    if (accountRefreshJson != null) {
      final decoded = _decodeJson(accountRefreshJson);
      if (decoded is Map) {
        for (final entry in decoded.entries) {
          final parsed = DateTime.tryParse('${entry.value}');
          if (parsed != null) {
            _lastContentRefreshByAccount['${entry.key}'] = parsed;
          }
        }
      }
    }

    final sessionValidationJson = prefs.getString(
      'lastSessionValidationByAccount',
    );
    if (sessionValidationJson != null) {
      final decoded = _decodeJson(sessionValidationJson);
      if (decoded is Map) {
        for (final entry in decoded.entries) {
          final parsed = DateTime.tryParse('${entry.value}');
          if (parsed != null) {
            _lastSessionValidationByAccount['${entry.key}'] = parsed;
          }
        }
      }
    }

    final lastCleanup = prefs.getString('lastCacheCleanup');
    if (lastCleanup != null) {
      _lastCacheCleanup = DateTime.tryParse(lastCleanup);
    }

    _uiMode = prefs.getString('uiMode') ?? 'auto';
    DeviceMode.setUiMode(DeviceMode.parseUiMode(_uiMode));

    _parentalEnabled = prefs.getBool('parentalEnabled') ?? false;
    _parentalPin = prefs.getString('parentalPin') ?? '';
    _activeSessionAuthorized = true;
    _activeSessionMessage = null;
    _lastSessionValidation = activeAccount == null
        ? null
        : _lastSessionValidationByAccount[activeAccount!.accountKey];
    _validatingActiveAccount = false;

    if (loadPersistentCache) {
      await hydratePersistentCache();
    }

    notifyListeners();
  }

  Future<void> hydratePersistentCache() {
    if (_persistentCacheLoaded) return Future<void>.value();
    final inFlight = _persistentCacheLoadFuture;
    if (inFlight != null) return inFlight;
    final operation = () async {
      await _loadPersistentCache();
      _persistentCacheLoaded = true;
      if (!_disposed) _notifyContentRefresh();
    }();
    _persistentCacheLoadFuture = operation;
    return operation.whenComplete(() {
      if (identical(_persistentCacheLoadFuture, operation)) {
        _persistentCacheLoadFuture = null;
      }
    });
  }

  dynamic _decodeJson(String source) {
    try {
      return jsonDecode(source);
    } catch (_) {
      return null;
    }
  }

  bool _validAccountsJson(String? source) {
    if (source == null || source.isEmpty) return false;
    return _decodeJson(source) is List;
  }

  Future<File> _cacheFile() async {
    final dir = await getApplicationDocumentsDirectory();
    return File('${dir.path}/nexo_content_cache.json');
  }

  Future<File> _legacyCacheFile() async {
    final dir = await getApplicationSupportDirectory();
    return File('${dir.path}/nexo_content_cache.json');
  }

  Future<void> _loadPersistentCache() async {
    var shouldRewriteCompressed = false;
    var loadedIsar = false;

    bool adopt(StoredContentCacheValue entry) {
      if (!entry.key.startsWith('content|') &&
          !_contentCacheNames.contains(entry.key)) {
        return false;
      }
      final value = entry.value;
      if (value is List) {
        loadedIsar = true;
        final currentTime = _cacheTime[entry.key];
        // A network/manual update may finish during asynchronous hydration.
        // Never replace newer RAM content with an older disk snapshot.
        if (!_cache.containsKey(entry.key) ||
            (!_dirtyCacheKeys.contains(entry.key) &&
                (currentTime == null || entry.savedAt.isAfter(currentTime)))) {
          _cache[entry.key] = value;
          _cacheTime[entry.key] = entry.savedAt;
          return true;
        }
      }
      return false;
    }

    try {
      final priorityKeys = <String>{};
      final active = activeAccount;
      if (active != null) {
        // Publish each usable section before reading saved episode details and
        // other accounts. Two reads at a time also bound startup RAM pressure.
        for (final names in const [
          ['live_cats', 'live_streams'],
          ['vod_cats', 'vod_streams'],
          ['series_cats', 'series'],
        ]) {
          final keys =
              names.map((name) => contentCacheKey(active, name)).toList();
          priorityKeys.addAll(keys);
          final values = await Future.wait(keys.map(_contentCacheStore.read));
          var changed = false;
          for (final value in values) {
            if (value != null && adopt(value)) changed = true;
          }
          if (changed && !_disposed) _notifyContentRefresh();
        }
      }
      final stored = await _contentCacheStore.loadAll(skipKeys: priorityKeys);
      for (final entry in stored) {
        adopt(entry);
      }
    } catch (_) {
      loadedIsar = false;
    }
    if (loadedIsar) return;

    Future<Map?> readPayload(File file) async {
      try {
        if (!await file.exists()) return null;
        final bytes = await file.readAsBytes();
        final isGzip =
            bytes.length >= 2 && bytes[0] == 0x1f && bytes[1] == 0x8b;
        if (!isGzip) shouldRewriteCompressed = true;
        // An upgrade may still have one large compressed legacy catalog.
        return await compute(_decodeLegacyContentCache, bytes);
      } catch (_) {
        return null;
      }
    }

    final adoptedLegacyKeys = <String>{};
    try {
      final file = await _cacheFile();
      var decoded = await readPayload(file);
      final loadedCurrent = decoded != null;
      decoded ??= await readPayload(File('${file.path}.bak'));
      decoded ??= await readPayload(await _legacyCacheFile());
      if (decoded == null) return;

      final data = decoded['data'];
      final times = decoded['times'];
      if (data is Map) {
        for (final entry in data.entries) {
          final key = '${entry.key}';
          final savedAt =
              times is Map ? DateTime.tryParse('${times[key]}') : null;
          if (adopt(StoredContentCacheValue(
            key: key,
            accountKey: _cacheStoreAccountForKey(key),
            scope: _cacheStoreScopeForKey(key),
            savedAt: savedAt ?? DateTime(2000),
            value: entry.value,
          ))) {
            adoptedLegacyKeys.add(key);
          }
        }
      }
      if (loadedCurrent) {
        unawaited(_cleanupCacheDuplicates(file));
      }
      _dirtyCacheKeys.addAll(adoptedLegacyKeys);
      if (adoptedLegacyKeys.isNotEmpty) _scheduleCacheSave();
    } catch (_) {
      // Si el archivo local se corrompe, la app puede volver a poblar cache.
    } finally {
      if (shouldRewriteCompressed && adoptedLegacyKeys.isNotEmpty) {
        _dirtyCacheKeys.addAll(adoptedLegacyKeys);
        _scheduleCacheSave();
      }
    }
  }

  void _scheduleCacheSave() {
    _cacheSaveDebounce?.cancel();
    _cacheSaveDebounce = Timer(const Duration(milliseconds: 600), () {
      unawaited(_savePersistentCache());
    });
  }

  Future<void> flushPersistentCache() async {
    _cacheSaveDebounce?.cancel();
    await _savePersistentCache();
  }

  Future<void> _savePersistentCache() {
    final queued = _cacheSaveQueue.then((_) => _performSavePersistentCache());
    _cacheSaveQueue = queued.catchError((_) {});
    return queued;
  }

  Future<void> _performSavePersistentCache() async {
    if (_dirtyCacheKeys.isEmpty) {
      return;
    }
    final revision = _cacheRevision;
    final dirtyKeys = _dirtyCacheKeys.toList(growable: false);
    final isarSaved = await _savePersistentCacheToIsar(dirtyKeys);
    if (isarSaved) {
      try {
        final file = await _cacheFile();
        await _cleanupCacheDuplicates(file);
      } catch (_) {}
      if (revision == _cacheRevision) {
        _dirtyCacheKeys.removeAll(dirtyKeys);
      }
      return;
    }
    try {
      final file = await _cacheFile();
      await file.parent.create(recursive: true);
      final payload = {
        'data': _cache,
        'times': _cacheTime.map(
          (key, value) => MapEntry(key, value.toIso8601String()),
        ),
      };
      final tmp = File('${file.path}.tmp');
      final bak = File('${file.path}.bak');
      final encoded = utf8.encode(jsonEncode(payload));
      final compressed = GZipCodec(level: 4).encode(encoded);
      await tmp.writeAsBytes(compressed, flush: true);
      if (await file.exists()) {
        try {
          await file.copy(bak.path);
        } catch (_) {}
      }
      await tmp.rename(file.path);
      // El temporal + rename atomico protege la escritura. Conservamos el
      // respaldo solo mientras se reemplaza el archivo para no duplicar varios
      // MB de catalogo en cada cuenta.
      await _cleanupCacheDuplicates(file);
      if (revision == _cacheRevision) {
        _dirtyCacheKeys.removeAll(dirtyKeys);
      }
    } catch (_) {
      // No bloqueamos UI si el disco no acepta el cache.
    }
  }

  Future<bool> _savePersistentCacheToIsar(Iterable<String> dirtyKeys) async {
    try {
      final entries = dirtyKeys
          .where(_cache.containsKey)
          .map((key) => MapEntry(key, _cache[key]!))
          .map((entry) {
        return StoredContentCacheValue(
          key: entry.key,
          accountKey: _cacheStoreAccountForKey(entry.key),
          scope: _cacheStoreScopeForKey(entry.key),
          savedAt: _cacheTime[entry.key] ?? DateTime.now(),
          value: entry.value,
        );
      }).toList(growable: false);
      await _contentCacheStore.putMany(entries);
      return true;
    } catch (_) {
      return false;
    }
  }

  Future<void> _cleanupCacheDuplicates(File current) async {
    try {
      final legacy = await _legacyCacheFile();
      final candidates = [
        File('${current.path}.bak'),
        File('${current.path}.tmp'),
        if (legacy.path != current.path) legacy,
        if (legacy.path != current.path) File('${legacy.path}.bak'),
        if (legacy.path != current.path) File('${legacy.path}.tmp'),
      ];
      for (final file in candidates) {
        if (await file.exists()) await file.delete();
      }
    } catch (_) {
      // La limpieza de duplicados no debe invalidar el cache ya guardado.
    }
  }

  Future<void> _queueCacheDeletion() {
    final queued = _cacheSaveQueue.then((_) => _deleteCacheFiles());
    _cacheSaveQueue = queued.catchError((_) {});
    return queued;
  }

  Future<void> _deleteCacheFiles() async {
    await _contentCacheStore.deleteAll();
    final files = <File>[];
    try {
      final current = await _cacheFile();
      final legacy = await _legacyCacheFile();
      files.addAll([
        current,
        File('${current.path}.bak'),
        File('${current.path}.tmp'),
        legacy,
        File('${legacy.path}.bak'),
        File('${legacy.path}.tmp'),
      ]);
    } catch (_) {
      return;
    }
    for (final file in files) {
      try {
        if (await file.exists()) await file.delete();
      } catch (_) {}
    }
  }

  @override
  void dispose() {
    _disposed = true;
    _cacheSaveDebounce?.cancel();
    unawaited(_savePersistentCache());
    super.dispose();
  }

  Future<void> _saveAccounts() async {
    final prefs = await SharedPreferences.getInstance();
    final accountsJson = jsonEncode(_accounts.map((e) => e.toJson()).toList());
    final secured = await SecureAccountStorage.writeAccounts(accountsJson);
    if (secured) {
      await prefs.remove('accounts');
    } else {
      // Fallback para plataformas sin almacen seguro disponible.
      await prefs.setString('accounts', accountsJson);
      developer.log(
        'secure_storage_unavailable fallback=preferences',
        name: 'NexoSecurity',
      );
    }
    await prefs.setInt('activeAccountIndex', _activeAccountIndex);
  }

  Future<void> _saveHistory() async {
    final prefs = await SharedPreferences.getInstance();
    final limited = _watchHistory.take(300).toList();
    await prefs.setString(
      'watchHistory',
      jsonEncode(limited.map((e) => e.toJson()).toList()),
    );
  }

  Future<void> _saveWatchLater() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(
      'watchLater',
      jsonEncode(_watchLater.take(200).map((item) => item.toJson()).toList()),
    );
  }

  Future<void> _saveFavorites() async {
    final prefs = await SharedPreferences.getInstance();
    final serializable = _favoritesByKey.map(
      (k, v) => MapEntry(k, v.toList(growable: false)),
    );
    await prefs.setString('favoritesByKey', jsonEncode(serializable));
  }

  Future<void> _saveRemovedContinueKeys() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(
      'removedContinueKeys',
      jsonEncode(_removedContinueKeys.toList(growable: false)),
    );
  }

  Future<void> addAccount(Account account) async {
    if (!AppBuildConfig.allowsAccountType(account.accountType)) return;
    final existingIndex = _accounts.indexWhere(
      (candidate) => candidate.accountKey == account.accountKey,
    );
    if (existingIndex >= 0) {
      _accounts[existingIndex] = account;
      _activeAccountIndex = existingIndex;
    } else {
      _accounts.add(account);
      _activeAccountIndex = _accounts.length - 1;
    }
    _resetSessionValidation();
    await _saveAccounts();
    notifyListeners();
  }

  Future<void> removeAccount(int index) async {
    if (index < 0 || index >= _accounts.length) return;
    final wasActive = index == _activeAccountIndex;
    final removed = _accounts[index];
    _accounts.removeAt(index);

    _favoritesByKey.removeWhere(
      (k, _) => k.startsWith('${removed.accountKey}|'),
    );
    await _saveFavorites();
    _watchLater.removeWhere(
      (item) =>
          item.accountKey == removed.accountKey ||
          item.accountKey == removed.continueAccountKey,
    );
    await _saveWatchLater();
    _lastSessionValidationByAccount.remove(removed.accountKey);
    await _saveSessionValidationTimes();

    if (_accounts.isEmpty) {
      _activeAccountIndex = -1;
    } else if (wasActive) {
      _activeAccountIndex = -1;
    } else if (index < _activeAccountIndex) {
      _activeAccountIndex = (_activeAccountIndex - 1).clamp(
        0,
        _accounts.length - 1,
      );
    } else {
      _activeAccountIndex = _activeAccountIndex.clamp(0, _accounts.length - 1);
    }
    _resetSessionValidation();
    await _saveAccounts();
    await _purgeAccountContentCache(removed);
    await AccountAvatarStorage.deleteIfManaged(removed.avatarPath);
    notifyListeners();
  }

  Future<void> switchAccount(int index) async {
    if (_accounts.isEmpty) return;
    _activeAccountIndex = index.clamp(0, _accounts.length - 1);
    _resetSessionValidation();
    await _saveAccounts();
    notifyListeners();
  }

  Future<void> updateAccount(int index, Account account) async {
    if (index < 0 || index >= _accounts.length) return;

    final previous = _accounts[index];
    final strictIdentity = _sameEditedAccountIdentity(previous, account);
    if (previous.useExactContentIdentity ||
        (!strictIdentity && previous.accountKey == account.accountKey)) {
      account = account.copyWith(useExactContentIdentity: true);
    }
    final accountsBefore = List<Account>.of(_accounts);
    final historyBefore = List<WatchedItem>.of(_watchHistory);
    final watchLaterBefore = List<WatchLaterItem>.of(_watchLater);
    final removedBefore = Set<String>.of(_removedContinueKeys);
    final favoritesBefore = _favoritesByKey
        .map((key, value) => MapEntry(key, Set<String>.of(value)));
    final cacheBefore = Map<String, List>.of(_cache);
    final cacheTimesBefore = Map<String, DateTime>.of(_cacheTime);
    final dirtyBefore = Set<String>.of(_dirtyCacheKeys);
    final cacheRevisionBefore = _cacheRevision;
    final hadCacheSavePending = _cacheSaveDebounce?.isActive ?? false;
    final validationBefore =
        Map<String, DateTime>.of(_lastSessionValidationByAccount);
    final authorizedBefore = _activeSessionAuthorized;
    final messageBefore = _activeSessionMessage;
    final lastValidationBefore = _lastSessionValidation;
    SharedPreferences? editPrefs;
    Map<String, Object?>? preferencesBefore;
    String? secureBefore;
    var writesStarted = false;
    var secureWritten = false;
    try {
      // Invalidate pending replies before the first persistence await. A failed
      // request using the old password must never revoke the corrected account.
      final credentialsChanged = previous.baseUrl != account.baseUrl ||
          previous.username != account.username ||
          previous.password != account.password;
      if (index == _activeAccountIndex) {
        _sessionValidationGeneration++;
        _validatingActiveAccount = false;
      }
      if (credentialsChanged) {
        _lastSessionValidationByAccount.remove(previous.accountKey);
        _lastSessionValidationByAccount.remove(account.accountKey);
      }
      editPrefs = await SharedPreferences.getInstance();
      preferencesBefore = {
        for (final key in const [
          'accounts',
          'activeAccountIndex',
          'watchHistory',
          'watchLater',
          'favoritesByKey',
          'removedContinueKeys',
          'lastSessionValidationByAccount'
        ])
          key: editPrefs.get(key),
      };
      secureBefore = await SecureAccountStorage.readAccounts();
      final previousPrefix = '${previous.accountKey}|';
      final nextPrefix = '${account.accountKey}|';
      final sameContentIdentity = _sameEditedAccountIdentity(previous, account);
      var favoritesChanged = false;
      var watchLaterChanged = false;
      var historyChanged = false;
      var removedKeysChanged = false;

      if (sameContentIdentity && previous.accountKey != account.accountKey) {
        final migrated = <String, Set<String>>{};
        final keysToRemove = <String>[];

        for (final entry in _favoritesByKey.entries) {
          if (!entry.key.startsWith(previousPrefix)) continue;
          final suffix = entry.key.substring(previousPrefix.length);
          migrated['$nextPrefix$suffix'] = {
            ...?_favoritesByKey['$nextPrefix$suffix'],
            ...entry.value,
          };
          keysToRemove.add(entry.key);
        }

        for (final key in keysToRemove) {
          _favoritesByKey.remove(key);
        }
        _favoritesByKey.addAll(migrated);
        favoritesChanged = keysToRemove.isNotEmpty;
      }

      final previousWatchLaterKey = previous.continueAccountKey;
      final nextWatchLaterKey = account.continueAccountKey;
      if (sameContentIdentity && previousWatchLaterKey != nextWatchLaterKey) {
        _watchLater = _watchLater
            .map(
              (item) => item.accountKey == previousWatchLaterKey
                  ? WatchLaterItem(
                      id: item.id,
                      title: item.title,
                      imageUrl: item.imageUrl,
                      type: item.type,
                      accountKey: nextWatchLaterKey,
                      categoryId: item.categoryId,
                      containerExtension: item.containerExtension,
                      rating: item.rating,
                      addedAt: item.addedAt,
                    )
                  : item,
            )
            .toList(growable: true);
        watchLaterChanged = true;

        _watchHistory = _watchHistory.map((item) {
          if (item.accountKey != previousWatchLaterKey) return item;
          historyChanged = true;
          final nextUrl =
              _editedXtreamStreamUrl(item.streamUrl, previous, account);
          return WatchedItem(
            id: item.id == item.streamUrl ? nextUrl : item.id,
            title: item.title,
            imageUrl: item.imageUrl,
            streamUrl: nextUrl,
            type: item.type,
            watchedAt: item.watchedAt,
            progressSeconds: item.progressSeconds,
            durationSeconds: item.durationSeconds,
            parentId: item.parentId,
            parentTitle: item.parentTitle,
            accountKey: nextWatchLaterKey,
            completed: item.completed,
          );
        }).toList(growable: true);

        final previousScopePrefix = '$previousWatchLaterKey|';
        final migratedRemoved = <String>{};
        for (final key in _removedContinueKeys) {
          if (!key.startsWith(previousScopePrefix)) {
            migratedRemoved.add(key);
            continue;
          }
          removedKeysChanged = true;
          var suffix = key.substring(previousScopePrefix.length);
          // The suffix is type|parent|id. Legacy URL IDs also contain Xtream
          // credentials, so keep their removal marker aligned with the new URL.
          final firstSeparator = suffix.indexOf('|');
          final secondSeparator = suffix.indexOf('|', firstSeparator + 1);
          if (firstSeparator >= 0 && secondSeparator >= 0) {
            final id = suffix.substring(secondSeparator + 1);
            suffix = '${suffix.substring(0, secondSeparator + 1)}'
                '${_editedXtreamStreamUrl(id, previous, account)}';
          }
          migratedRemoved.add('$nextWatchLaterKey|$suffix');
        }
        _removedContinueKeys
          ..clear()
          ..addAll(migratedRemoved);
      }

      // Change the active identity before the first persistence await: progress
      // arriving during a profile save must already use the migrated scope.
      _accounts[index] = account;
      if (previous.accountKey != account.accountKey) {
        _lastSessionValidationByAccount.remove(previous.accountKey);
      }
      if (index == _activeAccountIndex) {
        _resetSessionValidation();
      }
      writesStarted = true;
      await _persistEditedAccount(editPrefs,
          favorites: favoritesChanged,
          watchLater: watchLaterChanged,
          history: historyChanged,
          removals: removedKeysChanged,
          validationTimes: credentialsChanged ||
              previous.accountKey != account.accountKey, onSecureSaved: () {
        secureWritten = true;
      });
      // Defer cache migration until the critical account/history writes succeeded.
      if (sameContentIdentity && previous.accountKey != account.accountKey) {
        await _migrateAccountContentCache(previous, account);
      }
    } catch (_) {
      _accounts = accountsBefore;
      _watchHistory = historyBefore;
      _watchLater = watchLaterBefore;
      _removedContinueKeys
        ..clear()
        ..addAll(removedBefore);
      _favoritesByKey
        ..clear()
        ..addAll(favoritesBefore);
      _cacheSaveDebounce?.cancel();
      _cache
        ..clear()
        ..addAll(cacheBefore);
      _cacheTime
        ..clear()
        ..addAll(cacheTimesBefore);
      _dirtyCacheKeys
        ..clear()
        ..addAll(dirtyBefore);
      _cacheRevision = cacheRevisionBefore;
      if (hadCacheSavePending) _scheduleCacheSave();
      _lastSessionValidationByAccount
        ..clear()
        ..addAll(validationBefore);
      _activeSessionAuthorized = authorizedBefore;
      _activeSessionMessage = messageBefore;
      _lastSessionValidation = lastValidationBefore;
      _validatingActiveAccount = false;
      _sessionValidationGeneration++;
      if (writesStarted && editPrefs != null && preferencesBefore != null) {
        // Compensation is best effort, not an atomic disk transaction. Keep
        // restoring independent keys even if the device is still out of space.
        for (final entry in preferencesBefore.entries) {
          try {
            if (entry.value == null) {
              await editPrefs.remove(entry.key);
            } else if (entry.value is String) {
              await editPrefs.setString(entry.key, entry.value as String);
            } else if (entry.value is int) {
              await editPrefs.setInt(entry.key, entry.value as int);
            }
          } catch (_) {/* RAM remains restored and the edit reports failure. */}
        }
        if (secureWritten) {
          await SecureAccountStorage.writeAccounts(secureBefore ??
              jsonEncode(accountsBefore.map((e) => e.toJson()).toList()));
        }
      }
      notifyListeners();
      rethrow;
    }
    if (previous.avatarPath != account.avatarPath) {
      await AccountAvatarStorage.deleteIfManaged(previous.avatarPath);
    }
    notifyListeners();
  }

  Future<void> _persistEditedAccount(
    SharedPreferences prefs, {
    required bool favorites,
    required bool watchLater,
    required bool history,
    required bool removals,
    required bool validationTimes,
    required void Function() onSecureSaved,
  }) async {
    Future<void> checked(Future<bool> result) async {
      if (!await result) {
        throw StateError('No se pudo guardar el perfil. Puedes reintentar.');
      }
    }

    if (favorites) {
      await checked(prefs.setString(
          'favoritesByKey',
          jsonEncode(_favoritesByKey.map(
              (key, value) => MapEntry(key, value.toList(growable: false))))));
    }
    if (watchLater) {
      await checked(prefs.setString('watchLater',
          jsonEncode(_watchLater.take(200).map((e) => e.toJson()).toList())));
    }
    if (history) {
      await checked(prefs.setString('watchHistory',
          jsonEncode(_watchHistory.take(300).map((e) => e.toJson()).toList())));
    }
    if (removals) {
      await checked(prefs.setString('removedContinueKeys',
          jsonEncode(_removedContinueKeys.toList(growable: false))));
    }
    if (validationTimes) {
      await checked(prefs.setString(
          'lastSessionValidationByAccount',
          jsonEncode(_lastSessionValidationByAccount
              .map((key, value) => MapEntry(key, value.toIso8601String())))));
    }
    final accountsJson = jsonEncode(_accounts.map((e) => e.toJson()).toList());
    final secured = await SecureAccountStorage.writeAccounts(accountsJson);
    if (secured) {
      onSecureSaved();
      await checked(prefs.remove('accounts'));
    } else {
      await checked(prefs.setString('accounts', accountsJson));
    }
    await checked(prefs.setInt('activeAccountIndex', _activeAccountIndex));
  }

  bool _sameEditedAccountIdentity(Account before, Account after) {
    if (before.isXtream && after.isXtream) {
      String? base(Account value) {
        final raw = value.baseUrl.trim();
        final normalized =
            Uri.tryParse(raw.contains('://') ? raw : 'http://$raw');
        if (normalized == null ||
            normalized.host.isEmpty ||
            !{'http', 'https'}.contains(normalized.scheme) ||
            normalized.userInfo.isNotEmpty ||
            normalized.hasQuery ||
            normalized.hasFragment) {
          return null;
        }
        return '${normalized.scheme.toLowerCase()}://${normalized.host.toLowerCase()}:${normalized.port}'
            '${normalized.path.replaceAll(RegExp(r'/+$'), '')}';
      }

      final previousBase = base(before);
      return previousBase != null &&
          previousBase == base(after) &&
          before.username.trim() == after.username.trim();
    }
    if (before.isM3u && after.isM3u) {
      return before.m3uUrl.trim() == after.m3uUrl.trim() &&
          before.epgUrl.trim() == after.epgUrl.trim();
    }
    return before.accountType == after.accountType &&
        before.accountKey == after.accountKey;
  }

  String _editedXtreamStreamUrl(String source, Account before, Account after) {
    if (!before.isXtream ||
        !after.isXtream ||
        (before.username == after.username &&
            before.password == after.password)) {
      return source;
    }
    Uri? server(String value) => Uri.tryParse(
        value.contains('://') ? value.trim() : 'http://${value.trim()}');
    final oldServer = server(before.baseUrl);
    final nextServer = server(after.baseUrl);
    final uri = Uri.tryParse(source);
    if (oldServer == null ||
        nextServer == null ||
        uri == null ||
        !{'http', 'https'}.contains(uri.scheme) ||
        uri.userInfo.isNotEmpty ||
        uri.hasQuery ||
        uri.hasFragment ||
        uri.scheme != oldServer.scheme ||
        uri.host.toLowerCase() != oldServer.host.toLowerCase() ||
        uri.port != oldServer.port) {
      return source;
    }
    final baseParts =
        oldServer.pathSegments.where((p) => p.isNotEmpty).toList();
    final parts = uri.pathSegments;
    if (parts.length != baseParts.length + 4) return source;
    for (var index = 0; index < baseParts.length; index++) {
      if (parts[index] != baseParts[index]) return source;
    }
    final offset = baseParts.length;
    if (!{'movie', 'series', 'live'}.contains(parts[offset]) ||
        parts[offset + 1] != before.username ||
        parts[offset + 2] != before.password ||
        parts[offset + 3].isEmpty) {
      return source;
    }
    return uri.replace(pathSegments: [
      ...nextServer.pathSegments.where((part) => part.isNotEmpty),
      parts[offset],
      after.username,
      after.password,
      parts[offset + 3],
    ]).toString();
  }

  Future<bool> validateActiveAccount({bool force = false}) async {
    final account = activeAccount;
    if (account == null) {
      final changed =
          !_activeSessionAuthorized || _activeSessionMessage != null;
      _activeSessionAuthorized = true;
      _activeSessionMessage = null;
      _lastSessionValidation = null;
      if (changed) {
        notifyListeners();
      }
      return true;
    }

    if (!account.isXtream) {
      final changed =
          !_activeSessionAuthorized || _activeSessionMessage != null;
      _activeSessionAuthorized = true;
      _activeSessionMessage = null;
      await _markSessionValidated(account);
      if (changed) notifyListeners();
      return true;
    }

    if (_validatingActiveAccount) return _activeSessionAuthorized;

    if (!force &&
        _lastSessionValidation != null &&
        DateTime.now().difference(_lastSessionValidation!) <
            _sessionValidationTtl) {
      return _activeSessionAuthorized;
    }

    _validatingActiveAccount = true;
    final generation = _sessionValidationGeneration;
    final accountIndex = _activeAccountIndex;
    try {
      final info = await ApiService(account).getUserInfo();
      if (generation != _sessionValidationGeneration) {
        return _activeSessionAuthorized;
      }
      await _markSessionValidated(account);
      if (generation != _sessionValidationGeneration) {
        return _activeSessionAuthorized;
      }

      if (info == null) {
        if (_isAccountExpired(account)) {
          _activeSessionAuthorized = false;
          _activeSessionMessage =
              'Su cuenta esta expirada. Consulte con soporte tecnico o reinicie su suscripcion.';
          await _purgeAccountContentCache(account);
          notifyListeners();
          return false;
        }

        final changed = !_activeSessionAuthorized ||
            _activeSessionMessage !=
                'No se pudo conectar con el servidor. Revise su internet o intente nuevamente.';
        _activeSessionAuthorized = true;
        _activeSessionMessage =
            'No se pudo conectar con el servidor. Revise su internet o intente nuevamente.';
        if (changed) notifyListeners();
        return true;
      }

      await _syncAccountInfo(accountIndex, info);
      if (generation != _sessionValidationGeneration) {
        return _activeSessionAuthorized;
      }

      final unauthorizedStatus = _unauthorizedStatus(info);
      if (unauthorizedStatus != null) {
        _activeSessionAuthorized = false;
        _activeSessionMessage = _unauthorizedMessage(unauthorizedStatus);
        await _purgeAccountContentCache(account);
        notifyListeners();
        return false;
      }

      final syncedAccount = activeAccount ?? account;
      if (_isAccountExpired(syncedAccount)) {
        _activeSessionAuthorized = false;
        _activeSessionMessage =
            'Su cuenta esta expirada. Consulte con soporte tecnico o reinicie su suscripcion.';
        await _purgeAccountContentCache(syncedAccount);
        notifyListeners();
        return false;
      }

      final changed =
          !_activeSessionAuthorized || _activeSessionMessage != null;
      _activeSessionAuthorized = true;
      _activeSessionMessage = null;
      if (changed) {
        notifyListeners();
      }
      return true;
    } finally {
      if (generation == _sessionValidationGeneration) {
        _validatingActiveAccount = false;
      }
    }
  }

  String _favKey(Account account, String type) => '${account.accountKey}|$type';

  Set<String> favoritesFor(Account account, String type) {
    return Set<String>.unmodifiable(
      _favoritesByKey[_favKey(account, type)] ?? {},
    );
  }

  bool isFavorite(Account account, String type, String id) {
    if (id.isEmpty) return false;
    return _favoritesByKey[_favKey(account, type)]?.contains(id) ?? false;
  }

  Future<void> toggleFavorite(Account account, String type, String id) async {
    if (id.isEmpty) return;
    final key = _favKey(account, type);
    final set = _favoritesByKey.putIfAbsent(key, () => <String>{});
    if (set.contains(id)) {
      set.remove(id);
    } else {
      set.add(id);
    }
    await _saveFavorites();
    notifyListeners();
  }

  List<WatchLaterItem> watchLaterFor(Account account) {
    final key = account.continueAccountKey;
    return _watchLater
        .where((item) => item.accountKey == key)
        .toList(growable: false);
  }

  bool isInWatchLater(Account account, String type, String id) {
    if (id.isEmpty) return false;
    final key = account.continueAccountKey;
    return _watchLater.any(
      (item) => item.accountKey == key && item.type == type && item.id == id,
    );
  }

  Future<bool> toggleWatchLater(WatchLaterItem item) async {
    final index = _watchLater.indexWhere(
      (candidate) =>
          candidate.accountKey == item.accountKey &&
          candidate.type == item.type &&
          candidate.id == item.id,
    );
    final added = index < 0;
    if (added) {
      _watchLater.insert(0, item);
      if (_watchLater.length > 200) {
        _watchLater.removeRange(200, _watchLater.length);
      }
    } else {
      _watchLater.removeAt(index);
    }
    await _saveWatchLater();
    notifyListeners();
    return added;
  }

  Future<void> removeFromWatchLater(WatchLaterItem item) async {
    _watchLater.removeWhere(
      (candidate) =>
          candidate.accountKey == item.accountKey &&
          candidate.type == item.type &&
          candidate.id == item.id,
    );
    await _saveWatchLater();
    notifyListeners();
  }

  bool requiresParentalPin({required String title, String? category}) {
    if (!_parentalEnabled || _parentalPin.isEmpty) return false;
    final haystack = '${title.toLowerCase()} ${category?.toLowerCase() ?? ''}';
    return _adultKeywords.any(haystack.contains);
  }

  bool verifyParentalPin(String pin) => pin.trim() == _parentalPin;

  Future<void> setParentalPin(String pin, {bool enabled = true}) async {
    final normalized = pin.trim();
    if (normalized.length < 4) return;

    _parentalPin = normalized;
    _parentalEnabled = enabled;

    final prefs = await SharedPreferences.getInstance();
    await prefs.setString('parentalPin', _parentalPin);
    await prefs.setBool('parentalEnabled', _parentalEnabled);
    notifyListeners();
  }

  Future<void> setParentalEnabled(bool value) async {
    if (_parentalPin.isEmpty && value) return;
    _parentalEnabled = value;
    final prefs = await SharedPreferences.getInstance();
    await prefs.setBool('parentalEnabled', _parentalEnabled);
    notifyListeners();
  }

  Future<void> clearParentalPin() async {
    _parentalPin = '';
    _parentalEnabled = false;
    final prefs = await SharedPreferences.getInstance();
    await prefs.remove('parentalPin');
    await prefs.setBool('parentalEnabled', false);
    notifyListeners();
  }

  Future<void> addToHistory(WatchedItem item) async {
    final scopedItem = _withActiveAccount(item);
    _removedContinueKeys.remove(_continueKeyFor(scopedItem));
    final wildcard = _continueSeriesWildcardFor(scopedItem);
    if (wildcard != null) _removedContinueKeys.remove(wildcard);
    final existingIndex = _watchHistory.indexWhere(
      (e) =>
          _sameHistoryAccount(e, scopedItem) &&
          e.id == scopedItem.id &&
          e.type == scopedItem.type,
    );

    final existing =
        existingIndex >= 0 ? _watchHistory.removeAt(existingIndex) : null;

    final merged = existing == null
        ? scopedItem
        : scopedItem.copyWith(
            title:
                scopedItem.title.isNotEmpty ? scopedItem.title : existing.title,
            imageUrl: scopedItem.imageUrl.isNotEmpty
                ? scopedItem.imageUrl
                : existing.imageUrl,
            streamUrl: scopedItem.streamUrl.isNotEmpty
                ? scopedItem.streamUrl
                : existing.streamUrl,
            watchedAt: scopedItem.watchedAt,
            progressSeconds: scopedItem.progressSeconds > 0
                ? scopedItem.progressSeconds
                : existing.progressSeconds,
            durationSeconds: scopedItem.durationSeconds > 0
                ? scopedItem.durationSeconds
                : existing.durationSeconds,
            parentId: scopedItem.parentId ?? existing.parentId,
            parentTitle: scopedItem.parentTitle ?? existing.parentTitle,
            accountKey: scopedItem.accountKey ?? existing.accountKey,
            completed: scopedItem.completed || existing.completed,
          );

    _watchHistory.insert(0, merged);
    if (_watchHistory.length > 300) {
      _watchHistory.removeRange(300, _watchHistory.length);
    }
    await _saveHistory();
    await _saveRemovedContinueKeys();
    _notifyPlaybackSensitiveUi();
  }

  Future<void> updateProgress(
    String id,
    String type,
    int progressSeconds,
    int durationSeconds, {
    String? streamUrl,
    String? title,
    String? imageUrl,
    String? parentId,
    String? parentTitle,
    bool restoreIfRemoved = true,
  }) async {
    if (progressSeconds <= 0) return;

    final accountKey = activeContinueAccountKey;
    var index = _watchHistory.indexWhere(
      (e) => _belongsToAccount(e, accountKey) && e.id == id && e.type == type,
    );

    if (index < 0 && streamUrl != null && streamUrl.isNotEmpty) {
      index = _watchHistory.indexWhere(
        (e) =>
            _belongsToAccount(e, accountKey) &&
            e.type == type &&
            e.streamUrl == streamUrl,
      );
    }

    final current = index >= 0
        ? _watchHistory[index]
        : WatchedItem(
            id: id,
            title: title ?? 'Contenido',
            imageUrl: imageUrl ?? '',
            streamUrl: streamUrl ?? '',
            type: type,
            watchedAt: DateTime.now(),
            parentId: parentId,
            parentTitle: parentTitle,
            accountKey: accountKey,
          );

    if (current.id.isEmpty &&
        id.isEmpty &&
        (streamUrl == null || streamUrl.isEmpty)) {
      return;
    }

    if (!restoreIfRemoved && isRemovedFromContinue(current)) return;

    if (restoreIfRemoved) {
      _removedContinueKeys.remove(_continueKeyFor(current));
    }
    final wildcard = _continueSeriesWildcardFor(current);
    if (restoreIfRemoved && wildcard != null) {
      _removedContinueKeys.remove(wildcard);
    }

    final resolvedDuration =
        durationSeconds > 0 ? durationSeconds : current.durationSeconds;
    final mergedDuration = current.durationSeconds > resolvedDuration
        ? current.durationSeconds
        : resolvedDuration;

    final boundedProgress =
        mergedDuration > 0 && progressSeconds > mergedDuration
            ? mergedDuration
            : progressSeconds;

    final mergedProgress = boundedProgress;

    final progress = mergedDuration > 0 ? mergedProgress / mergedDuration : 0.0;
    final hasStableDuration = mergedDuration >= 60;
    final completed = hasStableDuration && progress >= 0.95;

    if (completed) {
      if (index >= 0) {
        _watchHistory.removeAt(index);
      }
    } else {
      final updated = current.copyWith(
        title: title?.isNotEmpty == true ? title : current.title,
        imageUrl: imageUrl?.isNotEmpty == true ? imageUrl : current.imageUrl,
        streamUrl:
            streamUrl?.isNotEmpty == true ? streamUrl : current.streamUrl,
        progressSeconds: mergedProgress,
        durationSeconds: mergedDuration,
        watchedAt: DateTime.now(),
        parentId: parentId ?? current.parentId,
        parentTitle: parentTitle ?? current.parentTitle,
        accountKey: current.accountKey ?? accountKey,
        completed: false,
      );
      if (index >= 0) {
        _watchHistory.removeAt(index);
      }
      _watchHistory.insert(0, updated);
      if (_watchHistory.length > 300) {
        _watchHistory.removeRange(300, _watchHistory.length);
      }
    }

    await _saveHistory();
    await _saveRemovedContinueKeys();
    _notifyPlaybackSensitiveUi();
  }

  List<WatchedItem> recentByType(String type) {
    final accountKey = activeContinueAccountKey;
    if (type == 'live') {
      return _watchHistory
          .where((e) => _belongsToAccount(e, accountKey) && e.type == 'live')
          .take(20)
          .toList();
    }

    if (type == 'vod') {
      return _historyInActiveCatalog(
              _watchHistory
                  .where(
                    (e) =>
                        _belongsToAccount(e, accountKey) &&
                        e.type == 'vod' &&
                        _hasWatchProgress(e) &&
                        _isInProgress(e),
                  )
                  .toList(),
              'vod')
          .take(20)
          .toList();
    }

    if (type == 'series') {
      final Map<String, WatchedItem> latestPerSeries = {};
      for (final item in _historyInActiveCatalog(
          _watchHistory
              .where(
                (e) =>
                    _belongsToAccount(e, accountKey) &&
                    e.type == 'series' &&
                    _hasWatchProgress(e) &&
                    _isInProgress(e),
              )
              .toList(),
          'series')) {
        final key = item.parentId ?? item.id;
        if (!latestPerSeries.containsKey(key)) {
          latestPerSeries[key] = item;
          if (latestPerSeries.length == 20) break;
        }
      }
      return latestPerSeries.values.take(20).toList();
    }

    return _watchHistory
        .where((e) => _belongsToAccount(e, accountKey) && e.type == type)
        .take(20)
        .toList();
  }

  WatchedItem? getContinueWatching(String id, String type) {
    final accountKey = activeContinueAccountKey;
    try {
      return _watchHistory.firstWhere(
        (e) => _belongsToAccount(e, accountKey) && e.id == id && e.type == type,
      );
    } catch (_) {
      return null;
    }
  }

  WatchedItem? getContinueWatchingByUrl(String streamUrl, String type) {
    if (streamUrl.isEmpty) return null;
    final accountKey = activeContinueAccountKey;
    try {
      return _watchHistory.firstWhere(
        (e) =>
            _belongsToAccount(e, accountKey) &&
            e.type == type &&
            e.streamUrl == streamUrl,
      );
    } catch (_) {
      return null;
    }
  }

  WatchedItem? getContinueWatchingSeries(String seriesId) {
    final accountKey = activeContinueAccountKey;
    try {
      return _watchHistory.firstWhere(
        (e) =>
            _belongsToAccount(e, accountKey) &&
            e.type == 'series' &&
            e.parentId == seriesId &&
            _hasWatchProgress(e) &&
            _isInProgress(e),
      );
    } catch (_) {
      return null;
    }
  }

  Future<void> clearHistory() async {
    final accountKey = activeContinueAccountKey;
    final toRemove = _watchHistory
        .where((item) => _belongsToAccount(item, accountKey))
        .toList(growable: false);
    for (final item in toRemove) {
      _removedContinueKeys.add(_continueKeyFor(item));
      final wildcard = _continueSeriesWildcardFor(item);
      if (wildcard != null) _removedContinueKeys.add(wildcard);
    }
    _watchHistory.removeWhere((item) => _belongsToAccount(item, accountKey));
    await _saveHistory();
    await _saveRemovedContinueKeys();
    notifyListeners();
  }

  Future<void> removeFromHistory(WatchedItem item) async {
    _removedContinueKeys.add(_continueKeyFor(item));
    if (item.type == 'series' &&
        item.parentId != null &&
        item.parentId!.isNotEmpty) {
      final wildcard = _continueSeriesWildcardFor(_withActiveAccount(item));
      if (wildcard != null) _removedContinueKeys.add(wildcard);
    }
    _watchHistory.removeWhere((e) {
      if (!_sameHistoryAccount(e, item)) return false;
      if (e.type != item.type) return false;
      if (item.type == 'series' &&
          item.parentId != null &&
          item.parentId!.isNotEmpty) {
        return e.parentId == item.parentId || e.id == item.id;
      }
      return e.id == item.id;
    });
    await _saveHistory();
    await _saveRemovedContinueKeys();
    notifyListeners();
  }

  bool isRemovedFromContinue(WatchedItem item) {
    final scopedItem = _withActiveAccount(item);
    if (_removedContinueKeys.contains(_continueKeyFor(scopedItem))) {
      return true;
    }
    final wildcard = _continueSeriesWildcardFor(scopedItem);
    if (wildcard != null) {
      return _removedContinueKeys.contains(wildcard);
    }
    return false;
  }

  String _continueKeyFor(WatchedItem item) {
    final account = item.accountKey ?? activeContinueAccountKey ?? '';
    final parent = item.type == 'series' ? (item.parentId ?? '') : '';
    final id = item.id.isNotEmpty ? item.id : item.streamUrl;
    return '$account|${item.type}|$parent|$id';
  }

  String? _continueSeriesWildcardFor(WatchedItem item) {
    if (item.type != 'series') return null;
    final parent = item.parentId;
    if (parent == null || parent.isEmpty) return null;
    final account = item.accountKey ?? activeContinueAccountKey ?? '';
    return '$account|series|$parent|*';
  }

  WatchedItem _withActiveAccount(WatchedItem item) {
    final account = activeContinueAccountKey;
    if (account == null || account.isEmpty || item.accountKey == account) {
      return item;
    }
    return item.copyWith(accountKey: account);
  }

  bool _belongsToAccount(WatchedItem item, String? accountKey) {
    if (accountKey == null || accountKey.isEmpty) return true;
    return item.accountKey == accountKey;
  }

  bool _sameHistoryAccount(WatchedItem a, WatchedItem b) {
    final account = b.accountKey ?? activeContinueAccountKey;
    return _belongsToAccount(a, account);
  }

  void _migrateContinueHistoryAccountKeys() {
    if (_accounts.isEmpty || _watchHistory.isEmpty) return;

    final legacyOwners = <String, List<Account>>{};
    for (final account in _accounts) {
      legacyOwners
          .putIfAbsent(account.accountKey, () => <Account>[])
          .add(account);
      if (!account.useExactContentIdentity &&
          account.legacyAccountKey != account.accountKey) {
        legacyOwners
            .putIfAbsent(account.legacyAccountKey, () => <Account>[])
            .add(account);
      }
    }

    var changed = false;
    _watchHistory = _watchHistory.map((item) {
      final key = item.accountKey?.trim();
      if (key == null || key.isEmpty) return item;
      final owners = legacyOwners[key];
      if (owners == null || owners.length != 1) return item;
      final nextKey = owners.first.continueAccountKey;
      if (key == nextKey) return item;
      changed = true;
      return item.copyWith(accountKey: nextKey);
    }).toList();

    if (changed) {
      unawaited(_saveHistory());
    }
  }

  List<WatchedItem> _historyInActiveCatalog(
    List<WatchedItem> candidates,
    String type,
  ) {
    if (candidates.isEmpty) return candidates;
    final account = activeAccount;
    if (account == null) return candidates;
    final isVod = type == 'vod';
    final catalog = getAccountCache(
      account,
      isVod ? 'vod_streams' : 'series',
      allowExpired: true,
    );
    // Keep history visible while the catalog is still hydrating.
    if (catalog == null) return candidates;
    if (catalog.isEmpty) return const [];
    String itemId(WatchedItem item) =>
        isVod ? item.id : (item.parentId ?? item.id);
    final wantedIds = candidates.map(itemId).toSet();
    final wantedUrls = isVod
        ? candidates
            .map((e) => e.streamUrl)
            .where((url) => url.isNotEmpty)
            .toSet()
        : <String>{};
    final foundIds = <String>{};
    final foundUrls = <String>{};
    // One catalog pass; sets are bounded by history (<=300), not catalog size.
    for (final entry in catalog) {
      if (entry is! Map) continue;
      final id = '${entry[isVod ? 'stream_id' : 'series_id'] ?? ''}';
      if (wantedIds.contains(id)) foundIds.add(id);
      if (wantedUrls.isNotEmpty) {
        final url = '${entry['stream_url'] ?? ''}';
        if (wantedUrls.contains(url)) foundUrls.add(url);
      }
      if (foundIds.length == wantedIds.length) break;
    }
    return candidates
        .where((item) =>
            foundIds.contains(itemId(item)) ||
            (isVod && foundUrls.contains(item.streamUrl)))
        .toList();
  }

  Future<void> resetAppData() async {
    _accounts = [];
    _activeAccountIndex = -1;
    _watchHistory = [];
    _watchLater = [];
    _favoritesByKey.clear();
    _removedContinueKeys.clear();
    _cache.clear();
    _cacheTime.clear();
    _dirtyCacheKeys.clear();
    _cacheRevision++;

    _autoRefreshMinutes = 24 * 60;
    _lastContentRefresh = null;
    _lastContentRefreshByAccount.clear();
    _lastContentRefreshScope = '';
    _lastContentRefreshManual = false;
    _lastContentRefreshMessage = '';
    _lastSessionValidationByAccount.clear();
    _contentRefreshStatusByScope.clear();
    _lastCacheCleanup = null;
    _uiMode = 'auto';
    DeviceMode.setUiMode(DeviceUiMode.auto);

    _parentalEnabled = false;
    _parentalPin = '';

    _resetSessionValidation();

    final prefs = await SharedPreferences.getInstance();
    await SecureAccountStorage.clearAccounts();
    await prefs.clear();
    await _queueCacheDeletion();

    notifyListeners();
  }

  Future<void> setAutoRefreshHours(int hours) async {
    await setAutoRefreshMinutes(hours * 60);
  }

  Future<void> setAutoRefreshMinutes(int minutes) async {
    _autoRefreshMinutes = minutes.clamp(30, 48 * 60).toInt();
    final prefs = await SharedPreferences.getInstance();
    await prefs.setInt('autoRefreshMinutes', _autoRefreshMinutes);
    await prefs.setInt('autoRefreshHours', autoRefreshHours);
    notifyListeners();
  }

  void beginContentRefresh({
    required String scope,
    required String accountKey,
    required bool manual,
    required String message,
  }) {
    _contentRefreshStatusByScope[scope] = ContentRefreshStatus(
      scope: scope,
      accountKey: accountKey,
      manual: manual,
      message: message,
      startedAt: DateTime.now(),
    );
    _notifyContentRefresh();
  }

  void updateContentRefresh({
    required String scope,
    required String accountKey,
    required String message,
  }) {
    final current = _contentRefreshStatusByScope[scope];
    if (current == null || current.accountKey != accountKey) return;
    _contentRefreshStatusByScope[scope] = current.copyWith(message: message);
    _notifyContentRefresh();
  }

  void endContentRefresh({required String scope, required String accountKey}) {
    final current = _contentRefreshStatusByScope[scope];
    if (current == null || current.accountKey != accountKey) return;
    _contentRefreshStatusByScope.remove(scope);
    _notifyContentRefresh();
  }

  void _notifyContentRefresh() {
    if (!hasListeners || _contentRefreshNotificationScheduled) return;
    SchedulerBinding? scheduler;
    try {
      scheduler = SchedulerBinding.instance;
    } catch (_) {
      // Pure state callers need no Flutter binding and still notify normally.
    }
    if (scheduler?.schedulerPhase == SchedulerPhase.persistentCallbacks) {
      _contentRefreshNotificationScheduled = true;
      scheduler!.addPostFrameCallback((_) {
        _contentRefreshNotificationScheduled = false;
        // ChangeNotifier.dispose removes listeners; do not notify a dead state.
        if (hasListeners) notifyListeners();
      });
      return;
    }
    notifyListeners();
  }

  bool shouldRefreshContent([Account? account]) {
    final last = account == null
        ? _lastContentRefresh
        : _lastContentRefreshByAccount[account.accountKey];
    if (last == null) return true;
    return DateTime.now().difference(last) >= autoRefreshInterval;
  }

  bool shouldCleanAppCache() {
    if (_lastCacheCleanup == null) return true;
    return DateTime.now().difference(_lastCacheCleanup!) >= autoRefreshInterval;
  }

  Future<void> markContentRefreshed(
    Account? account, {
    String scope = '',
    bool manual = false,
    String message = '',
  }) async {
    _lastContentRefresh = DateTime.now();
    _lastContentRefreshScope = scope;
    _lastContentRefreshManual = manual;
    _lastContentRefreshMessage = message;
    if (account != null) {
      _lastContentRefreshByAccount[account.accountKey] = _lastContentRefresh!;
    }
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(
      'lastContentRefresh',
      _lastContentRefresh!.toIso8601String(),
    );
    await prefs.setString(
      'lastContentRefreshByAccount',
      jsonEncode(
        _lastContentRefreshByAccount.map(
          (key, value) => MapEntry(key, value.toIso8601String()),
        ),
      ),
    );
    await prefs.setString('lastContentRefreshScope', _lastContentRefreshScope);
    await prefs.setBool('lastContentRefreshManual', _lastContentRefreshManual);
    await prefs.setString(
      'lastContentRefreshMessage',
      _lastContentRefreshMessage,
    );
    notifyListeners();
  }

  Future<void> markCacheCleaned() async {
    _lastCacheCleanup = DateTime.now();
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(
      'lastCacheCleanup',
      _lastCacheCleanup!.toIso8601String(),
    );
    notifyListeners();
  }

  void _resetSessionValidation() {
    _sessionValidationGeneration++;
    _activeSessionAuthorized = true;
    _activeSessionMessage = null;
    _lastSessionValidation = activeAccount == null
        ? null
        : _lastSessionValidationByAccount[activeAccount!.accountKey];
    _validatingActiveAccount = false;
  }

  Future<void> _markSessionValidated(Account account) async {
    final now = DateTime.now();
    _lastSessionValidation = now;
    _lastSessionValidationByAccount[account.accountKey] = now;
    await _saveSessionValidationTimes();
  }

  Future<void> _saveSessionValidationTimes() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(
      'lastSessionValidationByAccount',
      jsonEncode(
        _lastSessionValidationByAccount.map(
          (key, value) => MapEntry(key, value.toIso8601String()),
        ),
      ),
    );
  }

  String? _unauthorizedStatus(Map<String, dynamic> info) {
    final userInfo = info['user_info'] is Map
        ? Map<String, dynamic>.from(info['user_info'])
        : <String, dynamic>{};

    final auth = '${userInfo['auth'] ?? info['auth'] ?? ''}'.toLowerCase();
    final status =
        '${userInfo['status'] ?? info['status'] ?? ''}'.toLowerCase();

    final isAuthorized = auth.isEmpty || auth == '1' || auth == 'true';
    final isInactive = status == 'disabled' ||
        status == 'banned' ||
        status == 'expired' ||
        status == 'inactive';

    if (!isAuthorized) {
      return status.isNotEmpty ? status : 'sin autorizacion';
    }

    if (isInactive) {
      return status;
    }

    return null;
  }

  bool _isAccountExpired(Account account) {
    final expiry = account.expiresAt;
    return expiry != null && expiry.isBefore(DateTime.now());
  }

  String _unauthorizedMessage(String status) {
    final normalized = status.toLowerCase().trim();
    if (normalized == 'expired') {
      return 'Su cuenta esta expirada. Consulte con soporte tecnico o reinicie su suscripcion.';
    }
    if (normalized == 'disabled' ||
        normalized == 'banned' ||
        normalized == 'inactive') {
      return 'Su cuenta esta deshabilitada. Consulte con soporte tecnico.';
    }
    return 'Su cuenta no esta autorizada por el servidor. Consulte con soporte tecnico.';
  }

  Future<void> setUiMode(String mode) async {
    final resolved = DeviceMode.parseUiMode(mode);
    _uiMode = DeviceMode.uiModeToString(resolved);
    DeviceMode.setUiMode(resolved);

    final prefs = await SharedPreferences.getInstance();
    await prefs.setString('uiMode', _uiMode);
    notifyListeners();
  }

  bool _hasWatchProgress(WatchedItem item) => item.progressSeconds > 0;

  Future<void> _syncAccountInfo(int index, Map<String, dynamic> info) async {
    if (index < 0 || index >= _accounts.length) return;
    final current = _accounts[index];
    final updated = current.withUserInfo(info);
    if (_accountsEqual(current, updated)) return;

    _accounts[index] = updated;
    await _saveAccounts();
    notifyListeners();
  }

  bool _accountsEqual(Account a, Account b) {
    return a.name == b.name &&
        a.baseUrl == b.baseUrl &&
        a.username == b.username &&
        a.password == b.password &&
        a.accountType == b.accountType &&
        a.m3uUrl == b.m3uUrl &&
        a.epgUrl == b.epgUrl &&
        a.expiresAtSeconds == b.expiresAtSeconds &&
        a.status == b.status;
  }

  bool _isInProgress(WatchedItem item) {
    if (item.completed) return false;
    if (item.durationSeconds <= 0) return true;
    return item.progress < 0.95;
  }
}

Map? _decodeLegacyContentCache(List<int> bytes) {
  final compressed = bytes.length >= 2 && bytes[0] == 0x1f && bytes[1] == 0x8b;
  final decoded =
      jsonDecode(utf8.decode(compressed ? gzip.decode(bytes) : bytes));
  return decoded is Map ? decoded : null;
}
