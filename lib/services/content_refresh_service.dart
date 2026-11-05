import 'dart:async';
import 'dart:developer' as developer;

import '../models/models.dart';
import '../state/app_state.dart';
import 'api_service.dart';

typedef ContentRefreshProgress = void Function(String message);
typedef ContentRefreshScopeProgress = void Function(
  String scope,
  ContentRefreshResult? result,
  Object? error,
);

class ContentRefreshResult {
  final int liveStreams;
  final int vodStreams;
  final int series;

  const ContentRefreshResult({
    required this.liveStreams,
    required this.vodStreams,
    required this.series,
  });

  bool get hasAnyContent => liveStreams > 0 || vodStreams > 0 || series > 0;
}

class ContentRefreshService {
  static final Map<String, Future<ContentRefreshResult>> _runningRefreshes = {};
  static final Map<String, Future<void>> _accountRefreshGates = {};
  static final Map<String, Map<_RefreshScope, Completer<ContentRefreshResult>>>
      _fullRefreshScopes = {};
  // ApiService already spaces network calls per host. Keep this small so the UI
  // stays responsive while still giving local cache writes a short breather.
  // ApiService already owns the per-host pacing/backoff. This short yield is
  // only to let progress text paint between large JSON decode/cache steps;
  // keeping an extra one-second delay here duplicated the network throttle.
  static const Duration _serverBreathingRoom = Duration(milliseconds: 30);
  static final Map<String, DateTime> _cooldownUntilByAccount = {};

  static Future<ContentRefreshResult> refreshLive({
    required Account account,
    required AppState state,
    ContentRefreshProgress? onProgress,
    bool manual = false,
  }) {
    return _refreshScoped(
      account: account,
      state: state,
      onProgress: onProgress,
      scope: _RefreshScope.live,
      manual: manual,
    );
  }

  static Future<ContentRefreshResult> refreshAll({
    required Account account,
    required AppState state,
    ContentRefreshProgress? onProgress,
    ContentRefreshScopeProgress? onScopeStarted,
    ContentRefreshScopeProgress? onScopeFinished,
    bool manual = false,
  }) async {
    final refreshKey = '${account.accountKey}|all';
    final activeRefresh = _runningRefreshes[refreshKey];
    if (activeRefresh != null) return activeRefresh;

    final scopes = <_RefreshScope, Completer<ContentRefreshResult>>{
      for (final scope in _RefreshScope.values)
        scope: Completer<ContentRefreshResult>(),
    };
    _fullRefreshScopes[refreshKey] = scopes;
    for (final result in scopes.values) {
      // Some sections may never be opened. Their failures are still delivered
      // to subscribers without becoming unhandled errors when nobody waits.
      unawaited(result.future
          .then<void>((_) {}, onError: (Object _, StackTrace __) {}));
    }

    final refresh = _enqueueForAccount(
      account,
      () => _refreshAllScopes(
        account: account,
        state: state,
        manual: manual,
        onProgress: onProgress,
        onScopeStarted: onScopeStarted,
        onScopeFinished: (name, result, error) {
          final scope = _RefreshScope.values.firstWhere((s) => s.name == name);
          final completion = scopes[scope]!;
          if (!completion.isCompleted) {
            if (error != null) {
              completion.completeError(error);
            } else if (result != null) {
              completion.complete(result);
            }
          }
          onScopeFinished?.call(name, result, error);
        },
      ),
    );
    _runningRefreshes[refreshKey] = refresh;
    try {
      return await refresh;
    } catch (error, stack) {
      for (final completion in scopes.values) {
        if (!completion.isCompleted) completion.completeError(error, stack);
      }
      rethrow;
    } finally {
      for (final completion in scopes.values) {
        if (!completion.isCompleted) {
          completion.completeError(StateError('Actualización interrumpida'));
        }
      }
      if (identical(_runningRefreshes[refreshKey], refresh)) {
        _runningRefreshes.remove(refreshKey);
        _fullRefreshScopes.remove(refreshKey);
      }
    }
  }

  static Future<ContentRefreshResult> refreshVod({
    required Account account,
    required AppState state,
    ContentRefreshProgress? onProgress,
    bool manual = false,
  }) {
    return _refreshScoped(
      account: account,
      state: state,
      onProgress: onProgress,
      scope: _RefreshScope.vod,
      manual: manual,
    );
  }

  static Future<ContentRefreshResult> refreshSeries({
    required Account account,
    required AppState state,
    ContentRefreshProgress? onProgress,
    bool manual = false,
  }) {
    return _refreshScoped(
      account: account,
      state: state,
      onProgress: onProgress,
      scope: _RefreshScope.series,
      manual: manual,
    );
  }

  static Future<ContentRefreshResult> _refreshScoped({
    required Account account,
    required AppState state,
    required _RefreshScope scope,
    required bool manual,
    ContentRefreshProgress? onProgress,
  }) async {
    _ensurePlaybackIdle(state, scope.name);

    final activeFullRefresh = _runningRefreshes['${account.accountKey}|all'];
    if (activeFullRefresh != null) {
      // Live TV must become usable as soon as its own catalog is ready, even
      // while a much larger movie/series response is still downloading.
      return _fullRefreshScopes['${account.accountKey}|all']?[scope]?.future ??
          activeFullRefresh;
    }

    final refreshKey = '${account.accountKey}|${scope.name}';
    final cooldownKey = _refreshCooldownKey(account, scope);
    final cooldownUntil = _cooldownUntilByAccount[cooldownKey];
    if (cooldownUntil != null && cooldownUntil.isAfter(DateTime.now())) {
      _logCooldown(scope.name, 'temporary_server_block', cooldownUntil);
      throw StateError('Actualizacion pausada temporalmente por el servidor');
    }

    final activeRefresh = _runningRefreshes[refreshKey];
    if (activeRefresh != null) return activeRefresh;

    state.beginContentRefresh(
      scope: scope.name,
      accountKey: account.accountKey,
      manual: manual,
      message: _statusLabel(scope, manual),
    );

    void reportProgress(String message) {
      state.updateContentRefresh(
        scope: scope.name,
        accountKey: account.accountKey,
        message: message,
      );
      onProgress?.call(message);
    }

    final refresh = _enqueueForAccount(
      account,
      () => _refreshSingleScope(
        account: account,
        state: state,
        scope: scope,
        manual: manual,
        validateSession: true,
        markCompletion: true,
        onProgress: reportProgress,
      ),
    );
    _runningRefreshes[refreshKey] = refresh;
    try {
      final result = await refresh;
      _cooldownUntilByAccount.remove(cooldownKey);
      return result;
    } catch (error) {
      if (_shouldApplyFailedCooldown(error)) {
        _cooldownUntilByAccount[cooldownKey] = _failedCooldownDeadline(error);
        _logCooldown(
          scope.name,
          'refresh_failure',
          _cooldownUntilByAccount[cooldownKey]!,
        );
      }
      rethrow;
    } finally {
      if (identical(_runningRefreshes[refreshKey], refresh)) {
        _runningRefreshes.remove(refreshKey);
      }
      state.endContentRefresh(
        scope: scope.name,
        accountKey: account.accountKey,
      );
    }
  }

  static String _statusLabel(_RefreshScope scope, bool manual) {
    if (!manual) return 'Actualizando contenido';
    return switch (scope) {
      _RefreshScope.live => 'Actualizando TV en directo',
      _RefreshScope.vod => 'Actualizando cine',
      _RefreshScope.series => 'Actualizando series',
    };
  }

  static String _refreshCooldownKey(Account account, _RefreshScope scope) {
    return '${account.accountKey}|${scope.name}';
  }

  static bool _shouldApplyFailedCooldown(Object error) {
    if (error is ApiRequestException) {
      return error.temporaryBlock && error.retryAt != null;
    }
    // Local cancellation, account changes and playback starting are not a
    // server ban. Never turn them into a 30-minute refresh lockout.
    return false;
  }

  static DateTime _failedCooldownDeadline(Object error) =>
      (error as ApiRequestException).retryAt!;

  static void _logCooldown(String scope, String reason, DateTime until) {
    final remaining =
        until.difference(DateTime.now()).inSeconds.clamp(0, 86400);
    developer.log(
      'cooldown scope=$scope reason=$reason remainingSec=$remaining',
      name: 'NexoRefresh',
    );
  }

  static Future<T> _enqueueForAccount<T>(
    Account account,
    Future<T> Function() action,
  ) {
    final key = account.accountKey;
    final previous = _accountRefreshGates[key] ?? Future<void>.value();
    final operation = previous.catchError((_) {}).then((_) => action());
    final gate = operation.then<void>((_) {}, onError: (_, __) {});
    _accountRefreshGates[key] = gate;
    gate.whenComplete(() {
      if (identical(_accountRefreshGates[key], gate)) {
        _accountRefreshGates.remove(key);
      }
    });
    return operation;
  }

  static Future<ContentRefreshResult> _refreshSingleScope({
    required Account account,
    required AppState state,
    required _RefreshScope scope,
    required bool manual,
    required bool validateSession,
    required bool markCompletion,
    ContentRefreshProgress? onProgress,
  }) async {
    _ensureActiveAccount(account, state);
    _ensurePlaybackIdle(state, scope.name);
    if (validateSession) {
      final isAuthorized = await state.validateActiveAccount();
      if (!isAuthorized) {
        throw StateError(
            'La cuenta no esta autorizada para actualizar contenido');
      }
    }

    final api = ApiService(account);

    final cachedLiveCategories =
        state.getAccountCache(account, 'live_cats', allowExpired: true);
    final cachedLiveStreams =
        state.getAccountCache(account, 'live_streams', allowExpired: true);
    final cachedVodCategories =
        state.getAccountCache(account, 'vod_cats', allowExpired: true);
    final cachedVodStreams =
        state.getAccountCache(account, 'vod_streams', allowExpired: true);
    final cachedSeriesCategories =
        state.getAccountCache(account, 'series_cats', allowExpired: true);
    final cachedSeries =
        state.getAccountCache(account, 'series', allowExpired: true);

    var liveCategories =
        cachedLiveCategories is List ? cachedLiveCategories : [];
    var liveStreams = cachedLiveStreams is List ? cachedLiveStreams : [];
    var vodCategories = cachedVodCategories is List ? cachedVodCategories : [];
    var vodStreams = cachedVodStreams is List ? cachedVodStreams : [];
    var seriesCategories =
        cachedSeriesCategories is List ? cachedSeriesCategories : [];
    var series = cachedSeries is List ? cachedSeries : [];

    if (scope == _RefreshScope.live) {
      final fresh = await Future.wait<List>([
        _fetchStep(
          'Actualizando categorias de TV',
          onProgress,
          api.getLiveCategories,
          waitAfter: false,
        ),
        _fetchStep(
          'Actualizando canales',
          onProgress,
          api.getLiveStreams,
          waitAfter: false,
        ),
      ]);
      final freshCategories = fresh[0];
      final freshStreams = fresh[1];
      liveCategories = _keepPreviousIfBlocked(freshCategories, liveCategories);
      liveStreams = _keepPreviousIfBlocked(freshStreams, liveStreams);
      state.setAccountCache(
        account,
        'live_cats',
        liveCategories,
        scheduleSave: false,
      );
      state.setAccountCache(
        account,
        'live_streams',
        liveStreams,
        scheduleSave: false,
      );
    } else if (scope == _RefreshScope.vod) {
      final fresh = await Future.wait<List>([
        _fetchStep(
          'Actualizando categorias de peliculas',
          onProgress,
          api.getVodCategories,
          waitAfter: false,
        ),
        _fetchStep(
          'Actualizando peliculas',
          onProgress,
          api.getVodStreams,
          waitAfter: false,
        ),
      ]);
      final freshCategories = fresh[0];
      final freshStreams = fresh[1];
      vodCategories = _keepPreviousIfBlocked(freshCategories, vodCategories);
      vodStreams = _keepPreviousIfBlocked(freshStreams, vodStreams);
      state.setAccountCache(
        account,
        'vod_cats',
        vodCategories,
        scheduleSave: false,
      );
      state.setAccountCache(
        account,
        'vod_streams',
        vodStreams,
        scheduleSave: false,
      );
    } else {
      final fresh = await Future.wait<List>([
        _fetchStep(
          'Actualizando categorias de series',
          onProgress,
          api.getSeriesCategories,
          waitAfter: false,
        ),
        _fetchStep(
          'Actualizando series',
          onProgress,
          api.getSeries,
          waitAfter: false,
        ),
      ]);
      final freshCategories = fresh[0];
      final freshSeries = fresh[1];
      seriesCategories =
          _keepPreviousIfBlocked(freshCategories, seriesCategories);
      series = _keepPreviousIfBlocked(freshSeries, series);
      state.setAccountCache(
        account,
        'series_cats',
        seriesCategories,
        scheduleSave: false,
      );
      state.setAccountCache(
        account,
        'series',
        series,
        scheduleSave: false,
      );
    }

    _ensureActiveAccount(account, state);
    if (markCompletion) {
      await state.markContentRefreshed(
        account,
        scope: scope.name,
        manual: manual,
        message: _completedLabel(scope),
      );
      await state.flushPersistentCache();
    }
    return ContentRefreshResult(
      liveStreams: liveStreams.length,
      vodStreams: vodStreams.length,
      series: series.length,
    );
  }

  static Future<ContentRefreshResult> _refreshAllScopes({
    required Account account,
    required AppState state,
    required bool manual,
    ContentRefreshProgress? onProgress,
    ContentRefreshScopeProgress? onScopeStarted,
    ContentRefreshScopeProgress? onScopeFinished,
  }) async {
    _ensureActiveAccount(account, state);
    final isAuthorized = await state.validateActiveAccount();
    if (!isAuthorized) {
      throw StateError(
          'La cuenta no esta autorizada para actualizar contenido');
    }

    var liveStreams = 0;
    var vodStreams = 0;
    var series = 0;
    Object? lastError;
    var completedScopes = 0;

    const scopes = [
      _RefreshScope.live,
      _RefreshScope.vod,
      _RefreshScope.series,
    ];

    for (final scope in scopes) {
      _ensureActiveAccount(account, state);
      _ensurePlaybackIdle(state, scope.name);
      final cooldownKey = _refreshCooldownKey(account, scope);
      final cooldownUntil = _cooldownUntilByAccount[cooldownKey];
      if (cooldownUntil != null && cooldownUntil.isAfter(DateTime.now())) {
        lastError = StateError(
          'Actualizacion pausada temporalmente por el servidor',
        );
        _logCooldown(scope.name, 'temporary_server_block', cooldownUntil);
        onScopeFinished?.call(scope.name, null, lastError);
        continue;
      }
      final label = _statusLabel(scope, manual);
      state.beginContentRefresh(
        scope: scope.name,
        accountKey: account.accountKey,
        manual: manual,
        message: label,
      );
      onProgress?.call(label);
      onScopeStarted?.call(scope.name, null, null);

      try {
        final result = await _refreshSingleScope(
          account: account,
          state: state,
          scope: scope,
          manual: manual,
          validateSession: false,
          markCompletion: false,
          onProgress: (message) {
            state.updateContentRefresh(
              scope: scope.name,
              accountKey: account.accountKey,
              message: message,
            );
            onProgress?.call(message);
          },
        );
        liveStreams = result.liveStreams;
        vodStreams = result.vodStreams;
        series = result.series;
        completedScopes++;
        // Persist live TV as soon as it is ready. A full refresh may continue
        // with much larger VOD/series catalogs; saving this small first scope
        // keeps the next TV launch instant even if Android stops the app while
        // the background catalog work is still running.
        if (scope == _RefreshScope.live) {
          await state.flushPersistentCache();
        }
        onScopeFinished?.call(scope.name, result, null);
      } catch (error) {
        lastError = error;
        onScopeFinished?.call(scope.name, null, error);
        if (_shouldApplyFailedCooldown(error)) {
          final cooldownKey = _refreshCooldownKey(account, scope);
          _cooldownUntilByAccount[cooldownKey] = _failedCooldownDeadline(error);
          _logCooldown(
            scope.name,
            'refresh_failure',
            _cooldownUntilByAccount[cooldownKey]!,
          );
        }
      } finally {
        state.endContentRefresh(
          scope: scope.name,
          accountKey: account.accountKey,
        );
      }

      if (scope != scopes.last) {
        onProgress?.call('Esperando al servidor...');
        await Future.delayed(_serverBreathingRoom * 2);
      }
    }

    if (completedScopes == 0 && lastError != null) {
      throw lastError;
    }

    final result = ContentRefreshResult(
      liveStreams: liveStreams,
      vodStreams: vodStreams,
      series: series,
    );
    await state.markContentRefreshed(
      account,
      scope: 'all',
      manual: manual,
      message: completedScopes == scopes.length
          ? 'Contenido actualizado'
          : 'Contenido actualizado parcialmente',
    );
    await state.flushPersistentCache();
    return result;
  }

  static Future<List> _fetchStep(
    String label,
    ContentRefreshProgress? onProgress,
    Future<List> Function() action, {
    bool waitAfter = true,
  }) async {
    onProgress?.call(label);
    await Future.delayed(_serverBreathingRoom);
    final result = await action();
    if (waitAfter) {
      await Future.delayed(_serverBreathingRoom);
    }
    return result;
  }

  static String _completedLabel(_RefreshScope scope) {
    return switch (scope) {
      _RefreshScope.live => 'TV en directo actualizada',
      _RefreshScope.vod => 'Peliculas actualizadas',
      _RefreshScope.series => 'Series actualizadas',
    };
  }

  static List _keepPreviousIfBlocked(List fresh, dynamic previous) {
    if (fresh.isNotEmpty || previous is! List || previous.isEmpty) {
      return fresh;
    }
    return previous;
  }

  static void _ensureActiveAccount(Account account, AppState state) {
    if (state.activeAccountKey != account.accountKey) {
      throw StateError('La cuenta activa cambio durante la actualizacion');
    }
  }

  static void _ensurePlaybackIdle(AppState state, String scope) {
    if (!state.playbackActive) return;
    developer.log(
      'refresh_blocked scope=$scope reason=player_open',
      name: 'NexoRefresh',
    );
    throw StateError(
      'Actualizacion pausada mientras se reproduce contenido',
    );
  }
}

enum _RefreshScope { live, vod, series }
