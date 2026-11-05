import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:nexo_player/models/models.dart';
import 'package:nexo_player/services/content_refresh_service.dart';
import 'package:nexo_player/state/app_state.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _RefreshState implements AppState {
  _RefreshState(this.account);
  final Account account;

  @override
  String get activeAccountKey => account.accountKey;
  @override
  bool get playbackActive => false;
  @override
  Future<bool> validateActiveAccount({bool force = false}) async => true;
  @override
  Future<void> flushPersistentCache() async {}
  @override
  Future<void> markContentRefreshed(Account? account,
      {String scope = '', bool manual = false, String message = ''}) async {}
  @override
  dynamic noSuchMethod(Invocation invocation) => null;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  HttpOverrides.global = null;

  test('first live catalog is usable while the full movie catalog is pending',
      () async {
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    final releaseMovies = Completer<void>();
    var allFinished = false;
    final requests = <String>[];
    final subscription = server.listen((request) async {
      final action = request.uri.queryParameters['action']!;
      requests.add(action);
      if (action == 'get_vod_streams') await releaseMovies.future;
      request.response
        ..headers.contentType = ContentType.json
        ..write('[{"stream_id":1,"category_id":"1","name":"Test"}]');
      await request.response.close();
    });
    addTearDown(() async {
      if (!releaseMovies.isCompleted) releaseMovies.complete();
      await subscription.cancel();
      await server.close(force: true);
    });
    SharedPreferences.setMockInitialValues({});
    final account = Account(
        name: 'First install test',
        baseUrl: 'http://127.0.0.1:${server.port}',
        username: 'synthetic',
        password: 'synthetic');
    final state = _RefreshState(account);
    final full =
        ContentRefreshService.refreshAll(account: account, state: state)
            .whenComplete(() => allFinished = true);
    final live =
        await ContentRefreshService.refreshLive(account: account, state: state)
            .timeout(const Duration(seconds: 4));
    expect(live.liveStreams, 1);
    expect(allFinished, isFalse);
    releaseMovies.complete();
    await full;
    expect(
        requests.where((action) => action == 'get_live_streams'), hasLength(1));
    expect(requests, hasLength(6));
  });

  test(
      'manual refresh can repeat immediately and still deduplicates active work',
      () async {
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    var requests = 0;
    final subscription = server.listen((request) async {
      requests++;
      request.response
        ..headers.contentType = ContentType.json
        ..write(jsonEncode([
          {'stream_id': 1, 'category_id': '1', 'name': 'Synthetic channel'}
        ]));
      await request.response.close();
    });
    addTearDown(() async {
      await subscription.cancel();
      await server.close(force: true);
    });
    final account = Account(
        name: 'Manual refresh test',
        baseUrl: 'http://127.0.0.1:${server.port}',
        username: 'synthetic',
        password: 'synthetic');
    SharedPreferences.setMockInitialValues({
      'manualRefreshAt|${account.accountKey}|live':
          DateTime.now().toIso8601String(),
    });
    final state = _RefreshState(account);
    await Future.wait([
      ContentRefreshService.refreshLive(
          account: account, state: state, manual: true),
      ContentRefreshService.refreshLive(
          account: account, state: state, manual: true),
    ]);
    expect(requests, 2,
        reason: 'Concurrent refreshes share the same operation');
    final again = await ContentRefreshService.refreshLive(
        account: account, state: state, manual: true);
    expect(again.liveStreams, 1);
    expect(requests, 4,
        reason: 'Completed refresh does not impose a manual wait');
  });
}
