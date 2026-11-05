import 'dart:async';

import 'package:nexo_player/services/media_kit_http_failure.dart';
import 'package:nexo_player/services/player_manager.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:media_kit/media_kit.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _Streams implements PlayerStream {
  final errorEvents = StreamController<String>.broadcast();
  final logEvents = StreamController<PlayerLog>.broadcast();
  final playingEvents = StreamController<bool>.broadcast();
  final positionEvents = StreamController<Duration>.broadcast();
  @override
  Stream<String> get error => errorEvents.stream;
  @override
  Stream<PlayerLog> get log => logEvents.stream;
  @override
  Stream<bool> get playing => playingEvents.stream;
  @override
  Stream<Duration> get position => positionEvents.stream;
  @override
  Stream<Tracks> get tracks => const Stream.empty();
  @override
  Stream<bool> get buffering => const Stream.empty();
  @override
  Stream<Duration> get duration => const Stream.empty();
  @override
  Stream<bool> get completed => const Stream.empty();
  @override
  Stream<VideoParams> get videoParams => const Stream.empty();
  @override
  Stream<int?> get width => const Stream.empty();
  @override
  Stream<int?> get height => const Stream.empty();
  Future<void> close() async {
    await errorEvents.close();
    await logEvents.close();
    await playingEvents.close();
    await positionEvents.close();
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _TransportPlayer implements Player {
  final events = _Streams();
  final opens = <String>[];
  int stops = 0;
  PlatformPlayer? transportPlatform;
  @override
  PlayerState state = const PlayerState();
  @override
  PlayerStream get stream => events;
  @override
  PlatformPlayer? get platform => transportPlatform;
  @override
  Future<void> open(Playable playable, {bool play = true}) async {
    opens.add((playable as Media).uri);
    state = const PlayerState(playing: true); // Same optimistic state as SDK.
    events.playingEvents.add(true);
  }

  @override
  Future<void> stop() async {
    ++stops;
    state = const PlayerState();
    events.positionEvents.add(Duration.zero);
  }

  void warn(String message) => events.logEvents
      .add(PlayerLog(prefix: 'ffmpeg', level: 'warn', text: message));
  void sourceError(String source) =>
      events.errorEvents.add('Failed to open $source.');
  void progress() {
    events.positionEvents.add(const Duration(milliseconds: 100));
    state =
        const PlayerState(playing: true, position: Duration(milliseconds: 500));
    events.positionEvents.add(state.position);
  }

  @override
  Future<void> setSubtitleTrack(SubtitleTrack track) async {}
  @override
  Future<void> dispose() => events.close();
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _DiagnosticsPlatform extends PlatformPlayer {
  _DiagnosticsPlatform() : super(configuration: const PlayerConfiguration()) {
    completer.complete();
  }
  Completer<void>? diagnostics;
  bool entered = false;
  Future<void> setProperty(String name, String value) async {}
  Future<String> getProperty(String name,
      {bool waitForInitialization = true}) async {
    if (name == 'hwdec-current' && diagnostics != null) {
      entered = true;
      await diagnostics!.future;
    }
    return '';
  }
}

Future<void> _beginAttempt() =>
    Future<void>.delayed(const Duration(milliseconds: 120));

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUp(() => SharedPreferences.setMockInitialValues({}));

  test('HTTP status parser requires explicit protocol syntax', () {
    for (final text in [
      'HTTP/1.1 401 Unauthorized',
      'http: HTTP error 403 Forbidden',
      'HTTP status_code=410',
    ]) {
      expect(MediaKitHttpFailure.terminalCode(text), isNotNull);
    }
    for (final text in [
      'Movie 401 failed',
      'episode_id=403',
      'Failed to open https://example.invalid/movie/401.mp4.',
      'https://example.invalid/HTTP_error_403',
      'HTTP error 4010',
      'status=403',
      'HTTP error 503',
    ]) {
      expect(MediaKitHttpFailure.terminalCode(text), isNull, reason: text);
    }
  });

  test('a source prefix or extension is not the current exact URL', () {
    final attempt = MediaKitHttpAttempt(
        requestId: 1, url: 'https://example.invalid/channel');
    attempt.noteWarning('HTTP error 403 Forbidden');
    expect(
        attempt.classifyError(
            'Failed to open https://example.invalid/channel.ts.'),
        isNull);
    expect(
        attempt.classifyError(
            'Failed to open https://example.invalid/channel?old=1.'),
        isNull);
    expect(
        attempt
            .classifyError('Failed to open https://example.invalid/channel.'),
        'http_403');
  });

  for (final status in [401, 403, 410]) {
    test('manager stops HTTP $status without trying another candidate',
        () async {
      final player = _TransportPlayer();
      final manager = PlayerManager.withPlayerForTesting(player);
      final reasonsWhenNotified = <String?>[];
      final subscription = manager.errorStream.listen((_) {
        reasonsWhenNotified.add(manager.engineState.reasonCode);
      });
      const source = 'https://example.invalid/current.ts';
      final result = manager.openCandidates(
          [source, 'https://example.invalid/alternate.m3u8'],
          isLive: true);
      await _beginAttempt();
      expect(player.opens, [source]);
      // Optimistic playing alone must not commit this unsuccessful open.
      player.warn('http: HTTP error $status denied');
      player.sourceError(source);
      await Future<void>.delayed(Duration.zero);
      await Future<void>.delayed(Duration.zero);
      expect(await result, isNull);
      expect(player.opens, [source]);
      expect(manager.engineState.reasonCode, 'http_$status');
      expect(reasonsWhenNotified, everyElement('http_$status'));
      expect(player.stops, greaterThanOrEqualTo(2));
      await subscription.cancel();
      final disposing = manager.dispose();
      await Future<void>.delayed(Duration.zero);
      await disposing;
      await Future<void>.delayed(Duration.zero);
    });
  }

  test('an unpaired warning cannot stop a working source with numeric IDs',
      () async {
    final player = _TransportPlayer();
    final manager = PlayerManager.withPlayerForTesting(player);
    const source = 'https://example.invalid/movies/401.mp4?episode=403';
    final result = manager.openCandidates([source], isLive: true);
    await _beginAttempt();
    player.warn('http: HTTP error 403 Forbidden');
    player.events.logEvents.add(const PlayerLog(
      prefix: 'stream',
      level: 'error',
      text: 'Failed to open https://example.invalid/old.ts.',
    ));
    await Future<void>.delayed(Duration.zero);
    expect(player.stops, 1);
    player.progress();
    await Future<void>.delayed(Duration.zero);
    await Future<void>.delayed(Duration.zero);
    expect(await result, source);
    expect(manager.engineState.reasonCode, isNull);
    final disposing = manager.dispose();
    await Future<void>.delayed(Duration.zero);
    await disposing;
    await Future<void>.delayed(Duration.zero);
  });

  test('the next request cannot inherit the previous pending HTTP status',
      () async {
    final player = _TransportPlayer();
    final manager = PlayerManager.withPlayerForTesting(player);
    const oldSource = 'https://example.invalid/old.ts';
    const newSource = 'https://example.invalid/new.ts';
    final first = manager.openCandidates([oldSource], isLive: true);
    await _beginAttempt();
    player.warn('HTTP error 403 denied');
    await Future<void>.delayed(Duration.zero);
    player.progress();
    await Future<void>.delayed(Duration.zero);
    await Future<void>.delayed(Duration.zero);
    expect(await first, oldSource);
    final second = manager.openCandidates([newSource], isLive: true);
    await _beginAttempt();
    player.events.logEvents.add(const PlayerLog(
      prefix: 'stream',
      level: 'error',
      text: 'Failed to open https://example.invalid/new.ts.',
    ));
    await Future<void>.delayed(Duration.zero);
    player.progress();
    await Future<void>.delayed(Duration.zero);
    await Future<void>.delayed(Duration.zero);
    expect(await second, newSource);
    expect(manager.engineState.reasonCode, isNull);
    final disposing = manager.dispose();
    await Future<void>.delayed(Duration.zero);
    await disposing;
    await Future<void>.delayed(Duration.zero);
  });

  test('a fixed bookmark is not proof of playback progress', () async {
    final player = _TransportPlayer();
    final manager = PlayerManager.withPlayerForTesting(player);
    const source = 'https://example.invalid/resume.mp4';
    var resolved = false;
    final result = manager.openCandidates([source],
        isLive: true, startPosition: const Duration(minutes: 17));
    unawaited(result.then((_) {
      resolved = true;
    }));
    await _beginAttempt();
    player.state =
        const PlayerState(playing: true, position: Duration(minutes: 17));
    player.events.positionEvents.add(player.state.position);
    await Future<void>.delayed(Duration.zero);
    expect(resolved, isFalse);
    player.events.positionEvents.add(player.state.position);
    await Future<void>.delayed(Duration.zero);
    expect(resolved, isFalse);
    player.events.positionEvents
        .add(const Duration(minutes: 17, milliseconds: 500));
    await Future<void>.delayed(Duration.zero);
    expect(await result, source);
    await manager.dispose();
  });

  test('superseded diagnostics cannot publish stale success', () async {
    final platform = _DiagnosticsPlatform();
    final player = _TransportPlayer()..transportPlatform = platform;
    final manager = PlayerManager.withPlayerForTesting(player);
    const oldSource = 'https://example.invalid/old.ts';
    const newSource = 'https://example.invalid/new.ts';
    final first = manager.openCandidates([oldSource], isLive: true);
    await _beginAttempt();
    platform.diagnostics = Completer<void>();
    player.progress();
    await Future<void>.delayed(Duration.zero);
    expect(platform.entered, isTrue);
    final states = <PlaybackEngineState>[];
    final sub = manager.engineStateStream.listen(states.add);
    final second = manager.openCandidates([newSource], isLive: true);
    platform.diagnostics!.complete();
    await _beginAttempt();
    expect(
        states.where((e) =>
            !e.switchInProgress && e.diagnostics?['openedUrl'] == oldSource),
        isEmpty);
    player.progress();
    await Future<void>.delayed(Duration.zero);
    expect(await first, isNull);
    expect(await second, newSource);
    await sub.cancel();
    await manager.dispose();
  });
}
