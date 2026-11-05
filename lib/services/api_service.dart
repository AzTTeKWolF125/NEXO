import 'dart:async';
import 'dart:convert';
import 'dart:developer' as developer;

import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';

import '../models/models.dart';
import 'content_cache_store.dart';
import 'image_cache_manager.dart';
import 'm3u_service.dart';
import 'api_retry_policy.dart';
import 'xtream_login_service.dart';

class ApiService {
  // Start requests in a controlled cadence instead of forcing every response
  // to wait four seconds. This keeps catalog refreshes fast while still
  // preventing request bursts against Xtream panels.
  static const Duration _minimumRequestSpacing = Duration(milliseconds: 180);
  // Keep catalog synchronization gentle enough for Xtream servers while
  // avoiding the long artificial pauses that made TV sections feel frozen.
  // The per-host gate still serializes request starts and the adaptive
  // backoff below increases this automatically when a server is slow or
  // answers with 403/429/503.
  static const Duration _catalogRequestSpacing = Duration(milliseconds: 300);
  static const Duration _maximumAdaptiveRequestSpacing = Duration(seconds: 12);
  // An unspecified 429/503 must not impose another local half-hour lockout.
  // Explicit Retry-After deadlines still take precedence, including long ones.
  static const Duration _temporaryBlockCooldown = Duration(seconds: 60);
  static const String _hostCooldownPreferencePrefix =
      'nexo.api.hostCooldownUntil.v2.';
  static final http.Client _client = http.Client();
  static final Map<String, DateTime> _lastRequestAtByHost = {};
  static final Map<String, DateTime> _blockedUntilByHost = {};
  static final Map<String, Duration> _adaptiveSpacingByHost = {};
  static final Map<String, Future<void>> _requestGateByHost = {};
  // Keep the slot until the response body is consumed (or HTTP is aborted),
  // not merely until a request starts. Slow panels must not accumulate calls.
  static final Map<String, List<_ApiQueuedRequest>> _networkQueueByHost = {};
  static final Set<String> _networkActiveHosts = {};
  static final Map<String, (String, Completer<void>)> _activeAuthByHost = {};
  static final Map<String, Future<http.Response>> _inFlightRequests = {};
  static final Map<String, List<EpgEntry>> _epgCache = {};
  static final Map<String, DateTime> _epgCacheTime = {};
  static const Duration _epgCacheTtl = Duration(minutes: 30);

  final Account account;
  final bool bypassCache;
  final String? cacheBustToken;

  ApiService(
    this.account, {
    this.bypassCache = false,
    this.cacheBustToken,
  });

  String get _base {
    final base = XtreamLoginService.normalizeBaseUrl(account.baseUrl);
    if (base.isEmpty) {
      throw const FormatException('Direccion de servidor invalida');
    }
    return base;
  }

  String get _u => account.username;
  String get _p => account.password;
  String _pathValue(dynamic value) => Uri.encodeComponent('$value');

  Map<String, String> get _defaultHeaders => {
        'Accept': 'application/json, text/plain, */*',
        'Accept-Language': 'es-EC,es;q=0.9,en;q=0.7',
        'User-Agent': 'NEXO',
        'X-Requested-With': 'com.nexo.player',
        if (bypassCache) ...const {
          'Cache-Control': 'no-cache, no-store, must-revalidate',
          'Pragma': 'no-cache',
          'Expires': '0',
        },
      };

  Uri _playerApiUri({String? action, Map<String, String>? extra}) {
    final params = <String, String>{'username': _u, 'password': _p};

    if (action != null && action.isNotEmpty) {
      params['action'] = action;
    }

    if (extra != null && extra.isNotEmpty) {
      params.addAll(extra);
    }

    if (bypassCache) {
      params['_'] =
          cacheBustToken ?? DateTime.now().millisecondsSinceEpoch.toString();
    }

    final baseUri = Uri.parse(_base);
    final basePath = baseUri.path.replaceFirst(RegExp(r'/+$'), '');
    final apiPath =
        basePath.isEmpty ? '/player_api.php' : '$basePath/player_api.php';
    return baseUri.replace(path: apiPath, queryParameters: params);
  }

  Future<Map<String, dynamic>?> getUserInfo() async {
    if (!account.isXtream) return null;
    _logRequest('user_info');
    try {
      final resp = await _guardedGet(
        _playerApiUri(),
        action: 'user_info',
        timeout: const Duration(seconds: 15),
      );

      if (resp.statusCode != 200) return null;

      final decoded = jsonDecode(resp.body);
      if (decoded is! Map) return null;

      final data = Map<String, dynamic>.from(decoded);
      if (data['user_info'] == null) return null;

      return data;
    } catch (error) {
      _logError('user_info', error);
      return null;
    }
  }

  Future<List> getLiveCategories() async {
    if (account.isM3u) {
      final parsed = await M3uService.parsePlaylist(account.m3uUrl);
      return parsed['categories'] ?? const [];
    }
    if (!account.isXtream) return const [];
    return _getList('get_live_categories');
  }

  Future<List> getLiveStreams({dynamic categoryId}) async {
    if (account.isM3u) {
      final parsed = await M3uService.parsePlaylist(account.m3uUrl);
      final streams = parsed['streams'] ?? const [];
      if (categoryId == null) return streams;
      return streams
          .where((stream) => '${stream['category_id'] ?? ''}' == '$categoryId')
          .toList();
    }
    if (!account.isXtream) return const [];
    return _getList(
      'get_live_streams',
      extra: categoryId == null ? null : {'category_id': '$categoryId'},
    );
  }

  String liveUrl(dynamic streamId, {String ext = 'ts'}) =>
      '$_base/live/${_pathValue(_u)}/${_pathValue(_p)}/${_pathValue(streamId)}.$ext';

  String liveUrlWithoutExtension(dynamic streamId) =>
      '$_base/live/${_pathValue(_u)}/${_pathValue(_p)}/${_pathValue(streamId)}';

  List<String> liveCandidates(dynamic streamId) => [
        liveUrl(streamId, ext: 'ts'),
        liveUrl(streamId, ext: 'm3u8'),
        liveUrlWithoutExtension(streamId),
      ];

  Future<List> getVodCategories() => account.isXtream
      ? _getList('get_vod_categories')
      : Future.value(const []);
  Future<List> getVodStreams() =>
      account.isXtream ? _getList('get_vod_streams') : Future.value(const []);

  Future<Map<String, dynamic>?> getVodInfo(String vodId) async {
    if (!account.isXtream) return null;
    _logRequest('get_vod_info');
    try {
      final resp = await _guardedGet(
        _playerApiUri(action: 'get_vod_info', extra: {'vod_id': vodId}),
        action: 'get_vod_info',
        timeout: const Duration(seconds: 15),
      );

      if (resp.statusCode != 200) return null;

      final body = resp.body;
      return body.length >= 24 * 1024
          ? await compute(_decodeContentDetail, body)
          : _decodeContentDetail(body);
    } catch (error) {
      _logError('get_vod_info', error);
      return null;
    }
  }

  String vodUrl(dynamic streamId, String ext) =>
      '$_base/movie/${_pathValue(_u)}/${_pathValue(_p)}/${_pathValue(streamId)}.$ext';

  Future<List> getSeriesCategories() => account.isXtream
      ? _getList('get_series_categories')
      : Future.value(const []);
  Future<List> getSeries() =>
      account.isXtream ? _getList('get_series') : Future.value(const []);

  Future<Map<String, dynamic>?> getSeriesInfo(String seriesId) async {
    if (!account.isXtream) return null;
    _logRequest('get_series_info');
    try {
      final resp = await _guardedGet(
        _playerApiUri(
          action: 'get_series_info',
          extra: {'series_id': seriesId},
        ),
        action: 'get_series_info',
        timeout: const Duration(seconds: 15),
      );

      if (resp.statusCode != 200) return null;

      final body = resp.body;
      // A long-running series may return hundreds of episodes in one map.
      // Keep that parse off the isolate handling remote focus and animation.
      return body.length >= 24 * 1024
          ? await compute(_decodeContentDetail, body)
          : _decodeContentDetail(body);
    } catch (error) {
      _logError('get_series_info', error);
      return null;
    }
  }

  String seriesUrl(dynamic episodeId, String ext) =>
      '$_base/series/${_pathValue(_u)}/${_pathValue(_p)}/${_pathValue(episodeId)}.$ext';

  Future<List<EpgEntry>> getEpgForStream(dynamic streamId) async {
    if (!account.isXtream) return const [];
    final cacheKey = '${account.accountKey}|short|$streamId';
    final cached = _readEpgCache(cacheKey);
    if (cached != null) return cached;
    final stored = await _readPersistentEpgCache(cacheKey);
    if (stored != null) return stored;

    _logRequest('get_short_epg');
    try {
      final resp = await _guardedGet(
        _playerApiUri(
          action: 'get_short_epg',
          extra: {'stream_id': '$streamId', 'limit': '5'},
        ),
        action: 'get_short_epg',
        timeout: const Duration(seconds: 10),
      );

      if (resp.statusCode != 200) return [];

      final decoded = jsonDecode(resp.body);
      if (decoded is! Map) return [];

      final entries = decoded['epg_listings'] as List? ?? const [];
      final resolved = entries
          .whereType<Map>()
          .map((e) => EpgEntry.fromJson(Map<String, dynamic>.from(e)))
          .toList();
      _writeEpgCache(cacheKey, resolved);
      unawaited(_writePersistentEpgCache(cacheKey, resolved));
      return resolved;
    } catch (error) {
      _logError('get_short_epg', error);
      return [];
    }
  }

  Future<List<EpgEntry>> getFullEpg(dynamic streamId) async {
    if (!account.isXtream) return const [];
    final cacheKey = '${account.accountKey}|full|$streamId';
    final cached = _readEpgCache(cacheKey);
    if (cached != null) return cached;
    final stored = await _readPersistentEpgCache(cacheKey);
    if (stored != null) return stored;

    _logRequest('get_simple_data_table');
    try {
      final resp = await _guardedGet(
        _playerApiUri(
          action: 'get_simple_data_table',
          extra: {'stream_id': '$streamId'},
        ),
        action: 'get_simple_data_table',
        timeout: const Duration(seconds: 15),
      );

      if (resp.statusCode != 200) return [];

      final decoded = jsonDecode(resp.body);
      if (decoded is! Map) return [];

      final entries = decoded['epg_listings'] as List? ?? const [];
      final resolved = entries
          .whereType<Map>()
          .map((e) => EpgEntry.fromJson(Map<String, dynamic>.from(e)))
          .toList();
      _writeEpgCache(cacheKey, resolved);
      unawaited(_writePersistentEpgCache(cacheKey, resolved));
      return resolved;
    } catch (error) {
      _logError('get_simple_data_table', error);
      return [];
    }
  }

  Future<List> _getList(String action, {Map<String, String>? extra}) async {
    _logRequest(action);
    try {
      final resp = await _guardedGet(
        _playerApiUri(action: action, extra: extra),
        action: action,
        timeout: const Duration(seconds: 20),
      );

      if (resp.statusCode != 200) {
        throw ApiRequestException(
          action: action,
          statusCode: resp.statusCode,
          temporaryBlock: _isTemporaryBlockStatus(resp.statusCode),
          retryAt: _blockedUntilByHost[Uri.parse(_base).authority],
        );
      }

      // Large movie/series catalogs can contain thousands of entries. Decode
      // them away from Flutter's UI isolate so scrolling/focus on low-end TVs
      // remains responsive while synchronization finishes.
      // Decode and normalize the full catalog in a worker isolate. Returning
      // thousands of maps and then cloning each one on Flutter's UI isolate
      // was a major source of freezes on entry-level televisions.
      return compute(
        _decodeAndNormalizeCatalog,
        <String, dynamic>{
          'bytes': resp.bodyBytes,
          'baseUrl': _base,
        },
      );
    } on ApiRequestException catch (error) {
      _logError(action, error);
      rethrow;
    } catch (error) {
      _logError(action, error);
      throw ApiRequestException(
        action: action,
        cause: error,
        temporaryBlock: error is StateError &&
            '$error'.toLowerCase().contains('cooldown temporal'),
        retryAt: _blockedUntilByHost[Uri.parse(_base).authority],
      );
    }
  }

  String resolveImageUrl(String raw) => _resolveImageUrlForBase(raw, _base);

  Future<http.Response> _guardedGet(
    Uri uri, {
    required String action,
    required Duration timeout,
  }) async {
    final hostKey = uri.authority;
    final key = '$hostKey|${uri.path}|${uri.query}';
    final existing = _inFlightRequests[key];
    if (existing != null) {
      developer.log(
        'deduplicated action=$action',
        name: 'NexoApi',
      );
      return existing;
    }

    // Correcting credentials must cancel an obsolete authentication call,
    // rather than wait for its network timeout behind the per-host queue.
    final cancellation = action == 'user_info' ? Completer<void>() : null;
    final oldAuth = _activeAuthByHost[hostKey];
    if (cancellation != null && oldAuth != null && oldAuth.$1 != key) {
      if (!oldAuth.$2.isCompleted) oldAuth.$2.complete();
    }
    if (cancellation != null) {
      _activeAuthByHost[hostKey] = (key, cancellation);
    }

    final request = _enqueueHostRequest(hostKey, () async {
      final totalWatch = Stopwatch()..start();
      try {
        if (cancellation?.isCompleted == true) {
          throw http.RequestAbortedException();
        }
        await _waitForTurn(hostKey, action: action);
        if (cancellation?.isCompleted == true) {
          throw http.RequestAbortedException();
        }
        final networkWatch = Stopwatch()..start();
        var resp = await _sendWithDeadline(uri,
            timeout: timeout, cancellation: cancellation);
        if (_shouldRetryWithPost(resp)) {
          developer.log(
            'retry_post action=$action status=${resp.statusCode}',
            name: 'NexoApi',
          );
          await _waitForTurn(hostKey, action: action);
          resp = await _sendWithDeadline(
            Uri.parse('${uri.origin}${uri.path}'),
            timeout: timeout,
            form: uri.queryParameters,
            cancellation: cancellation,
          );
        }
        networkWatch.stop();
        totalWatch.stop();
        _logResponse(
          action,
          resp.statusCode,
          // Counting bytes must not decode a large catalog on the UI isolate;
          // catalog UTF-8/JSON decoding happens in compute below.
          resp.bodyBytes.length,
          durationMs: totalWatch.elapsedMilliseconds,
          networkMs: networkWatch.elapsedMilliseconds,
        );
        _adjustHostSpacing(
          hostKey,
          statusCode: resp.statusCode,
          networkDuration: networkWatch.elapsed,
        );
        if (_isTemporaryBlockStatus(resp.statusCode)) {
          final cooldown = _cooldownForResponse(resp);
          final blockedUntil = DateTime.now().add(cooldown);
          _blockedUntilByHost[hostKey] = blockedUntil;
          unawaited(_persistHostCooldown(hostKey, blockedUntil));
          developer.log(
            'cooldown action=$action status=${resp.statusCode} '
            'reason=temporary_server_block durationMin='
            '${cooldown.inMinutes}',
            name: 'NexoApi',
          );
        }
        return resp;
      } catch (error) {
        totalWatch.stop();
        final type = error is TimeoutException ? 'timeout' : error.runtimeType;
        developer.log(
          'request_failed action=$action type=$type '
          'durationMs=${totalWatch.elapsedMilliseconds}',
          name: 'NexoApi',
        );
        rethrow;
      } finally {
        if (cancellation != null &&
            identical(_activeAuthByHost[hostKey]?.$2, cancellation)) {
          _activeAuthByHost.remove(hostKey);
        }
      }
    }, priority: _priorityForAction(action));

    _inFlightRequests[key] = request;
    try {
      return await request;
    } finally {
      _inFlightRequests.remove(key);
    }
  }

  static Future<http.Response> _enqueueHostRequest(
    String host,
    Future<http.Response> Function() action, {
    required int priority,
  }) {
    final job = _ApiQueuedRequest(priority, action);
    (_networkQueueByHost[host] ??= []).add(job);
    if (_networkActiveHosts.add(host)) unawaited(_drainHostRequests(host));
    return job.result.future;
  }

  static Future<void> _drainHostRequests(String host) async {
    final queue = _networkQueueByHost[host]!;
    try {
      while (queue.isNotEmpty) {
        var next = 0;
        for (var i = 1; i < queue.length; i++) {
          if (queue[i].priority < queue[next].priority) next = i;
        }
        final job = queue.removeAt(next);
        try {
          job.result.complete(await job.run());
        } catch (error, stack) {
          job.result.completeError(error, stack);
        }
      }
    } finally {
      _networkActiveHosts.remove(host);
      _networkQueueByHost.remove(host);
    }
  }

  static int _priorityForAction(String action) => switch (action) {
        'user_info' => 0,
        'get_vod_info' || 'get_series_info' => 1,
        'get_short_epg' || 'get_simple_data_table' => 2,
        _ => 3,
      };

  Future<http.Response> _sendWithDeadline(
    Uri uri, {
    required Duration timeout,
    Map<String, String>? form,
    Completer<void>? cancellation,
  }) async {
    final aborted = cancellation ?? Completer<void>();
    var timedOut = false;
    final deadline = Timer(timeout, () {
      timedOut = true;
      if (!aborted.isCompleted) aborted.complete();
    });
    try {
      final request = http.AbortableRequest(
        form == null ? 'GET' : 'POST',
        uri,
        abortTrigger: aborted.future,
      )..headers.addAll(form == null ? _defaultHeaders : _formHeaders);
      if (form != null) request.bodyFields = form;
      return await http.Response.fromStream(await _client.send(request));
    } on http.RequestAbortedException {
      if (timedOut) {
        throw TimeoutException('Tiempo de respuesta agotado', timeout);
      }
      rethrow;
    } finally {
      deadline.cancel();
    }
  }

  Map<String, String> get _formHeaders => {
        'Accept': 'application/json, text/plain, */*',
        'Accept-Language': 'es-EC,es;q=0.9,en;q=0.7',
        'Content-Type': 'application/x-www-form-urlencoded',
        'User-Agent': 'NEXO',
        if (bypassCache) ...const {
          'Cache-Control': 'no-cache, no-store, must-revalidate',
          'Pragma': 'no-cache',
          'Expires': '0',
        },
      };

  bool _shouldRetryWithPost(http.Response response) {
    // Avoid doubling requests after generic 404/HTML responses. Only retry
    // when the server explicitly rejects the HTTP method or media type.
    if (response.statusCode == 405 || response.statusCode == 415) {
      return true;
    }
    return false;
  }

  List<EpgEntry>? _readEpgCache(String key) {
    final savedAt = _epgCacheTime[key];
    if (savedAt == null || DateTime.now().difference(savedAt) >= _epgCacheTtl) {
      _epgCache.remove(key);
      _epgCacheTime.remove(key);
      return null;
    }
    return _epgCache[key];
  }

  void _writeEpgCache(String key, List<EpgEntry> entries) {
    _epgCache[key] = entries;
    _epgCacheTime[key] = DateTime.now();
  }

  Future<List<EpgEntry>?> _readPersistentEpgCache(String key) async {
    final stored = await ContentCacheStore.instance.read('epg|$key');
    if (stored == null) return null;
    if (DateTime.now().difference(stored.savedAt) >= _epgCacheTtl) {
      return null;
    }
    final value = stored.value;
    if (value is! List) return null;
    final entries = value
        .whereType<Map>()
        .map((e) => EpgEntry.fromJson(Map<String, dynamic>.from(e)))
        .toList(growable: false);
    _writeEpgCache(key, entries);
    return entries;
  }

  Future<void> _writePersistentEpgCache(
    String key,
    List<EpgEntry> entries,
  ) {
    return ContentCacheStore.instance.put(
      key: 'epg|$key',
      accountKey: account.accountKey,
      scope: key.contains('|full|') ? 'epg_full' : 'epg_short',
      value: entries
          .map(
            (entry) => {
              'title': entry.title,
              'description': entry.description,
              'start': entry.start.millisecondsSinceEpoch ~/ 1000,
              'end': entry.end.millisecondsSinceEpoch ~/ 1000,
            },
          )
          .toList(growable: false),
    );
  }

  static Future<void> _waitForTurn(
    String host, {
    required String action,
  }) {
    final currentGate = _requestGateByHost[host] ?? Future<void>.value();
    final next = currentGate.then((_) async {
      final now = DateTime.now();
      final blockedUntil =
          _blockedUntilByHost[host] ?? await _readHostCooldown(host);
      if (blockedUntil != null && blockedUntil.isAfter(now)) {
        throw StateError('Servidor en cooldown temporal');
      }
      if (blockedUntil != null) {
        _blockedUntilByHost.remove(host);
        unawaited(_clearHostCooldown(host));
      }

      final lastRequestAt = _lastRequestAtByHost[host];
      if (lastRequestAt != null) {
        final elapsed = now.difference(lastRequestAt);
        final baseSpacing = _spacingForAction(action);
        final adaptiveSpacing =
            _adaptiveSpacingByHost[host] ?? _minimumRequestSpacing;
        final spacing =
            adaptiveSpacing > baseSpacing ? adaptiveSpacing : baseSpacing;
        if (elapsed < spacing) {
          await Future.delayed(spacing - elapsed);
        }
      }
      // A response can impose a cooldown while this operation waits its turn.
      // Check at dispatch as well, rather than leaking one more request.
      final latestBlock = _blockedUntilByHost[host];
      if (latestBlock != null && latestBlock.isAfter(DateTime.now())) {
        throw StateError('Servidor en cooldown temporal');
      }
      _lastRequestAtByHost[host] = DateTime.now();
    });
    _requestGateByHost[host] = next.catchError((_) {});
    return next;
  }

  static Duration _cooldownForResponse(http.Response response) {
    return apiRetryDelay(response.headers['retry-after'],
        fallback: _temporaryBlockCooldown);
  }

  // Un 403 suele significar credenciales o permisos incorrectos. Guardarlo
  // como bloqueo del host impedía volver a conectar durante 30 minutos aun
  // después de corregir usuario/contraseña. Solo 429 y 503 representan aquí
  // una limitación temporal inequívoca del panel.
  static bool _isTemporaryBlockStatus(int statusCode) =>
      statusCode == 429 || statusCode == 503;

  static Duration _spacingForAction(String action) {
    const catalogActions = {
      'get_live_categories',
      'get_live_streams',
      'get_vod_categories',
      'get_vod_streams',
      'get_series_categories',
      'get_series',
    };
    return catalogActions.contains(action)
        ? _catalogRequestSpacing
        : _minimumRequestSpacing;
  }

  static String _cooldownPreferenceKey(String host) =>
      '$_hostCooldownPreferencePrefix${Uri.encodeComponent(host)}';

  static Future<DateTime?> _readHostCooldown(String host) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final raw = prefs.getString(_cooldownPreferenceKey(host));
      final parsed = raw == null ? null : DateTime.tryParse(raw);
      if (parsed != null) _blockedUntilByHost[host] = parsed;
      return parsed;
    } catch (_) {
      return null;
    }
  }

  static Future<void> _persistHostCooldown(
    String host,
    DateTime blockedUntil,
  ) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(
        _cooldownPreferenceKey(host),
        blockedUntil.toIso8601String(),
      );
    } catch (_) {
      // In-memory cooldown remains active if storage is not ready yet.
    }
  }

  static Future<void> _clearHostCooldown(String host) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.remove(_cooldownPreferenceKey(host));
    } catch (_) {
      // The expired in-memory value was already cleared.
    }
  }

  static void _adjustHostSpacing(
    String host, {
    required int statusCode,
    required Duration networkDuration,
  }) {
    final current = _adaptiveSpacingByHost[host] ?? _minimumRequestSpacing;
    Duration next = current;
    if (statusCode == 429 || statusCode == 503) {
      next = _maximumAdaptiveRequestSpacing;
    } else if (statusCode >= 500 || networkDuration.inSeconds >= 8) {
      next = Duration(
        milliseconds: (current.inMilliseconds + 750)
            .clamp(
              _minimumRequestSpacing.inMilliseconds,
              _maximumAdaptiveRequestSpacing.inMilliseconds,
            )
            .toInt(),
      );
    } else if (statusCode >= 200 &&
        statusCode < 300 &&
        networkDuration.inSeconds < 3 &&
        current > _minimumRequestSpacing) {
      next = Duration(
        milliseconds: (current.inMilliseconds - 250)
            .clamp(
              _minimumRequestSpacing.inMilliseconds,
              _maximumAdaptiveRequestSpacing.inMilliseconds,
            )
            .toInt(),
      );
    }

    if (next == _minimumRequestSpacing) {
      _adaptiveSpacingByHost.remove(host);
    } else {
      _adaptiveSpacingByHost[host] = next;
    }
  }

  void _logRequest(String action) {
    developer.log(
      'request action=$action',
      name: 'NexoApi',
    );
  }

  void _logResponse(
    String action,
    int statusCode,
    int bytes, {
    required int durationMs,
    required int networkMs,
  }) {
    developer.log(
      'response action=$action status=$statusCode bytes=$bytes '
      'durationMs=$durationMs networkMs=$networkMs',
      name: 'NexoApi',
    );
  }

  void _logError(String action, Object error) {
    final type = error is TimeoutException ? 'timeout' : error.runtimeType;
    developer.log('error action=$action type=$type', name: 'NexoApi');
  }
}

List<dynamic> _decodeAndNormalizeCatalog(Map<String, dynamic> payload) {
  final bytes = payload['bytes'] as Uint8List;
  final baseUrl = '${payload['baseUrl'] ?? ''}';
  final decoded = jsonDecode(utf8.decode(bytes));
  final Iterable<dynamic> values;
  if (decoded is List) {
    values = decoded;
  } else if (decoded is Map) {
    values = decoded.values;
  } else {
    throw const FormatException('Respuesta de catalogo no reconocida');
  }
  return values
      .map((value) => _normalizeCatalogImageFields(value, baseUrl))
      .toList(growable: false);
}

dynamic _normalizeCatalogImageFields(dynamic value, String baseUrl) {
  if (value is! Map) return value;
  final normalized = Map<String, dynamic>.from(value);
  const imageKeys = [
    'stream_icon',
    'cover',
    'movie_image',
    'image',
    'icon',
    'logo',
    'tvg_logo',
    'tvg-logo',
  ];
  for (final key in imageKeys) {
    final raw = normalized[key];
    if (raw is String && raw.trim().isNotEmpty) {
      normalized[key] = _resolveImageUrlForBase(raw, baseUrl);
    }
  }
  return normalized;
}

String _resolveImageUrlForBase(String raw, String baseUrl) {
  final normalized = NexoImageCacheManager.normalizeUrl(raw);
  if (normalized.isEmpty) return '';
  final uri = Uri.tryParse(normalized);
  final baseUri = Uri.tryParse(baseUrl);
  if (uri != null && uri.hasScheme) {
    final host = uri.host.toLowerCase();
    final isLoopback =
        host == '127.0.0.1' || host == 'localhost' || host == '::1';
    if (!isLoopback || baseUri == null || !baseUri.hasScheme) {
      return normalized;
    }
    return uri
        .replace(
          scheme: baseUri.scheme,
          host: baseUri.host,
          port: baseUri.hasPort ? baseUri.port : null,
        )
        .toString();
  }

  if (baseUri == null || !baseUri.hasScheme) return normalized;
  return baseUri.resolve(normalized).toString();
}

Map<String, dynamic>? _decodeContentDetail(String body) {
  final decoded = jsonDecode(body);
  return decoded is Map ? Map<String, dynamic>.from(decoded) : null;
}

class _ApiQueuedRequest {
  _ApiQueuedRequest(this.priority, this.run);
  final int priority;
  final Future<http.Response> Function() run;
  final result = Completer<http.Response>();
}

class ApiRequestException implements Exception {
  const ApiRequestException({
    required this.action,
    this.statusCode,
    this.temporaryBlock = false,
    this.retryAt,
    this.cause,
  });

  final String action;
  final int? statusCode;
  final bool temporaryBlock;
  final DateTime? retryAt;
  final Object? cause;

  @override
  String toString() {
    final status = statusCode == null ? '' : ' HTTP $statusCode';
    return temporaryBlock
        ? 'Servidor temporalmente bloqueado$status'
        : 'Fallo al consultar $action$status';
  }
}
