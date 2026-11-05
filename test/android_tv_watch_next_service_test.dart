import 'package:nexo_player/models/models.dart';
import 'package:nexo_player/services/android_tv_watch_next_service.dart';
import 'package:nexo_player/services/native_continue_watching_service.dart';
import 'package:nexo_player/state/app_state.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const historyChannel = MethodChannel('nexo/native_player_activity');
  const watchNextChannel = MethodChannel('nexo/watch_next');
  const account = Account(
    name: 'Test profile',
    baseUrl: 'http://provider.example',
    username: 'test-user',
    password: 'test-password',
  );
  final calls = <MethodCall>[];
  final historyCalls = <MethodCall>[];
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    debugDefaultTargetPlatformOverride = TargetPlatform.android;
    calls.clear();
    historyCalls.clear();
    messenger.setMockMethodCallHandler(historyChannel, (call) async {
      historyCalls.add(call);
      return '[]';
    });
    messenger.setMockMethodCallHandler(watchNextChannel, (call) async {
      calls.add(call);
      return true;
    });
  });
  tearDown(() {
    debugDefaultTargetPlatformOverride = null;
    messenger.setMockMethodCallHandler(historyChannel, null);
    messenger.setMockMethodCallHandler(watchNextChannel, null);
  });

  Future<void> publish(int progress, {int duration = 1000}) =>
      AndroidTvWatchNextService.upsertContinue(
        account: account,
        id: 'episode-7',
        type: 'series',
        title: 'Episode seven',
        imageUrl: 'http://images.example/poster.jpg',
        progressSeconds: progress,
        durationSeconds: duration,
        parentId: 'series-1',
        parentTitle: 'Series one',
      );

  test('startup reconciles launcher even with no account or native history',
      () async {
    final state = AppState();
    await NativeContinueWatchingService.syncToState(state);
    expect(historyCalls.single.method, 'continueHistory');
    expect(calls.single.method, 'reconcile');
    expect(calls.single.arguments, {'allowedAccountIds': <String>[]});
    expect(state.watchHistory, isEmpty);
  });

  test('account reconciliation sends only loaded opaque profile identifiers',
      () async {
    const renamed = Account(
        name: 'Renamed',
        baseUrl: 'http://provider.example',
        username: 'test-user',
        password: 'new-password');
    final state = AppState();
    state.accounts.addAll([account, renamed]);
    await NativeContinueWatchingService.syncToState(state);
    final arguments = calls.single.arguments as Map;
    expect(arguments['allowedAccountIds'],
        [account.launcherAccountId, renamed.launcherAccountId]);
    expect(arguments.keys, ['allowedAccountIds']);
    expect(arguments.toString(), isNot(contains('test-user')));
    expect(arguments.toString(), isNot(contains('new-password')));
  });

  test('launcher cleanup does not truncate or rewrite application history',
      () async {
    final state = AppState();
    final items = List.generate(
        40,
        (index) => WatchedItem(
              id: 'movie-$index',
              title: 'Movie $index',
              imageUrl: '',
              streamUrl: '',
              type: 'vod',
              watchedAt: DateTime.utc(2026, 1, index % 28 + 1),
              progressSeconds: 200,
              durationSeconds: 2000,
              accountKey: account.continueAccountKey,
            ));
    state.watchHistory.addAll(items);
    await NativeContinueWatchingService.syncToState(state);
    expect(state.watchHistory, orderedEquals(items));
    expect(state.watchHistory.first.watchedAt, DateTime.utc(2026, 1, 1));
    expect(historyCalls.map((call) => call.method), ['continueHistory']);
    expect(calls.map((call) => call.method), ['reconcile']);
  });

  test('missing legacy history plugin still permits launcher reconciliation',
      () async {
    messenger.setMockMethodCallHandler(historyChannel, (_) async {
      throw PlatformException(code: 'legacy_history_unavailable');
    });
    await NativeContinueWatchingService.syncToState(AppState());
    expect(calls.single.method, 'reconcile');
  });

  test('malformed legacy history still permits launcher reconciliation',
      () async {
    messenger.setMockMethodCallHandler(historyChannel, (_) async => '{broken');
    await NativeContinueWatchingService.syncToState(AppState());
    expect(calls.single.method, 'reconcile');
  });

  test('95 percent completion removes only the actual episode identity',
      () async {
    await publish(950);
    expect(calls.single.method, 'remove');
    final arguments = calls.single.arguments as Map;
    expect(arguments['id'], 'episode-7');
    expect(arguments['type'], 'series');
    expect(arguments['accountId'], account.launcherAccountId);
    expect(arguments.containsKey('parentId'), isFalse);
    expect(arguments.containsKey('accountKey'), isFalse);
  });

  test('in progress publication retains episode and parent with opaque account',
      () async {
    await publish(949);
    expect(calls.single.method, 'upsert');
    final arguments = calls.single.arguments as Map;
    expect(arguments['id'], 'episode-7');
    expect(arguments['parentId'], 'series-1');
    expect(arguments['accountId'], account.launcherAccountId);
    expect(arguments['accountId'], isNot(contains('provider.example')));
    expect(arguments.keys, isNot(contains('streamUrl')));
  });

  test(
      'unknown duration remains resumable and short accidental starts are ignored',
      () async {
    await publish(30);
    expect(calls, isEmpty);
    await publish(120, duration: 0);
    expect(calls.single.method, 'upsert');
  });

  test('provider failure never blocks playback or touches history', () async {
    messenger.setMockMethodCallHandler(watchNextChannel, (_) async {
      throw PlatformException(code: 'provider_unavailable');
    });
    await publish(120);
    await AndroidTvWatchNextService.reconcile();
    await NativeContinueWatchingService.syncToState(AppState());
    expect(historyCalls.map((call) => call.method), ['continueHistory']);
  });

  test('desktop does not invoke Android history or TV provider channels',
      () async {
    debugDefaultTargetPlatformOverride = TargetPlatform.windows;
    await NativeContinueWatchingService.syncToState(AppState());
    await AndroidTvWatchNextService.reconcile();
    await publish(950);
    expect(historyCalls, isEmpty);
    expect(calls, isEmpty);
  });
}
