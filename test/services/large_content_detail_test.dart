import 'dart:convert';
import 'dart:io';

import 'package:nexo_player/models/models.dart';
import 'package:nexo_player/services/api_service.dart';
import 'package:nexo_player/services/content_cache_store.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  HttpOverrides.global = null;
  setUp(() => SharedPreferences.setMockInitialValues({}));
  final detail = {
    'info': {'name': 'Serie de prueba: acción y 日本語'},
    'episodes': {
      '1': List.generate(
          700,
          (index) => {
                'id': '$index',
                'title': 'Episodio $index: aventura y misterio',
                'container_extension': 'mp4',
                'info': {
                  'plot': List.filled(15, 'Descripción del episodio').join(' ')
                }
              })
    }
  };

  test('large series/movie details preserve nested episodes and Unicode',
      () async {
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    final subscription = server.listen((request) async {
      request.response
        ..headers.contentType = ContentType.json
        ..write(jsonEncode(detail));
      await request.response.close();
    });
    addTearDown(() async {
      await subscription.cancel();
      await server.close(force: true);
    });
    final api = ApiService(Account(
        name: 'Synthetic details',
        baseUrl: 'http://127.0.0.1:${server.port}',
        username: 'synthetic',
        password: 'synthetic'));
    expect(await api.getSeriesInfo('1'), detail);
    expect(await api.getVodInfo('2'), detail);
  });

  test('malformed large detail returns the existing safe null result',
      () async {
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    final subscription = server.listen((request) async {
      request.response
        ..headers.contentType = ContentType.json
        ..write('{"info":${List.filled(32000, 'x').join()}');
      await request.response.close();
    });
    addTearDown(() async {
      await subscription.cancel();
      await server.close(force: true);
    });
    final api = ApiService(Account(
        name: 'Malformed details',
        baseUrl: 'http://127.0.0.1:${server.port}',
        username: 'synthetic',
        password: 'synthetic'));
    expect(await api.getSeriesInfo('1'), isNull);
  });

  test('a one-item series cache round-trips hundreds of nested episodes',
      () async {
    final root = await Directory.systemTemp.createTemp('nexo-details-');
    const channel = MethodChannel('plugins.flutter.io/path_provider');
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(channel, (_) async => root.path);
    addTearDown(() async {
      messenger.setMockMethodCallHandler(channel, null);
      await root.delete(recursive: true);
    });
    final cache = ContentCacheStore.instance;
    await cache.put(
        key: 'content|synthetic|series_info_1',
        accountKey: 'synthetic',
        scope: 'series_info_1',
        value: [detail]);
    final saved = await cache.read('content|synthetic|series_info_1');
    expect(saved?.value, [detail]);
    expect(
        await root
            .list(recursive: true)
            .where((e) => e.path.endsWith('.tmp'))
            .toList(),
        isEmpty,
        reason: 'Successful persistence leaves no temporary catalog');
  });
}
