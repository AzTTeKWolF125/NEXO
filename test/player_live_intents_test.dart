import 'dart:async';

import 'package:nexo_player/config/device_mode.dart';
import 'package:nexo_player/screens/player_screen_native.dart';
import 'package:nexo_player/services/playback_intent_coordinator.dart';
import 'package:nexo_player/services/player_manager.dart';
import 'package:nexo_player/widgets/app_back_handler.dart';
import 'package:nexo_player/widgets/player_recommendations.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

const _channel = MethodChannel('com.nexo.player/video_engine/methods');

void _testPlaybackWidget(String name, WidgetTesterCallback body) {
  testWidgets(name, body,
      variant: TargetPlatformVariant.only(TargetPlatform.windows));
}

Future<void> _nextChannel(WidgetTester tester) =>
    tester.sendKeyEvent(LogicalKeyboardKey.channelUp, platform: 'android');

Future<void> _previousChannel(WidgetTester tester) =>
    tester.sendKeyEvent(LogicalKeyboardKey.channelDown, platform: 'android');

class _FakeNativePlayer {
  final opens = <Map<String, dynamic>>[];
  final pending = <Completer<Map<String, dynamic>>>[];
  int stops = 0;
  bool failClose = false;
  bool completePendingOnStop = true;
  Completer<void>? release;

  Future<dynamic> handle(MethodCall call) async {
    if (call.method == 'open') {
      opens.add(Map<String, dynamic>.from(call.arguments as Map));
      final result = Completer<Map<String, dynamic>>();
      pending.add(result);
      return result.future;
    }
    if (call.method == 'stop') {
      ++stops;
      if (completePendingOnStop) {
        for (final result in pending) {
          if (!result.isCompleted) result.complete({'success': false});
        }
      }
      if (failClose) throw PlatformException(code: 'native_release_failed');
      await release?.future;
    }
    return null;
  }

  void succeedLast({int candidate = 0}) {
    final urls = opens.last['urls'] as List;
    pending.last.complete({'success': true, 'openedUrl': urls[candidate]});
  }
}

/// The screen still performs its real open/cancel/retry orchestration. Only the
/// native process and its asynchronous MethodChannel replies are controlled.
class _ChannelPlayerManager implements PlayerManager {
  PlaybackEngineKind engine = PlaybackEngineKind.nativeExo;
  Completer<void>? initialization;
  var decoderModeReads = 0;
  final playing = StreamController<bool>.broadcast();
  final buffering = StreamController<bool>.broadcast();
  final errors = StreamController<String?>.broadcast();
  final positions = StreamController<Duration>.broadcast();
  final durations = StreamController<Duration>.broadcast();
  final completions = StreamController<bool>.broadcast();
  String? reasonCode;

  @override
  bool get hasMediaKitPlayer => false;
  @override
  PlaybackEngineState get engineState => PlaybackEngineState(
        activeEngine: engine,
        preferredEngine: engine,
        reasonCode: reasonCode,
      );
  @override
  Stream<PlaybackEngineState> get engineStateStream => const Stream.empty();
  @override
  Stream<bool> get playingStream => playing.stream;
  @override
  Stream<bool> get bufferingStream => buffering.stream;
  @override
  Stream<String?> get errorStream => errors.stream;
  @override
  Stream<Duration> get positionStream => positions.stream;
  @override
  Stream<Duration> get durationStream => durations.stream;
  @override
  Stream<bool> get completedStream => completions.stream;
  @override
  Stream<String> get subtitleStream => const Stream.empty();

  @override
  Future<void> ensureInitialized({
    required bool isAndroidRuntime,
    required bool isFireOs,
    required bool isAndroidTvLike,
    required bool isLinuxRuntime,
    required bool isLive,
  }) async {
    await initialization?.future;
  }

  @override
  Future<String> getDecoderMode() async {
    decoderModeReads++;
    return 'auto';
  }

  @override
  Future<String> getLiveStreamFormat() async => 'auto';
  @override
  Future<void> setResizeMode(String mode) async {}
  @override
  Future<void> stop() => _channel.invokeMethod<void>('stop');
  @override
  Future<String?> openCandidates(
    List<String> candidates, {
    Map<String, String>? httpHeaders,
    bool isLive = false,
    int preferredCandidateIndex = 0,
    String contentType = 'vod',
    Duration startPosition = Duration.zero,
  }) async {
    final result = await _channel.invokeMapMethod<String, dynamic>('open', {
      'urls': candidates,
      'preferredIndex': preferredCandidateIndex,
      'startPositionMs': startPosition.inMilliseconds,
    });
    reasonCode = result?['reasonCode'] as String?;
    return result?['success'] == true ? result!['openedUrl'] as String : null;
  }

  void runtimeError({String? code}) {
    reasonCode = code;
    playing.add(false);
    buffering.add(true);
    errors.add('stream stopped');
  }

  Future<void> closeStreams() async {
    await playing.close();
    await buffering.close();
    await errors.close();
    await positions.close();
    await durations.close();
    await completions.close();
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

Future<void> _mount(
  WidgetTester tester,
  _ChannelPlayerManager manager, {
  required String caseId,
  Future<bool> Function()? probe,
  bool isLive = true,
}) async {
  final playlist = List.generate(
    4,
    (index) => {
      'id': '$index',
      'title': 'Canal $index',
      'url': 'https://example.invalid/$caseId/$index.ts',
      'fallbackUrl': 'https://example.invalid/$caseId/$index.m3u8',
    },
  );
  await tester.pumpWidget(MaterialApp(
    home: PlayerScreenNative(
      title: 'Canal 0',
      primaryUrl: playlist.first['url']!,
      isLive: isLive,
      playlist: playlist,
      playerManager: manager,
      reachabilityProbe: probe ?? () async => true,
    ),
  ));
  for (var frame = 0; frame < 5; ++frame) {
    await tester.pump(const Duration(milliseconds: 20));
  }
}

Future<void> _finish(WidgetTester tester, _ChannelPlayerManager manager) async {
  await tester.pumpWidget(const SizedBox());
  await tester.pump();
  await manager.closeStreams();
  await tester.pump();
  expect(tester.takeException(), isNull);
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late _FakeNativePlayer native;
  late _ChannelPlayerManager manager;

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    DeviceMode.setUiMode(DeviceUiMode.tv);
    native = _FakeNativePlayer();
    manager = _ChannelPlayerManager();
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(_channel, native.handle);
    messenger.setMockMessageHandler(
      'dev.flutter.pigeon.wakelock_plus_platform_interface.WakelockPlusApi.toggle',
      (_) async => const StandardMessageCodec().encodeMessage([null]),
    );
  });

  tearDown(() {
    DeviceMode.setUiMode(DeviceUiMode.auto);
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(_channel, null);
    messenger.setMockMessageHandler(
      'dev.flutter.pigeon.wakelock_plus_platform_interface.WakelockPlusApi.toggle',
      null,
    );
  });

  _testPlaybackWidget('latest channel wins while a native close is pending',
      (tester) async {
    await _mount(tester, manager, caseId: 'burst');
    expect(native.opens, hasLength(1));
    native.release = Completer<void>();
    await _nextChannel(tester);
    await tester.pump(const Duration(milliseconds: 100));
    await _nextChannel(tester);
    await tester.pump(const Duration(milliseconds: 30));
    native.release!.complete();
    await tester.pump(const Duration(milliseconds: 100));
    await tester.pump();
    expect(native.opens, hasLength(2));
    expect((native.opens.last['urls'] as List).first, endsWith('/burst/2.ts'));
    native.succeedLast();
    await tester.pump();
    await _finish(tester, manager);
  });

  for (final probeAlreadyRunning in [false, true]) {
    _testPlaybackWidget(
        'a previous channel retry cannot cancel a new open '
        '(probe started: $probeAlreadyRunning)', (tester) async {
      final probe = Completer<bool>();
      await _mount(tester, manager,
          caseId: 'retry-$probeAlreadyRunning', probe: () => probe.future);
      native.succeedLast();
      manager.playing.add(true);
      await tester.pump();
      manager.runtimeError();
      await tester.pump();
      await tester
          .pump(Duration(milliseconds: probeAlreadyRunning ? 3100 : 2900));
      await _nextChannel(tester);
      await tester.pump(const Duration(milliseconds: 100));
      final stopsBeforeProbe = native.stops;
      probe.complete(true);
      await tester.pump(const Duration(seconds: 4));
      await tester.pump();
      expect(native.opens, hasLength(2));
      expect(native.stops, stopsBeforeProbe);
      expect((native.opens.last['urls'] as List).first,
          endsWith('/retry-$probeAlreadyRunning/1.ts'));
      native.succeedLast();
      await tester.pump();
      await _finish(tester, manager);
    });
  }

  _testPlaybackWidget(
      'failed native release blocks replacement without uncaught errors',
      (tester) async {
    await _mount(tester, manager, caseId: 'release-failure');
    native.failClose = true;
    await _nextChannel(tester);
    await tester.pump(const Duration(milliseconds: 100));
    await tester.pump();
    expect(native.opens, hasLength(1));
    expect(find.textContaining('No se pudo cerrar'), findsOneWidget);
    expect(tester.takeException(), isNull);
    native.failClose = false;
    await _finish(tester, manager);
  });

  _testPlaybackWidget('revisiting HLS channel preserves its working candidate',
      (tester) async {
    await _mount(tester, manager, caseId: 'candidate-memory');
    native.succeedLast(candidate: 1);
    await tester.pump();
    await _nextChannel(tester);
    await tester.pump(const Duration(milliseconds: 100));
    native.succeedLast();
    await tester.pump();
    await _previousChannel(tester);
    await tester.pump(const Duration(milliseconds: 100));
    expect(native.opens.last['preferredIndex'], 1);
    native.succeedLast(candidate: 1);
    await tester.pump();
    await _finish(tester, manager);
  });

  _testPlaybackWidget(
      'runtime retry keeps the explicitly rotated alternate candidate',
      (tester) async {
    await _mount(tester, manager, caseId: 'alternate');
    native.succeedLast();
    manager.playing.add(true);
    await tester.pump();
    manager.runtimeError();
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 3100));
    await tester.pump();
    expect(native.opens, hasLength(2));
    expect(native.opens.last['preferredIndex'], 1);
    native.succeedLast(candidate: 1);
    await tester.pump();
    await _finish(tester, manager);
  });

  for (final status in [401, 403]) {
    _testPlaybackWidget(
        'an opening HTTP $status stops retries until explicit reload',
        (tester) async {
      await _mount(tester, manager, caseId: 'denied-open-$status');
      native.pending.last.complete({
        'success': false,
        'reasonCode': 'http_$status',
      });
      await tester.pump();
      await tester.pump(const Duration(seconds: 20));
      expect(native.opens, hasLength(1));
      expect(find.textContaining('El servidor rechazó'), findsOneWidget);
      await tester.tap(find.text('Recargar canal'));
      await tester.pump(const Duration(milliseconds: 3100));
      await tester.pump();
      expect(native.opens, hasLength(2));
      native.succeedLast();
      await tester.pump();
      await _finish(tester, manager);
    });

    _testPlaybackWidget(
        'a runtime HTTP $status never rotates/reopens the denied channel',
        (tester) async {
      await _mount(tester, manager, caseId: 'denied-runtime-$status');
      native.succeedLast();
      manager.playing.add(true);
      await tester.pump();
      manager.runtimeError(code: 'http_$status');
      await tester.pump();
      await tester.pump(const Duration(seconds: 20));
      expect(native.opens, hasLength(1));
      expect(find.textContaining('El servidor rechazó'), findsOneWidget);
      await _nextChannel(tester);
      await tester.pump(const Duration(milliseconds: 100));
      expect(native.opens, hasLength(2));
      expect((native.opens.last['urls'] as List).first,
          endsWith('/denied-runtime-$status/1.ts'));
      native.succeedLast();
      await tester.pump();
      await _finish(tester, manager);
    });
  }

  for (final reason in [
    'live_stream_ended',
    'http_410',
    'resume_seek_unverified',
    'playback_rate_unstable',
    'resume_seek_rejected',
  ]) {
    _testPlaybackWidget('terminal $reason requires a new user intent',
        (tester) async {
      await _mount(tester, manager, caseId: reason);
      native.succeedLast();
      manager.playing.add(true);
      await tester.pump();
      manager.runtimeError(code: reason);
      await tester.pump();
      await tester.pump(const Duration(seconds: 20));
      expect(native.opens, hasLength(1));
      expect(find.text('Recargar canal'), findsOneWidget);
      await tester.tap(find.text('Recargar canal'));
      await tester.pump();
      await tester.pump();
      expect(native.opens, hasLength(2));
      native.succeedLast();
      await tester.pump();
      await _finish(tester, manager);
    });
  }

  _testPlaybackWidget('brief playing does not replenish native retry budget',
      (tester) async {
    await _mount(tester, manager, caseId: 'bounded-retry');
    native.succeedLast();
    manager.playing.add(true);
    await tester.pump();
    manager.runtimeError();
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 3100));
    await tester.pump();
    expect(native.opens, hasLength(2));
    native.succeedLast(candidate: 1);
    manager.playing.add(true);
    await tester.pump();
    manager.runtimeError();
    await tester.pump();
    await tester.pump(const Duration(seconds: 30));
    expect(native.opens, hasLength(2));
    expect(find.text('Recargar canal'), findsOneWidget);
    await _nextChannel(tester);
    await tester.pump(const Duration(milliseconds: 100));
    expect(native.opens, hasLength(3));
    native.succeedLast();
    await tester.pump();
    await _finish(tester, manager);
  });

  _testPlaybackWidget('live completion stops the source without reopening it',
      (tester) async {
    await _mount(tester, manager, caseId: 'live-eof');
    native.succeedLast();
    manager.playing.add(true);
    await tester.pump();
    final before = native.stops;
    manager.completions.add(true);
    await tester.pump();
    await tester.pump(const Duration(seconds: 20));
    expect(native.stops, before + 1);
    expect(native.opens, hasLength(1));
    expect(find.text('Recargar canal'), findsOneWidget);
    await _finish(tester, manager);
  });

  _testPlaybackWidget(
      'terminal VOD close cannot replace the manual retry checkpoint with zero',
      (tester) async {
    await _mount(tester, manager, caseId: 'vod-checkpoint', isLive: false);
    native.succeedLast();
    manager.playing.add(true);
    await tester.pump();
    manager.durations.add(const Duration(hours: 2));
    manager.positions.add(const Duration(minutes: 17, seconds: 42));
    await tester.pump();
    manager.runtimeError(code: 'stream_interrupted');
    await tester.pump();
    manager.positions.add(Duration.zero); // Native release publishes stopped.
    await tester.pump();
    await tester.pump(const Duration(seconds: 20));
    expect(native.opens, hasLength(1));
    await tester.tap(find.text('Reintentar'));
    await tester.pump();
    await tester.pump();
    expect(native.opens, hasLength(2));
    expect(native.opens.last['startPositionMs'], 1062000);
    native.succeedLast();
    await tester.pump();
    await _finish(tester, manager);
  });

  _testPlaybackWidget(
      'leaving during initialization cannot initialize a disposed player',
      (tester) async {
    manager.initialization = Completer<void>();
    await _mount(tester, manager, caseId: 'leave-before-init');
    expect(native.opens, isEmpty);
    await tester.pumpWidget(const SizedBox());
    manager.initialization!.complete();
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    expect(manager.decoderModeReads, 0);
    expect(native.opens, isEmpty);
    expect(AppBackHandler.routeInterceptor, isNull);
    await manager.closeStreams();
    expect(tester.takeException(), isNull);
  });

  _testPlaybackWidget(
      'Back leaves a failed Continue Watching attempt with one press',
      (tester) async {
    final navigator = GlobalKey<NavigatorState>();
    await tester.pumpWidget(MaterialApp(
      navigatorKey: navigator,
      builder: (_, child) => AppBackHandler(
        navigatorKey: navigator,
        child: child!,
      ),
      home: const Scaffold(body: Text('Catalogo de prueba')),
    ));
    unawaited(navigator.currentState!.push(MaterialPageRoute<void>(
      builder: (_) => PlayerScreenNative(
        title: 'Pelicula',
        primaryUrl: 'https://example.invalid/resume.mp4',
        isLive: false,
        itemType: 'vod',
        playerManager: manager,
      ),
    )));
    for (var frame = 0; frame < 6; frame++) {
      await tester.pump(const Duration(milliseconds: 80));
    }
    native.pending.single.complete({
      'success': false,
      'reasonCode': 'resume_seek_unverified',
    });
    await tester.pumpAndSettle();
    expect(find.textContaining('No se pudo confirmar'), findsOneWidget);

    final reply = Completer<void>();
    tester.binding.defaultBinaryMessenger.handlePlatformMessage(
      'nexo/back',
      const StandardMethodCodec().encodeMethodCall(const MethodCall('back')),
      (_) => reply.complete(),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 200));
    await reply.future;
    await tester.pumpAndSettle();
    expect(find.text('Catalogo de prueba'), findsOneWidget);
    expect(find.byType(PlayerScreenNative), findsNothing);
    expect(native.opens, hasLength(1));
    await _finish(tester, manager);
  });

  _testPlaybackWidget(
      'EOF recommendations then two Back presses return to catalog safely',
      (tester) async {
    final navigator = GlobalKey<NavigatorState>();
    await tester.pumpWidget(MaterialApp(
      navigatorKey: navigator,
      builder: (_, child) => AppBackHandler(
        navigatorKey: navigator,
        child: child!,
      ),
      home: const Scaffold(body: Text('Catalogo de prueba')),
    ));
    unawaited(navigator.currentState!.push(MaterialPageRoute<void>(
      builder: (_) => PlayerScreenNative(
        title: 'Pelicula',
        primaryUrl: 'https://example.invalid/first.mp4',
        isLive: false,
        itemType: 'vod',
        playerManager: manager,
        playlist: const [
          {
            'id': 'first',
            'title': 'Pelicula',
            'url': 'https://example.invalid/first.mp4'
          },
          {
            'id': 'second',
            'title': 'Siguiente',
            'url': 'https://example.invalid/second.mp4'
          },
        ],
      ),
    )));
    for (var frame = 0; frame < 6; frame++) {
      await tester.pump(const Duration(milliseconds: 80));
    }
    expect(native.opens, hasLength(1));
    native.succeedLast();
    await tester.pump();
    manager.completions.add(true);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 50));
    expect(find.byType(PlayerRecommendations), findsOneWidget);

    Future<void> back() async {
      final reply = Completer<void>();
      tester.binding.defaultBinaryMessenger.handlePlatformMessage(
        'nexo/back',
        const StandardMethodCodec().encodeMethodCall(const MethodCall('back')),
        (_) => reply.complete(),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 200));
      await reply.future;
    }

    await back();
    expect(find.byType(PlayerRecommendations), findsNothing);
    expect(find.byType(PlayerScreenNative), findsOneWidget);
    await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 220)));
    await back();
    await tester.pumpAndSettle();
    expect(find.text('Catalogo de prueba'), findsOneWidget);
    expect(find.byType(PlayerScreenNative), findsNothing);
    expect(AppBackHandler.routeInterceptor, isNull);
    expect(native.opens, hasLength(1));
    await _finish(tester, manager);
  });

  _testPlaybackWidget('old route disposal cannot stop the replacement player',
      (tester) async {
    final navigator = GlobalKey<NavigatorState>();
    await tester.pumpWidget(MaterialApp(
      navigatorKey: navigator,
      home: const Scaffold(body: Text('Catalogo')),
    ));
    Widget player(String id) => PlayerScreenNative(
          key: ValueKey(id),
          title: id,
          primaryUrl: 'https://example.invalid/$id.mp4',
          isLive: false,
          playerManager: manager,
        );
    unawaited(navigator.currentState!.push(MaterialPageRoute<void>(
      builder: (_) => player('anterior'),
    )));
    for (var frame = 0; frame < 6; frame++) {
      await tester.pump(const Duration(milliseconds: 80));
    }
    native.succeedLast();
    await tester.pump();
    unawaited(navigator.currentState!.pushReplacement(MaterialPageRoute<void>(
      builder: (_) => player('actual'),
    )));
    for (var frame = 0; frame < 5 && native.opens.length < 2; frame++) {
      await tester.pump(const Duration(milliseconds: 20));
    }
    expect(native.opens, hasLength(2));
    native.succeedLast();
    await tester.pump();
    final stopsWhileOpeningReplacement = native.stops;
    await tester.pump(const Duration(seconds: 1));
    expect(native.stops, stopsWhileOpeningReplacement,
        reason: 'The outgoing route must not close the new shared session');
    expect(find.byKey(const ValueKey('actual')), findsOneWidget);
    expect(AppBackHandler.routeInterceptor, isNotNull);
    await _finish(tester, manager);
  });

  _testPlaybackWidget(
      'stale desktop timeout cannot stop a replacement playback session',
      (tester) async {
    manager.engine = PlaybackEngineKind.mediaKit;
    native.completePendingOnStop = false;
    final navigator = GlobalKey<NavigatorState>();
    await tester.pumpWidget(MaterialApp(
      navigatorKey: navigator,
      home: const Scaffold(body: Text('Catalogo')),
    ));
    Widget player(String id) => PlayerScreenNative(
          key: ValueKey(id),
          title: id,
          primaryUrl: 'https://example.invalid/$id.mp4',
          isLive: false,
          playerManager: manager,
        );
    unawaited(navigator.currentState!.push(MaterialPageRoute<void>(
      builder: (_) => player('apertura lenta'),
    )));
    for (var frame = 0; frame < 6; frame++) {
      await tester.pump(const Duration(milliseconds: 80));
    }
    expect(native.opens, hasLength(1));
    unawaited(navigator.currentState!.pushReplacement(MaterialPageRoute<void>(
      builder: (_) => player('actual'),
    )));
    for (var frame = 0; frame < 5 && native.opens.length < 2; frame++) {
      await tester.pump(const Duration(milliseconds: 20));
    }
    expect(native.opens, hasLength(2));
    native.succeedLast();
    await tester.pump();
    final stopsBeforeOldTimeout = native.stops;
    await tester.pump(const Duration(seconds: 35));
    await tester.pump();
    expect(native.stops, stopsBeforeOldTimeout,
        reason: 'An expired timeout belongs to the outgoing route only');
    expect(find.byKey(const ValueKey('actual')), findsOneWidget);
    for (final result in native.pending) {
      if (!result.isCompleted) result.complete({'success': false});
    }
    await tester.pump();
    await _finish(tester, manager);
  });

  test('working candidate expires and is isolated by account/provider/channel',
      () {
    var now = DateTime.utc(2026, 10, 28);
    final memory = LiveCandidateMemory(now: () => now);
    final candidates = [
      'https://example.invalid/1.ts',
      'https://example.invalid/1.m3u8'
    ];
    memory.remember('account-a|provider-a|1', candidates.last);
    expect(memory.preferredIndex('account-a|provider-a|1', candidates), 1);
    expect(memory.preferredIndex('account-b|provider-a|1', candidates), 0);
    expect(memory.preferredIndex('account-a|provider-b|1', candidates), 0);
    expect(memory.preferredIndex('account-a|provider-a|2', candidates), 0);
    now = now.add(const Duration(minutes: 30));
    expect(memory.preferredIndex('account-a|provider-a|1', candidates), 0);
  });
}
