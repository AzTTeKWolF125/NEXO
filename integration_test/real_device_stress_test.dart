import 'dart:async';
import 'dart:convert';

import 'package:crypto/crypto.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:provider/provider.dart';

import 'package:nexo_player/main.dart' as app;
import 'package:nexo_player/screens/player_screen_native.dart';
import 'package:nexo_player/screens/account_selection_screen.dart';
import 'package:nexo_player/screens/login_screen.dart';
import 'package:nexo_player/screens/live_tab.dart';
import 'package:nexo_player/screens/vod_tab.dart';
import 'package:nexo_player/screens/series_tab.dart';
import 'package:nexo_player/services/player_manager.dart';
import 'package:nexo_player/state/app_state.dart';
import 'package:nexo_player/video_engine/android_video_engine.dart';
import 'package:nexo_player/widgets/common.dart';
import 'package:nexo_player/widgets/tv_controls.dart';
import 'package:nexo_player/widgets/player_track_sheet.dart';
import 'package:nexo_player/widgets/account_profile.dart';

const _useSavedAccount = bool.fromEnvironment('NEXO_USE_SAVED_TEST_ACCOUNT');
const _integrationMode = bool.fromEnvironment('NEXO_INTEGRATION_TEST');
const _vodTestTitle = String.fromEnvironment('NEXO_VOD_TEST_TITLE');
const _seriesTestTitle = String.fromEnvironment('NEXO_SERIES_TEST_TITLE');
const _channelChanges = int.fromEnvironment(
  'NEXO_STRESS_CHANNELS',
  defaultValue: 50,
);
const _soakMinutes = int.fromEnvironment(
  'NEXO_SOAK_MINUTES',
  defaultValue: 30,
);
const _vodSoakMinutes = int.fromEnvironment(
  'NEXO_VOD_SOAK_MINUTES',
  defaultValue: _soakMinutes,
);
const _seriesSoakMinutes = int.fromEnvironment(
  'NEXO_SERIES_SOAK_MINUTES',
  defaultValue: 5,
);
const _pauseMinutes = int.fromEnvironment(
  'NEXO_PAUSE_MINUTES',
  defaultValue: 4,
);
const _channelDelaySeconds = int.fromEnvironment(
  'NEXO_CHANNEL_DELAY_SECONDS',
  defaultValue: 5,
);
const _sectionCycles = int.fromEnvironment(
  'NEXO_SECTION_CYCLES',
  defaultValue: 30,
);
const _scrollFlingCount = int.fromEnvironment(
  'NEXO_SCROLL_FLINGS',
  defaultValue: 80,
);

final _qaEvents = <Map<String, Object?>>[];
final _qaReport = <String, Object?>{};
late AppState _qaState;
_TrackChoice? _pendingTrackRestore;

void _record(String phase, [Map<String, Object?> values = const {}]) {
  if (_qaEvents.length >= 1200) {
    _qaEvents.removeAt(0);
    _qaReport['eventHistoryTruncated'] = true;
  }
  _qaEvents.add({'phase': phase, 'utc': DateTime.now().toUtc().toIso8601String(), ...values});
}

void main() {
  final binding = IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets(
    'recorrido real: navegacion, catalogo, zapping, pistas y reproduccion larga',
    (tester) async {
      expect(_integrationMode, isTrue,
          reason: 'Compila con NEXO_INTEGRATION_TEST=true para que el arnés observe los errores reales.');
      final package = await PackageInfo.fromPlatform();
      expect(package.packageName, 'com.nexo.player.dev',
          reason: 'El recorrido exige el paqueteDEV; no debe ejecutarse sobre producción.');
      _qaEvents.clear();
      _qaReport
        ..clear()
        ..addAll({
          'schema': 1,
          'package': package.packageName,
          'versionName': package.version,
          'versionCode': package.buildNumber,
          'startedUtc': DateTime.now().toUtc().toIso8601String(),
          'savedAccountOnly': true,
          'nativeSurfaceScreenshotVerified': false,
          'visualEvidenceScope': 'Native analytics/clock are real; Flutter screenshots cannot certify a SurfaceView. Root captures native device screenshots separately.',
          'requested': {'liveMinutes': _soakMinutes, 'vodMinutes': _vodSoakMinutes,
            'seriesMinutes': _seriesSoakMinutes, 'pauseMinutes': _pauseMinutes,
            'channelChanges': _channelChanges, 'sectionCycles': _sectionCycles},
          'events': _qaEvents,
        });
      binding.reportData = {'real_device_stress': _qaReport};
      try {
      expect(
          [_soakMinutes, _vodSoakMinutes, _seriesSoakMinutes, _pauseMinutes]
              .every((minutes) => minutes >= 0),
          isTrue,
          reason: 'Las duraciones del ensayo no pueden ser negativas');
      await app.main();
      await _pumpUntil(tester, () => find.byType(app.NexoApp).evaluate().isNotEmpty,
          timeout: const Duration(seconds: 30), stage: 'AppState cargado');
      _qaState = tester.widget<app.NexoApp>(find.byType(app.NexoApp)).appState;
      expect(_qaState.accounts, isNotEmpty,
          reason: 'El ensayo requiere una cuenta DEV ya guardada; no crea cuentas ni introduce credenciales.');
      _emitLaunchMetadata(_qaState);
      await _pumpUntil(
        tester,
        () =>
            find.byType(LoginScreen).evaluate().isNotEmpty ||
            find.byType(AccountSelectionScreen).evaluate().isNotEmpty ||
            _liveEntry().evaluate().isNotEmpty,
        timeout: const Duration(seconds: 30),
      );

      if (find.byType(AccountSelectionScreen).evaluate().isNotEmpty) {
        final context = tester.element(find.byType(AccountSelectionScreen));
        final state = Provider.of<AppState>(context, listen: false);
        expect(state.accounts, isNotEmpty,
            reason: 'No hay una cuenta guardada en NEXO DEV');
        final account = state.activeAccount ?? state.accounts.first;
        expect(!account.isLocal && !account.channelsOnly, isTrue,
            reason: 'El ensayo completo necesita una cuenta de catálogo, '
                'fuera del modo Solo canales');
        final profile = find.descendant(of: find.byType(AccountSelectionScreen),
          matching: find.byWidgetPredicate((widget) => widget is AccountAvatar &&
            widget.account.launcherAccountId == account.launcherAccountId,
            description: 'avatar del perfil guardado'));
        expect(profile, findsWidgets,
            reason: 'No se encontró el perfil guardado de pruebas');
        await _tapVisible(tester, profile, 'perfil guardado');
        await _pumpUntil(
          tester,
          () =>
              _liveEntry().evaluate().isNotEmpty ||
              find.byType(LoginScreen).evaluate().isNotEmpty,
          timeout: const Duration(seconds: 90),
        );
      }

      if (find.byType(LoginScreen).evaluate().isNotEmpty) {
            fail('NEXO_USE_SAVED_TEST_ACCOUNT=true requiere una cuenta ya '
                'configurada y accesible en NEXO DEV. Apareció el login; '
                'configura la cuenta sin borrar sus datos y repite el ensayo.');
      }

      await _pumpUntil(
        tester,
        () => _liveEntry().evaluate().isNotEmpty,
        timeout: const Duration(seconds: 90),
      );

      // 30 entradas/salidas reales repartidas entre las tres secciones.
      final sections = <(Finder Function(), String, Type)>[
        (_liveEntry, 'live', LiveTab),
        (
          () => _sectionEntry('vod'),
          'vod',
          VodTab
        ),
        (
          () => _sectionEntry('series'),
          'series',
          SeriesTab
        ),
      ];
      for (var cycle = 0; cycle < _sectionCycles; cycle++) {
        final section = sections[cycle % sections.length];
        final target = section.$1();
        expect(target, findsWidgets,
            reason: 'Falta la entrada al apartado ${section.$2}');
        await _openCatalogSection(tester, target,
            scope: section.$2, screen: section.$3);
        debugPrint('NEXO_QA phase=section scope=${section.$2} cycle=$cycle');
        _record('section', {'scope': section.$2, 'cycle': cycle});
        await tester.pump(const Duration(milliseconds: 450));
        await _returnToRoot(tester);
      }
      _qaReport['sectionCyclesCompleted'] = _sectionCycles;

      await _openCatalogSection(tester, _liveEntry(),
          scope: 'live', screen: LiveTab);
      debugPrint('NEXO_QA phase=live_catalog');
      await _pumpUntil(
        tester,
        () => find.byType(ContentCard).evaluate().isNotEmpty,
        timeout: const Duration(seconds: 60),
        stage: 'canales del catálogo live',
      );

      // Recorre suficiente distancia para reciclar entre 500 y 2.000 cards,
      // sin esperar a que descarguen las imagenes que ya salieron de pantalla.
      final scrollable = find.byType(Scrollable);
      for (var i = 0;
          i < _scrollFlingCount && scrollable.evaluate().isNotEmpty;
          i++) {
        await tester.fling(
          scrollable.last,
          const Offset(0, -1100),
          6500,
        );
        await tester.pump(const Duration(milliseconds: 35));
      }
      for (var i = 0; i < 12 && scrollable.evaluate().isNotEmpty; i++) {
        await tester.fling(scrollable.last, const Offset(0, 1200), 7000);
        await tester.pump(const Duration(milliseconds: 35));
      }

      final cards = find.byType(ContentCard).hitTestable();
      expect(cards, findsWidgets);
      await _tapVisible(tester, cards.first, 'canal visible');
      await tester.pump();
      await _pumpUntil(
        tester,
        () => find.byType(PlayerScreenNative).evaluate().isNotEmpty,
        timeout: const Duration(seconds: 10),
      );
      final player = tester.widget<PlayerScreenNative>(
        find.byType(PlayerScreenNative),
      );
      final playlist = player.playlist;
      expect(playlist, isNotNull,
          reason: 'El ensayo requiere una lista real de canales');
      expect(playlist!.length, greaterThan(1),
          reason: 'El ensayo requiere al menos dos canales distintos');
      var expectedIndex = player.playlistIndex;
      var direction = 1;
      var diagnostics = await _waitForNativeChannel(
        tester,
        playlist[expectedIndex],
      );

      for (var change = 0; change < _channelChanges; change++) {
        if (expectedIndex == playlist.length - 1) direction = -1;
        if (expectedIndex == 0) direction = 1;
        expectedIndex += direction;
        final before = diagnostics;
        final changeClock = Stopwatch()..start();
        final key = direction > 0
            ? LogicalKeyboardKey.channelUp
            : LogicalKeyboardKey.channelDown;
        await simulateKeyDownEvent(key);
        await simulateKeyUpEvent(key);
        diagnostics = await _waitForNativeChannel(
          tester,
          playlist[expectedIndex],
          previousOperation: (before['operationSerial'] as num).toInt(),
          previousGeneration: (before['generation'] as num).toInt(),
        );
        _record('channel_change', {'index': change + 1,
          'requestToObservedFrameMs': changeClock.elapsedMilliseconds,
          ..._safeDiagnostics(diagnostics)});
        await _waitRealTime(
          tester,
          const Duration(seconds: _channelDelaySeconds),
        );
        diagnostics = await AndroidVideoEngine.instance.getPlaybackAnalytics();
        _assertNativeConnectionMetrics(diagnostics, requireTracking: true);
        expect(diagnostics['firstFrame'], isTrue,
            reason: 'Cambio $change no mantiene un primer cuadro válido');
        expect(
            _channelIdentities(playlist[expectedIndex])
                .contains(diagnostics['streamIdentity']),
            isTrue,
            reason: 'Cambio $change reproduce otro canal');
      }
      _qaReport['channelChangesCompleted'] = _channelChanges;
      final originalLiveTracks = await _TrackChoice.capture();
      _pendingTrackRestore = originalLiveTracks;

      // Los cambios de pista se hacen sobre el motor real, no sobre mocks.
      for (var round = 0; round < 8; round++) {
        final audio = await PlayerManager.instance.getAudioTracks();
        if (audio.length > 1) {
          final id = '${audio[round % audio.length]['id'] ?? ''}';
          if (id.isNotEmpty) await PlayerManager.instance.selectAudioTrack(id);
        }
        final subtitles = await PlayerManager.instance.getSubtitleTracks();
        if (subtitles.isNotEmpty) {
          final id = '${subtitles[round % subtitles.length]['id'] ?? ''}';
          await PlayerManager.instance.selectSubtitleTrack(
            round.isEven && id.isNotEmpty ? id : null,
          );
        }
        await _waitRealTime(tester, const Duration(milliseconds: 900));
        await _validateNativeTrackSelections('live cambio de pistas $round');
      }
      await originalLiveTracks.restore();
      _pendingTrackRestore = null;

      await _observeLive(tester, _channelIdentities(playlist[expectedIndex]));

      await _exerciseOnDemandPlayback(tester);
      _qaReport['status'] = 'passed';
      } finally {
        // Own UI only; do not clear data, replace accounts or control another app.
        if (find.byType(PlayerScreenNative).evaluate().isNotEmpty) {
          try {
            await _pendingTrackRestore?.restore();
            await _closePlayer(tester);
          }
          catch (_) { _qaReport['cleanupFailed'] = true; }
        }
        _qaReport['finishedUtc'] = DateTime.now().toUtc().toIso8601String();
        _qaReport['endedWithoutPlayback'] = find.byType(PlayerScreenNative).evaluate().isEmpty;
        binding.reportData = {'real_device_stress': _qaReport};
      }
    },
    skip: !_useSavedAccount,
    timeout: const Timeout(Duration(
      minutes: _soakMinutes +
          _vodSoakMinutes +
          _seriesSoakMinutes +
          _pauseMinutes +
          30,
    )),
  );
}

void _emitLaunchMetadata(AppState state) {
  final account = state.activeAccount ?? state.accounts.first;
  String safeTitle(String title) {
    var value = title.replaceAll(RegExp(r'https?://\S+', caseSensitive: false), '[URL REDACTED]');
    for (final saved in state.accounts) {
      for (final secret in [saved.baseUrl, saved.username, saved.password]) {
        if (secret.isNotEmpty) {
          value = value.replaceAll(RegExp(RegExp.escape(secret), caseSensitive: false), '[REDACTED]');
        }
      }
    }
    return value.length > 100 ? value.substring(0, 100) : value;
  }
  final items = state.watchHistory.where((item) =>
      (item.type == 'vod' || item.type == 'series') &&
      item.accountKey == account.continueAccountKey &&
      RegExp(r'^[A-Za-z0-9_.-]{1,64}$').hasMatch(item.id)).take(12).map((item) => <String, Object?>{
        'id': item.id, 'type': item.type, 'title': safeTitle(item.title),
        'progressSeconds': item.progressSeconds,
      }).toList();
  final metadata = <String, Object?>{
    'account': {'launcherAccountId': account.launcherAccountId},
    'watchedItems': items,
  };
  // Keep one Android log line below its usual payload limit. URL-valued legacy
  // IDs are omitted; the private host helper never needs stored credentials.
  while (utf8.encode(jsonEncode(metadata)).length > 3400 && items.isNotEmpty) {
    items.removeLast();
  }
  debugPrint('NEXO_QA_LAUNCH_METADATA ${jsonEncode(metadata)}');
  _qaReport['launchMetadata'] = metadata;
}

Map<String, Object?> _safeDiagnostics(Map<String, dynamic> diagnostics) {
  const allowed = ['operationSerial', 'generation', 'streamIdentity', 'engine',
    'sourceProfile', 'decoder', 'prepared', 'firstFrame', 'surfaceValid',
    'resumeSeekPending', 'resumePresentationBlocked', 'videoOutputFps',
    'videoDecodeFps', 'requestedPlaybackSpeed', 'playbackClockRatio',
    'normalRateRecoveryUsed', 'activeTrackedStreamConnections',
    'maxTrackedStreamConnections', 'streamConnectionsTracked', 'releasesInFlight'];
  return {for (final key in allowed)
    if (diagnostics[key] == null || diagnostics[key] is num || diagnostics[key] is bool ||
      (diagnostics[key] is String && RegExp(r'^[A-Za-z0-9_.:-]{0,80}$').hasMatch(diagnostics[key] as String)))
      key: diagnostics[key]};
}

Finder _sectionEntry(String scope) {
  final mobile = find.byKey(ValueKey('mobile-nav-$scope')).hitTestable();
  if (mobile.evaluate().isNotEmpty) return mobile;
  final label = switch (scope) {'live' => 'En directo', 'vod' => 'Películas',
    'series' => 'Series', _ => 'Inicio'};
  final rail = find.descendant(of: find.byKey(const ValueKey('tv-navigation-rail')),
    matching: find.byTooltip(label)).hitTestable();
  if (rail.evaluate().isNotEmpty) return rail;
  final homeCard = find.byKey(ValueKey('mobile-home-section-$scope')).hitTestable();
  if (homeCard.evaluate().isNotEmpty) return homeCard;
  return _visibleText(switch (scope) {
    'live' => RegExp(r'^(TV EN DIRECTO|LIVE TV|EN DIRECTO)$', caseSensitive: false),
    'vod' => RegExp(r'^(CINE|PEL[IÍ]CULAS)$', caseSensitive: false),
    'series' => RegExp(r'^SERIES$', caseSensitive: false),
    _ => RegExp(r'^INICIO$', caseSensitive: false)});
}

Finder _actionButton(String label) => find.byWidgetPredicate(
  (widget) => widget is TvFocusButton && widget.label == label && widget.onPressed != null,
  description: 'botón habilitado $label');

Future<void> _tapVisible(WidgetTester tester, Finder target, String stage) async {
  expect(target, findsWidgets, reason: 'Falta el control real de $stage');
  await tester.ensureVisible(target.first);
  await tester.pump(const Duration(milliseconds: 180));
  final visible = target.hitTestable();
  expect(visible, findsWidgets, reason: 'El control de $stage no está visible/interactivo');
  await tester.tap(visible.first);
  await tester.pump();
}

Future<void> _searchCatalog(WidgetTester tester, String query) async {
  final search = find.byType(SearchBar2);
  expect(search, findsOneWidget);
  final field = find.descendant(of: search, matching: find.byType(TextField));
  if (field.evaluate().isNotEmpty) {
    await _tapVisible(tester, field, 'búsqueda móvil');
    await tester.enterText(field, query);
    FocusManager.instance.primaryFocus?.unfocus();
    await SystemChannels.textInput.invokeMethod<void>('TextInput.hide');
    _record('search_input', {'method': 'flutter_text_field'});
  } else {
    await _tapVisible(tester, search, 'búsqueda TV');
    await _pumpUntil(tester, () => find.text('LISTO').hitTestable().evaluate().isNotEmpty,
      timeout: const Duration(seconds: 10), stage: 'teclado visible TV');
    await _tapVisible(tester, find.text('LIMPIAR').hitTestable(), 'limpiar búsqueda');
    for (final rune in query.toLowerCase().runes) {
      final character = String.fromCharCode(rune);
      await _tapVisible(tester, find.text(character == ' ' ? 'ESPACIO' : character).hitTestable(), 'tecla de búsqueda');
    }
    await _tapVisible(tester, find.text('LISTO').hitTestable(), 'confirmar búsqueda');
    _record('search_input', {'method': 'tv_visible_keyboard_keys'});
  }
  await _waitRealTime(tester, const Duration(milliseconds: 650));
}

Future<void> _revealPlayerControls(WidgetTester tester) async {
  if (find.byTooltip('Salir').hitTestable().evaluate().isNotEmpty) return;
  final rect = tester.getRect(find.byType(PlayerScreenNative));
  await tester.tapAt(Offset(rect.left + rect.width * .75, rect.top + rect.height * .30));
  await _pumpUntil(tester, () => find.byTooltip('Salir').hitTestable().evaluate().isNotEmpty,
      timeout: const Duration(seconds: 5), stage: 'controles del reproductor');
}

Future<void> _closePlayer(WidgetTester tester) async {
  await _revealPlayerControls(tester);
  await _tapVisible(tester, find.byTooltip('Salir').hitTestable(), 'salir del reproductor');
  await _pumpUntil(tester, () => find.byType(PlayerScreenNative).evaluate().isEmpty,
      timeout: const Duration(seconds: 10), stage: 'salida real del player');
  final clock = Stopwatch()..start();
  while (clock.elapsed < const Duration(seconds: 20)) {
    final diagnostics = await AndroidVideoEngine.instance.getPlaybackAnalytics();
    if (diagnostics['firstFrame'] == false && diagnostics['prepared'] == false &&
        diagnostics['releasesInFlight'] is num && diagnostics['releasesInFlight'] == 0) {
      _record('player_closed', _safeDiagnostics(diagnostics));
      return;
    }
    await _waitRealTime(tester, const Duration(milliseconds: 200));
  }
  fail('El motor no confirmó cierre y liberaciones pendientes cero en20segundos');
}

class _TrackChoice {
  _TrackChoice(this.audio, this.subtitles);
  final List<String> audio;
  final List<String> subtitles;
  static Future<_TrackChoice> capture() async => _TrackChoice(
    _selectedTrackIds(await PlayerManager.instance.getAudioTracks()),
    _selectedTrackIds(await PlayerManager.instance.getSubtitleTracks()));
  Future<void> restore() async {
    if (audio.isNotEmpty) await PlayerManager.instance.selectAudioTrack(audio.single);
    await PlayerManager.instance.selectSubtitleTrack(subtitles.isEmpty ? null : subtitles.single);
    await _validateNativeTrackSelections('pistas originales restauradas');
  }
}

Future<void> _observeLive(WidgetTester tester, Set<String> identities) async {
  final watch = Stopwatch()..start();
  final initial = PlayerManager.instance.currentPosition;
  var previous = initial;
  var lastAdvanceMs = 0;
  var lastVideoMs = 0;
  var reportedMinutes = 0;
  final target = Duration(minutes: _soakMinutes);
  while (watch.elapsed < target) {
    final remaining = target - watch.elapsed;
    await _waitRealTime(tester, remaining < const Duration(seconds: 5) ? remaining : const Duration(seconds: 5));
    final diagnostics = await AndroidVideoEngine.instance.getPlaybackAnalytics();
    _assertNativeConnectionMetrics(diagnostics, requireTracking: true);
    expect(diagnostics['firstFrame'], isTrue);
    expect(diagnostics['surfaceValid'], isTrue);
    expect(identities.contains(diagnostics['streamIdentity']), isTrue,
      reason: 'Live cambió de destino durante la observación');
    final position = PlayerManager.instance.currentPosition;
    if (position > previous) lastAdvanceMs = watch.elapsedMilliseconds;
    final fps = diagnostics['videoOutputFps'];
    if (fps is num && fps > .5) lastVideoMs = watch.elapsedMilliseconds;
    expect(watch.elapsedMilliseconds - lastAdvanceMs, lessThan(25000),
      reason: 'Live no avanzó durante25segundos');
    expect(watch.elapsedMilliseconds - lastVideoMs, lessThan(25000),
      reason: 'Live no informó salida de cuadros durante25segundos');
    previous = position;
    if (watch.elapsed.inMinutes > reportedMinutes) {
      reportedMinutes = watch.elapsed.inMinutes;
      _record('live_sample', {'observedSeconds': watch.elapsedMilliseconds / 1000,
        'positionMs': position.inMilliseconds, ..._safeDiagnostics(diagnostics)});
      debugPrint('NEXO_QA phase=live observedMinutes=$reportedMinutes firstFrame=true');
    }
  }
  _qaReport['liveObservedSeconds'] = watch.elapsedMilliseconds / 1000;
  _record('live_completed', {'observedSeconds': watch.elapsedMilliseconds / 1000,
    'positionAdvanceMs': (PlayerManager.instance.currentPosition - initial).inMilliseconds});
}

Set<String> _channelIdentities(Map<String, String> item) => [
      item['url'],
      item['fallbackUrl'],
      item['fallbackUrl2'],
    ]
        .whereType<String>()
        .map((url) => url.trim())
        .where((url) => url.isNotEmpty)
        .map((url) =>
            sha256.convert(utf8.encode(url)).toString().substring(0, 24))
        .toSet();

Set<String> _playerIdentities(PlayerScreenNative player) => _channelIdentities({
      if (player.playlist != null) ...player.playlist![player.playlistIndex],
      'url': player.primaryUrl,
      'fallbackUrl': player.fallbackUrl ?? '',
    });

void _assertNativeConnectionMetrics(
  Map<String, dynamic> diagnostics, {
  bool requireTracking = false,
}) {
  for (final key in [
    'operationSerial',
    'generation',
    'activeTrackedStreamConnections',
    'maxTrackedStreamConnections',
  ]) {
    expect(diagnostics[key], isA<num>(),
        reason: 'Falta la métrica nativa $key; no se puede asumir cero');
  }
  expect(diagnostics['firstFrame'], isA<bool>());
  expect(diagnostics['streamIdentity'], isA<String>());
  expect(diagnostics['streamConnectionsTracked'], isA<bool>());
  expect(diagnostics['sourceProfile'], isA<String>());
  if (requireTracking) {
    expect(diagnostics['streamConnectionsTracked'], isTrue,
        reason: 'No hay seguimiento fiable de conexiones del stream');
  }
  // HLS can legitimately fetch a playlist and segments on several sockets.
  // Count sockets as sockets; the single continuous TS request is the route
  // on which <=1 is meaningful. Neither measurement equals XUI account slots.
  if (diagnostics['streamConnectionsTracked'] == true &&
      diagnostics['sourceProfile'] == 'ts') {
    expect(diagnostics['activeTrackedStreamConnections'], lessThanOrEqualTo(1),
        reason: 'Se observaron varias conexiones de reproducción activas');
    expect(diagnostics['maxTrackedStreamConnections'], lessThanOrEqualTo(1),
        reason: 'Hubo un solapamiento de conexiones durante la transición');
  }
}

Future<Map<String, dynamic>> _waitForNativeChannel(
  WidgetTester tester,
  Map<String, String> expectedChannel, {
  int? previousOperation,
  int? previousGeneration,
}) async {
  final expected = _channelIdentities(expectedChannel);
  expect(expected, isNotEmpty);
  final deadline = DateTime.now().add(const Duration(seconds: 45));
  while (DateTime.now().isBefore(deadline)) {
    final diagnostics =
        await AndroidVideoEngine.instance.getPlaybackAnalytics();
    _assertNativeConnectionMetrics(diagnostics);
    final operation = (diagnostics['operationSerial'] as num).toInt();
    final generation = (diagnostics['generation'] as num).toInt();
    if (diagnostics['firstFrame'] == true &&
        expected.contains(diagnostics['streamIdentity']) &&
        (previousOperation == null || operation > previousOperation) &&
        (previousGeneration == null || generation > previousGeneration)) {
      _assertNativeConnectionMetrics(diagnostics, requireTracking: true);
      debugPrint('Native channel sample: operation=$operation '
          'generation=$generation source=${diagnostics['sourceProfile']} '
          'firstFrame=true active=${diagnostics['activeTrackedStreamConnections']} '
          'maximum=${diagnostics['maxTrackedStreamConnections']}');
      return diagnostics;
    }
    // Observe release and preparation, not only the final stable sample.
    await _waitRealTime(tester, const Duration(milliseconds: 100));
  }
  fail('El canal solicitado no entregó un primer cuadro de una nueva '
      'generación dentro de 45 segundos');
}

Finder _liveEntry() => _sectionEntry('live');

Finder _visibleText(Pattern pattern) =>
    find.textContaining(pattern).hitTestable();

Future<void> _waitRealTime(WidgetTester tester, Duration duration) async {
  final watch = Stopwatch()..start();
  while (watch.elapsed < duration) {
    final remaining = duration - watch.elapsed;
    await Future<void>.delayed(remaining > const Duration(milliseconds: 500)
        ? const Duration(milliseconds: 500) : remaining);
    await tester.pump();
  }
}

Future<void> _exerciseOnDemandPlayback(WidgetTester tester) async {
  await _returnToRoot(tester);

  final cine = _sectionEntry('vod');
  expect(cine, findsWidgets, reason: 'No se encontro la seccion de cine');
  await _openCatalogSection(tester, cine, scope: 'vod', screen: VodTab);
  debugPrint('NEXO_QA phase=vod_catalog');
  await _pumpUntil(
    tester,
    () => find.byType(ContentCard).evaluate().isNotEmpty,
    timeout: const Duration(seconds: 60),
  );
  Finder selectedMovieCard = find.byType(ContentCard).hitTestable().first;
  if (_vodTestTitle.isNotEmpty) {
    await _searchCatalog(tester, _vodTestTitle);
    selectedMovieCard = find.byWidgetPredicate((widget) =>
        widget is ContentCard &&
        widget.title.toLowerCase().contains(_vodTestTitle.toLowerCase()));
    await _pumpUntil(tester, () => selectedMovieCard.evaluate().isNotEmpty,
        timeout: const Duration(seconds: 60));
    selectedMovieCard = selectedMovieCard.first;
  }
  await _tapVisible(tester, selectedMovieCard, 'película elegida');
  await _pumpUntil(
    tester,
    () => _actionButton('Reproducir').hitTestable().evaluate().isNotEmpty,
    timeout: const Duration(seconds: 60),
  );
  await _tapVisible(tester, _actionButton('Reproducir'), 'reproducir película');
  await _pumpUntil(
    tester,
    () => find.byType(PlayerScreenNative).evaluate().isNotEmpty,
    timeout: const Duration(seconds: 20),
  );
  final moviePlayer =
      tester.widget<PlayerScreenNative>(find.byType(PlayerScreenNative));
  final selectedMovieTitle = moviePlayer.title;
  final movieIdentities = _playerIdentities(moviePlayer);
  await _waitForFirstFrame(tester,
      timeout: const Duration(seconds: 90),
      expectedIdentities: movieIdentities);
  final originalMovieTracks = await _TrackChoice.capture();
  _pendingTrackRestore = originalMovieTracks;
  await _pumpUntil(
    tester,
    () =>
        PlayerManager.instance.currentDuration > const Duration(minutes: 3) &&
        PlayerManager.instance.currentPosition > const Duration(seconds: 1),
    timeout: const Duration(seconds: 90),
  );

  // Tres pulsaciones consecutivas deben convertirse en un solo seek de +90 s
  // y en un unico indicador, sin encadenar mensajes ni saltar el audio varios
  // minutos por delante del video.
  final beforeSeek = PlayerManager.instance.currentPosition;
  for (var i = 0; i < 3; i++) {
    await simulateKeyDownEvent(LogicalKeyboardKey.mediaFastForward);
    await simulateKeyUpEvent(LogicalKeyboardKey.mediaFastForward);
  }
  await tester.pump(const Duration(milliseconds: 50));
  expect(find.text('+90 s'), findsOneWidget);
  await _waitRealTime(tester, const Duration(seconds: 2));
  final afterSeek = PlayerManager.instance.currentPosition;
  expect(
    afterSeek.inSeconds,
    greaterThanOrEqualTo(beforeSeek.inSeconds + 75),
    reason: 'Las tres pulsaciones no acumularon el salto de 90 segundos',
  );

  // La barra de progreso tiene un comportamiento distinto a los botones
  // +/-30: mantener derecha genera KeyRepeatEvent, mueve el destino en pasos
  // suaves y confirma un unico seek al soltar, sin mostrar el aviso +30/+60.
  await _revealPlayerControls(tester);
  final progressFocusFinder = find.byWidgetPredicate(
    (widget) =>
        widget is Focus && widget.focusNode?.debugLabel == 'player_progress',
    description: 'Focus(player_progress)',
  );
  expect(progressFocusFinder, findsOneWidget);
  expect(progressFocusFinder.hitTestable(), findsOneWidget,
      reason: 'La barra debe estar visible antes de asignarle foco para el ensayo de scrub');
  tester.widget<Focus>(progressFocusFinder).focusNode!.requestFocus();
  await tester.pump(const Duration(milliseconds: 100));
  final beforeScrub = PlayerManager.instance.currentPosition;
  await simulateKeyDownEvent(LogicalKeyboardKey.arrowRight);
  for (var repeat = 0; repeat < 5; repeat++) {
    await simulateKeyRepeatEvent(LogicalKeyboardKey.arrowRight);
    await tester.pump(const Duration(milliseconds: 35));
  }
  expect(find.text('+60 s'), findsNothing);
  await simulateKeyUpEvent(LogicalKeyboardKey.arrowRight);
  await _waitRealTime(tester, const Duration(seconds: 2));
  expect(
    PlayerManager.instance.currentPosition.inSeconds,
    greaterThanOrEqualTo(beforeScrub.inSeconds + 45),
    reason: 'Mantener derecha en la barra no confirmo el scrub acumulado',
  );

  // Los cambios de idioma/pista no pueden alterar la linea de tiempo. Se
  // valida sobre contenido real porque el error historico adelantaba entre
  // cinco y diez minutos al cambiar de audio.
  for (var round = 0; round < 8; round++) {
    final beforeTrackChange = PlayerManager.instance.currentPosition;
    final audio = await PlayerManager.instance.getAudioTracks();
    if (audio.length > 1) {
      final id = '${audio[round % audio.length]['id'] ?? ''}';
      if (id.isNotEmpty) await PlayerManager.instance.selectAudioTrack(id);
    }
    final subtitles = await PlayerManager.instance.getSubtitleTracks();
    if (subtitles.isNotEmpty) {
      final id = '${subtitles[round % subtitles.length]['id'] ?? ''}';
      await PlayerManager.instance.selectSubtitleTrack(
        round.isEven && id.isNotEmpty ? id : null,
      );
    }
    await _waitRealTime(tester, const Duration(milliseconds: 900));
    final afterTrackChange = PlayerManager.instance.currentPosition;
    expect(
      afterTrackChange.inSeconds,
      inInclusiveRange(
        beforeTrackChange.inSeconds - 3,
        beforeTrackChange.inSeconds + 15,
      ),
      reason: 'El cambio de audio/subtitulo altero la linea de tiempo',
    );
    await _validateNativeTrackSelections('película cambio de pistas $round');
  }

  await _validateTrackPanels(tester);
  await _observeOnDemandPlayback(tester,
      phase: 'vod', minutes: _vodSoakMinutes, identities: movieIdentities);
  if (_pauseMinutes > 0) {
    await _exerciseLongPause(tester, movieIdentities);
  }
  await originalMovieTracks.restore();
  _pendingTrackRestore = null;

  // En peliculas, las recomendaciones deben aparecer cuando faltan diez
  // minutos sin detener ni marcar como completado el contenido actual. Se
  // cancela la tarjeta y se restaura la posicion para continuar la prueba de
  // persistencia desde un punto normal.
  final positionBeforeWatchNext = PlayerManager.instance.currentPosition;
  final movieDuration = PlayerManager.instance.currentDuration;
  if (movieDuration > const Duration(minutes: 20)) {
    await PlayerManager.instance.seek(
      movieDuration - const Duration(minutes: 9, seconds: 45),
    );
    await _pumpUntil(
      tester,
      () => find.text('Ver a continuacion').evaluate().isNotEmpty,
      timeout: const Duration(seconds: 20),
    );
    expect(find.text('Ver ahora'), findsOneWidget);
    expect(find.text('La pelicula continua mientras eliges'), findsOneWidget);
    await tester.tap(find.text('Seguir viendo'));
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.text('Ver a continuacion'), findsNothing);
    await PlayerManager.instance.seek(positionBeforeWatchNext);
    await _waitRealTime(tester, const Duration(seconds: 2));
  }

  final resumeTarget = PlayerManager.instance.currentPosition;
  await _returnToRoot(tester);
  await _pumpUntil(
    tester,
    () => find.text('Continuar viendo').evaluate().isNotEmpty,
    timeout: const Duration(seconds: 30),
  );
  final continueHeader = find.text('Continuar viendo').first;
  await tester.ensureVisible(continueHeader);
  await tester.pump(const Duration(milliseconds: 350));
  await _pumpUntil(
    tester,
    () => find.text(selectedMovieTitle).evaluate().isNotEmpty,
    timeout: const Duration(seconds: 20),
  );
  final mobileContinue = find.byKey(ValueKey('mobile-continue-vod:${moviePlayer.itemId}'));
  final continueTitle = find.text(selectedMovieTitle).first;
  final continueAction = mobileContinue.evaluate().isNotEmpty ? mobileContinue :
      find.ancestor(of: continueTitle, matching: find.byType(TvFocusableAction));
  expect(
    continueAction,
    findsWidgets,
    reason: 'La pelicula guardada no quedo seleccionable en Continuar viendo',
  );
  await _tapVisible(tester, continueAction.first, 'Continuar viendo de la misma película');
  await _waitForFirstFrame(tester,
      timeout: const Duration(seconds: 60),
      expectedIdentities: movieIdentities);
  await _pumpUntil(
    tester,
    () =>
        PlayerManager.instance.currentPosition >=
        resumeTarget - const Duration(milliseconds: 500),
    timeout: const Duration(seconds: 60),
  );
  expect(
    PlayerManager.instance.currentPosition,
    greaterThanOrEqualTo(resumeTarget - const Duration(milliseconds: 500)),
    reason: 'Continuar viendo arranco visualmente en cero',
  );
  _qaReport['continueWatchingPassed'] = true;
  _record('continue_watching_resume', {'savedPositionMs': resumeTarget.inMilliseconds,
    'resumedPositionMs': PlayerManager.instance.currentPosition.inMilliseconds});

  await _returnToRoot(tester);
  final series = _sectionEntry('series');
  expect(series, findsWidgets, reason: 'No se encontro la seccion de series');
  await _openCatalogSection(tester, series, scope: 'series', screen: SeriesTab);
  debugPrint('NEXO_QA phase=series_catalog');
  await _pumpUntil(
    tester,
    () => find.byType(ContentCard).evaluate().isNotEmpty,
    timeout: const Duration(seconds: 60),
  );
  Finder selectedSeries = find.byType(ContentCard).hitTestable().first;
  if (_seriesTestTitle.isNotEmpty) {
    await _searchCatalog(tester, _seriesTestTitle);
    selectedSeries = find.byWidgetPredicate((widget) => widget is ContentCard &&
      widget.title.toLowerCase().contains(_seriesTestTitle.toLowerCase()),
      description: 'serie de pruebas configurada');
    await _pumpUntil(tester, () => selectedSeries.evaluate().isNotEmpty,
        timeout: const Duration(seconds: 60), stage: 'resultado de búsqueda de serie');
  }
  await _tapVisible(tester, selectedSeries, 'serie elegida');
  await _pumpUntil(
    tester,
    () => find.textContaining('Temporada').evaluate().isNotEmpty,
    timeout: const Duration(seconds: 60),
  );
  expect(find.textContaining('Temporada'), findsWidgets);
  final seasonSelector = find.byKey(const ValueKey('series-season-selector'));
  expect(seasonSelector, findsOneWidget);
  await _tapVisible(tester, seasonSelector, 'selector de temporada');
  await _pumpUntil(tester, () => find.byWidgetPredicate((widget) =>
    widget.key is ValueKey<String> && (widget.key! as ValueKey<String>).value.startsWith('season-option-'))
      .hitTestable().evaluate().isNotEmpty,
      timeout: const Duration(seconds: 10), stage: 'opciones de temporada');
  final secondSeason = find.byKey(const ValueKey('season-option-2'));
  final seasonOption = secondSeason.hitTestable().evaluate().isNotEmpty ? secondSeason :
    find.byWidgetPredicate((widget) => widget.key is ValueKey<String> &&
      (widget.key! as ValueKey<String>).value.startsWith('season-option-')).hitTestable().first;
  final selectedSecondSeason = secondSeason.hitTestable().evaluate().isNotEmpty;
  await _tapVisible(tester, seasonOption, 'temporada visible');
  _record('series_season_selected', {'selectedSecondSeason': selectedSecondSeason});
  final playSeason = _actionButton('Reproducir temporada');
  expect(playSeason, findsOneWidget,
      reason: 'La serie no ofrece una temporada reproducible para el ensayo');
  await _tapVisible(tester, playSeason, 'reproducir temporada');
  await _pumpUntil(
    tester,
    () => find.byType(PlayerScreenNative).evaluate().isNotEmpty,
    timeout: const Duration(seconds: 30),
  );
  final episodePlayer =
      tester.widget<PlayerScreenNative>(find.byType(PlayerScreenNative));
  expect(episodePlayer.itemType, 'series',
      reason: 'No se abrió el reproductor de un episodio real');
  final episodeIdentities = _playerIdentities(episodePlayer);
  await _waitForFirstFrame(tester,
      timeout: const Duration(seconds: 90),
      expectedIdentities: episodeIdentities);
  await _validateNativeTrackSelections('episodio inicial');
  await _observeOnDemandPlayback(tester,
      phase: 'series',
      minutes: _seriesSoakMinutes,
      identities: episodeIdentities);
  await _returnToRoot(tester);
}

Future<void> _returnToRoot(WidgetTester tester) async {
  if (find.byType(PlayerScreenNative).evaluate().isNotEmpty) {
    await _closePlayer(tester);
  }
  for (var step = 0; step < 8; step++) {
    final mobileHome = find.byKey(const ValueKey('mobile-dashboard'));
    final tvHome = find.byKey(const ValueKey('tv-home-header'));
    if (mobileHome.evaluate().isNotEmpty || tvHome.evaluate().isNotEmpty) return;
    final mobile = find.byKey(const ValueKey('mobile-nav-home')).hitTestable();
    final homeTooltip = find.byTooltip('Inicio').hitTestable();
    final back = find.byType(SafeBackButton).hitTestable();
    if (mobile.evaluate().isNotEmpty) {
      await _tapVisible(tester, mobile, 'Inicio móvil');
    } else if (homeTooltip.evaluate().isNotEmpty) {
      await _tapVisible(tester, homeTooltip, 'Inicio TV/detalle');
    } else if (back.evaluate().isNotEmpty) {
      await _tapVisible(tester, back, 'Atrás de la ficha');
    } else {
      fail('No hay un control visible para volver a Inicio; no se fuerza Navigator.pop.');
    }
    await _waitRealTime(tester, const Duration(milliseconds: 500));
  }
  fail('El recorrido de controles reales no volvió a Inicio en8pasos');
}

Future<void> _openCatalogSection(WidgetTester tester, Finder entry,
    {required String scope, required Type screen}) async {
  await _tapVisible(tester, entry, 'entrada al apartado $scope');
  await _pumpUntil(tester, () => find.byType(screen).evaluate().isNotEmpty,
      timeout: const Duration(seconds: 30), stage: 'entrada real al apartado $scope');
}

Future<Map<String, dynamic>> _waitForFirstFrame(
  WidgetTester tester, {
  required Duration timeout,
  Set<String>? expectedIdentities,
  int? newerThanGeneration,
}) async {
  final end = DateTime.now().add(timeout);
  Map<String, dynamic> diagnostics = const {};
  while (DateTime.now().isBefore(end)) {
    diagnostics = await AndroidVideoEngine.instance.getPlaybackAnalytics();
    _assertNativeConnectionMetrics(diagnostics);
    if (diagnostics['firstFrame'] == true &&
        diagnostics['surfaceValid'] == true &&
        diagnostics['resumeSeekPending'] != true &&
        diagnostics['resumePresentationBlocked'] != true &&
        (newerThanGeneration == null ||
            (diagnostics['generation'] as num).toInt() > newerThanGeneration) &&
        (expectedIdentities == null ||
            expectedIdentities.contains(diagnostics['streamIdentity']))) {
      return diagnostics;
    }
    await _waitRealTime(tester, const Duration(milliseconds: 500));
  }
  throw TimeoutException(
    'El contenido esperado no presentó un primer fotograma dentro del plazo',
  );
}

List<String> _selectedTrackIds(List<Map<String, dynamic>> tracks) => tracks
    .where((track) => track['selected'] == true)
    .map((track) => '${track['id']}')
    .toList();

void _assertTrackList(List<Map<String, dynamic>> tracks,
    {required String label, required bool audio}) {
  final ids = tracks.map((track) => '${track['id'] ?? ''}').toList();
  expect(ids.every((id) => id.trim().isNotEmpty), isTrue,
      reason: '$label reportó una pista sin identificador');
  expect(ids.toSet().length, ids.length,
      reason: '$label reportó identificadores duplicados');
  final selected = _selectedTrackIds(tracks);
  if (audio && tracks.isNotEmpty) {
    expect(selected.length, 1,
        reason:
            '$label debe tener exactamente una pista de audio seleccionada');
  } else {
    expect(selected.length, lessThanOrEqualTo(1),
        reason: '$label no debe seleccionar varios subtítulos simultáneos');
  }
}

Future<void> _validateNativeTrackSelections(String phase) async {
  final audio = await PlayerManager.instance.getAudioTracks();
  final subtitles = await PlayerManager.instance.getSubtitleTracks();
  _assertTrackList(audio, label: '$phase audio', audio: true);
  _assertTrackList(subtitles, label: '$phase subtítulos', audio: false);
}

Future<void> _validateTrackPanels(WidgetTester tester) async {
  for (final subtitles in [false, true]) {
    final tracks = subtitles
        ? await PlayerManager.instance.getSubtitleTracks()
        : await PlayerManager.instance.getAudioTracks();
    _assertTrackList(tracks,
        label: subtitles ? 'panel de subtítulos' : 'panel de audio',
        audio: !subtitles);
    if (!subtitles && tracks.isEmpty) continue;
    await _revealPlayerControls(tester);
    final action = find.byTooltip(subtitles ? 'Subtitulos' : 'Audio');
    expect(action.hitTestable(), findsOneWidget);
    await tester.tap(action.hitTestable());
    await _pumpUntil(
        tester, () => find.byType(PlayerTrackSheet).evaluate().isNotEmpty,
        timeout: const Duration(seconds: 10));
    final sheet =
        tester.widget<PlayerTrackSheet>(find.byType(PlayerTrackSheet));
    final nativeIds = tracks.map((track) => '${track['id']}').toSet();
    final panelIds = sheet.tracks.map((track) => '${track['id']}').toList();
    expect(panelIds.toSet().length, panelIds.length,
        reason: 'El selector contiene IDs duplicados');
    expect(panelIds.toSet(), nativeIds,
        reason: 'El selector perdió una variante de pista del contenido');
    final renderedKeys = find
        .descendant(
          of: find.byType(PlayerTrackSheet),
          matching: find.byWidgetPredicate((widget) =>
              widget.key is ValueKey<String> &&
              (widget.key! as ValueKey<String>)
                  .value
                  .startsWith('player-track-track-')),
        )
        .evaluate()
        .map((element) => element.widget.key)
        .toList();
    expect(renderedKeys.toSet().length, renderedKeys.length,
        reason: 'Se construyeron filas con el mismo ID en el selector');
    await tester.tap(find.byTooltip('Cerrar').hitTestable());
    await _pumpUntil(
        tester, () => find.byType(PlayerTrackSheet).evaluate().isEmpty,
        timeout: const Duration(seconds: 5));
    debugPrint(
        'NEXO_QA phase=tracks type=${subtitles ? 'subtitle' : 'audio'} '
        'available=${tracks.length} panel=${panelIds.length} uniqueIds=true');
  }
}

void _assertOnDemandClock(String phase) {
  final position = PlayerManager.instance.currentPosition;
  final duration = PlayerManager.instance.currentDuration;
  expect(duration, greaterThan(Duration.zero),
      reason: '$phase no informó una duración válida');
  expect(position, greaterThanOrEqualTo(Duration.zero));
  expect(position, lessThanOrEqualTo(duration + const Duration(seconds: 3)),
      reason: '$phase tiene una posición fuera del contenido');
}

Future<void> _observeOnDemandPlayback(WidgetTester tester,
    {required String phase, required int minutes, required Set<String> identities}) async {
  _assertOnDemandClock(phase);
  if (minutes <= 0) {
    _qaReport['${phase}ObservedSeconds'] = 0;
    return;
  }
  final watch = Stopwatch()..start();
  final initialPosition = PlayerManager.instance.currentPosition;
  final remainingContent = PlayerManager.instance.currentDuration - initialPosition;
  expect(remainingContent, greaterThan(Duration(minutes: minutes, seconds: 15)),
      reason: 'El contenido elegido no tiene duración suficiente para la observación de$phase');
  final target = Duration(minutes: minutes);
  var lastPosition = initialPosition;
  var lastAdvanceMs = 0;
  var lastVideoMs = 0;
  var reportedMinutes = 0;
  while (watch.elapsed < target) {
    final remaining = target - watch.elapsed;
    await _waitRealTime(tester, remaining < const Duration(seconds: 5) ? remaining : const Duration(seconds: 5));
    _assertOnDemandClock(phase);
    final position = PlayerManager.instance.currentPosition;
    expect(position, greaterThanOrEqualTo(lastPosition - const Duration(milliseconds: 500)),
        reason: '$phase retrocedió sin una orden de seek');
    expect(position, lessThanOrEqualTo(initialPosition + watch.elapsed + const Duration(seconds: 3)),
        reason: '$phase adelantó el reloj sin una orden de seek');
    if (position > lastPosition) lastAdvanceMs = watch.elapsedMilliseconds;
    expect(watch.elapsedMilliseconds - lastAdvanceMs, lessThan(25000),
        reason: '$phase dejó de avanzar durante25segundos');
    final diagnostics = await AndroidVideoEngine.instance.getPlaybackAnalytics();
    _assertNativeConnectionMetrics(diagnostics);
    expect(identities.contains(diagnostics['streamIdentity']), isTrue,
        reason: '$phase cambió de destino durante la observación');
    expect(diagnostics['firstFrame'], isTrue);
    expect(diagnostics['surfaceValid'], isTrue);
    final fps = diagnostics['videoOutputFps'];
    if (fps is num && fps > .5) lastVideoMs = watch.elapsedMilliseconds;
    expect(watch.elapsedMilliseconds - lastVideoMs, lessThan(25000),
        reason: '$phase no informó salida de cuadros durante25segundos');
    if (watch.elapsed.inMinutes > reportedMinutes) {
      reportedMinutes = watch.elapsed.inMinutes;
      await _validateNativeTrackSelections('$phase minuto$reportedMinutes');
      _record('${phase}_sample', {'observedSeconds': watch.elapsedMilliseconds / 1000,
        'positionMs': position.inMilliseconds, ..._safeDiagnostics(diagnostics)});
      debugPrint('NEXO_QA phase=$phase observedMinutes=$reportedMinutes firstFrame=true');
    }
    lastPosition = position;
  }
  _qaReport['${phase}ObservedSeconds'] = watch.elapsedMilliseconds / 1000;
  _record('${phase}_completed', {'observedSeconds': watch.elapsedMilliseconds / 1000,
    'positionAdvanceMs': (PlayerManager.instance.currentPosition - initialPosition).inMilliseconds});
}

Future<void> _exerciseLongPause(
    WidgetTester tester, Set<String> identities) async {
  final audio = await PlayerManager.instance.getAudioTracks();
  final subtitles = await PlayerManager.instance.getSubtitleTracks();
  if (audio.length > 1) {
    await PlayerManager.instance.selectAudioTrack('${audio.last['id']}');
  }
  if (subtitles.isNotEmpty) {
    await PlayerManager.instance.selectSubtitleTrack('${subtitles.last['id']}');
  }
  await _waitRealTime(tester, const Duration(seconds: 2));
  await _validateNativeTrackSelections('antes de pausa');
  final chosenAudio = _selectedTrackIds(await PlayerManager.instance.getAudioTracks());
  final chosenSubtitles = _selectedTrackIds(await PlayerManager.instance.getSubtitleTracks());
  if (subtitles.isNotEmpty) expect(chosenSubtitles.length, 1);
  final before = await AndroidVideoEngine.instance.getPlaybackAnalytics();
  await simulateKeyDownEvent(LogicalKeyboardKey.mediaPause);
  await simulateKeyUpEvent(LogicalKeyboardKey.mediaPause);
  await _waitRealTime(tester, const Duration(seconds: 2));
  final pausedPosition = PlayerManager.instance.currentPosition;
  final pauseClock = Stopwatch()..start();
  for (var minute = 0; minute < _pauseMinutes; minute++) {
    await _waitRealTime(tester, const Duration(minutes: 1));
    expect((PlayerManager.instance.currentPosition - pausedPosition).inMilliseconds.abs(),
        lessThanOrEqualTo(500), reason: 'El reloj se movió durante una pausa explícita');
    _record('pause_sample', {'observedSeconds': pauseClock.elapsedMilliseconds / 1000,
      'positionMs': PlayerManager.instance.currentPosition.inMilliseconds});
    debugPrint('NEXO_QA phase=pause observedMinutes=${minute + 1}');
  }
  final pauseObservedSeconds = pauseClock.elapsedMilliseconds / 1000;
  await simulateKeyDownEvent(LogicalKeyboardKey.mediaPlay);
  await simulateKeyUpEvent(LogicalKeyboardKey.mediaPlay);
  // A healthy paused decoder stays at the same generation, independent of age.
  // A genuinely invalidated Surface may recreate it; both paths must present
  // the correct destination and preserve the bookmark before being accepted.
  final resumed = await _waitForFirstFrame(tester,
      timeout: const Duration(seconds: 90), expectedIdentities: identities);
  await _pumpUntil(tester, () => PlayerManager.instance.currentPosition >
      pausedPosition + const Duration(seconds: 1), timeout: const Duration(seconds: 30));
  expect(PlayerManager.instance.currentPosition,
      greaterThanOrEqualTo(pausedPosition - const Duration(milliseconds: 500)),
      reason: 'Reanudar perdió precisión en el bookmark');
  final resumedBaseline = PlayerManager.instance.currentPosition;
  await _waitRealTime(tester, const Duration(seconds: 5));
  final advance = PlayerManager.instance.currentPosition - resumedBaseline;
  expect(advance.inMilliseconds, inInclusiveRange(3500, 8500),
      reason: 'El contenido no avanzó aproximadamente1x después de reanudar');
  await _validateNativeTrackSelections('después de pausa');
  expect(_selectedTrackIds(await PlayerManager.instance.getAudioTracks()), chosenAudio);
  expect(_selectedTrackIds(await PlayerManager.instance.getSubtitleTracks()), chosenSubtitles);
  _qaReport['pausePassed'] = true;
  _qaReport['pauseObservedSeconds'] = pauseObservedSeconds;
  _record('pause_resume', {'positionBeforeMs': pausedPosition.inMilliseconds,
    'positionAfterMs': resumedBaseline.inMilliseconds,
    'generationBefore': before['generation'], 'generationAfter': resumed['generation'],
    'fiveSecondAdvanceMs': advance.inMilliseconds,
    'audioPreserved': true, 'subtitlesPreserved': true});
  debugPrint('NEXO_QA phase=pause_resume positionPreserved=true audioPreserved=true subtitlesPreserved=true');
}

Future<void> _pumpUntil(
  WidgetTester tester,
  bool Function() predicate, {
  required Duration timeout,
  String stage = 'estado de interfaz',
}) async {
  final clock = Stopwatch()..start();
  while (!predicate()) {
    if (clock.elapsed > timeout) {
      throw TimeoutException('La interfaz no alcanzó $stage');
    }
    await tester.pump(const Duration(milliseconds: 250));
  }
}
