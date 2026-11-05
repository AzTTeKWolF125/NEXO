import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:nexo_player/models/models.dart';
import 'package:nexo_player/services/api_service.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));

  test('authentication is not queued behind pending catalog downloads',
      () async {
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    final firstArrived = Completer<HttpRequest>();
    final order = <String>[];
    final subscription = server.listen((request) async {
      final action = request.uri.queryParameters['action'] ?? 'auth';
      order.add(action);
      if (order.length == 1) {
        firstArrived.complete(request);
        return;
      }
      request.response
        ..headers.contentType = ContentType.json
        ..write(action == 'auth'
            ? '{"user_info":{"auth":1,"status":"Active"}}'
            : '[]');
      await request.response.close();
    });
    addTearDown(() async {
      await subscription.cancel();
      await server.close(force: true);
    });
    final api = ApiService(Account(
        name: 'Interactive request priority',
        baseUrl: 'http://127.0.0.1:${server.port}',
        username: 'synthetic',
        password: 'synthetic'));
    final first = api.getLiveCategories();
    final request = await firstArrived.future;
    final catalog = api.getLiveStreams();
    final authentication = api.getUserInfo();
    request.response
      ..headers.contentType = ContentType.json
      ..write('[]');
    await request.response.close();
    await first;
    expect(await authentication, isNotNull);
    await catalog;
    expect(order, ['get_live_categories', 'auth', 'get_live_streams']);
  });

  test('queued catalog work stops when the first response imposes a cooldown',
      () async {
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    var requests = 0;
    final subscription = server.listen((request) async {
      requests++;
      await Future<void>.delayed(const Duration(milliseconds: 60));
      request.response
        ..statusCode = HttpStatus.tooManyRequests
        ..headers.set(HttpHeaders.retryAfterHeader, '60')
        ..write('rate limited');
      await request.response.close();
    });
    addTearDown(() async {
      await subscription.cancel();
      await server.close(force: true);
    });
    final api = ApiService(Account(
      name: 'Queued block test',
      baseUrl: 'http://127.0.0.1:${server.port}',
      username: 'synthetic',
      password: 'synthetic',
    ));
    final results = await Future.wait([
      api.getLiveCategories().then<Object>((v) => v,
          onError: (Object error, StackTrace _) => error),
      api.getLiveStreams().then<Object>((v) => v,
          onError: (Object error, StackTrace _) => error),
      api.getVodStreams().then<Object>((v) => v,
          onError: (Object error, StackTrace _) => error),
    ]);
    expect(requests, 1);
    expect(results, everyElement(isA<ApiRequestException>()));
    expect(results.cast<ApiRequestException>().every((e) => e.temporaryBlock),
        isTrue);
  });

  test('slow catalog responses never overlap requests to the same host',
      () async {
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    var active = 0;
    var maximumActive = 0;
    var requests = 0;
    final subscription = server.listen((request) async {
      requests++;
      active++;
      if (active > maximumActive) maximumActive = active;
      await Future<void>.delayed(const Duration(milliseconds: 450));
      request.response
        ..headers.contentType = ContentType.json
        ..write('[]');
      await request.response.close();
      active--;
    });
    addTearDown(() async {
      await subscription.cancel();
      await server.close(force: true);
    });
    final api = ApiService(Account(
      name: 'Serial catalog test',
      baseUrl: 'http://127.0.0.1:${server.port}',
      username: 'synthetic',
      password: 'synthetic',
    ));
    await Future.wait([
      api.getLiveCategories(),
      api.getLiveStreams(),
      api.getVodStreams(),
    ]);
    expect(requests, 3);
    expect(maximumActive, 1);
  });

  test('large catalog keeps Unicode titles and encoded poster URLs intact',
      () async {
    final catalog = List.generate(
        2000,
        (index) => {
              'stream_id': index,
              'name': 'Película $index — niño 日本語',
              'stream_icon':
                  'https://images.test/poster%20$index.jpg?token=x%2Fy%3D',
            });
    final payload = utf8.encode(jsonEncode(catalog));
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    var requests = 0;
    final subscription = server.listen((request) async {
      requests++;
      request.response
        ..headers.contentType = ContentType.json
        ..add(payload);
      await request.response.close();
    });
    addTearDown(() async {
      await subscription.cancel();
      await server.close(force: true);
    });
    final api = ApiService(Account(
      name: 'Large catalog test',
      baseUrl: 'http://127.0.0.1:${server.port}',
      username: 'user',
      password: 'pass',
    ));

    final result = await api.getVodStreams();
    expect(requests, 1);
    expect(result, hasLength(2000));
    expect(result.first['name'], catalog.first['name']);
    expect(result.last['name'], catalog.last['name']);
    expect(result.last['stream_icon'], catalog.last['stream_icon']);
  });

  test('catalog requests keep a short rate-limited cadence', () async {
    final requestTimes = <DateTime>[];
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    final subscription = server.listen((request) async {
      requestTimes.add(DateTime.now());
      request.response
        ..statusCode = HttpStatus.ok
        ..headers.contentType = ContentType.json
        ..write(jsonEncode(const []));
      await request.response.close();
    });

    final api = ApiService(
      Account(
        name: 'Pacing test',
        baseUrl: 'http://127.0.0.1:${server.port}',
        username: 'user',
        password: 'pass',
      ),
    );

    final watch = Stopwatch()..start();
    await Future.wait([
      api.getLiveCategories(),
      api.getLiveStreams(),
    ]);
    watch.stop();

    expect(requestTimes, hasLength(2));
    expect(
      requestTimes[1].difference(requestTimes[0]),
      greaterThanOrEqualTo(const Duration(milliseconds: 250)),
    );
    expect(watch.elapsed, lessThan(const Duration(seconds: 2)));

    await subscription.cancel();
    await server.close(force: true);
  });

  test('temporary server block stops the refresh instead of returning empty',
      () async {
    var requests = 0;
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    final subscription = server.listen((request) async {
      requests++;
      request.response
        ..statusCode = HttpStatus.tooManyRequests
        ..headers.set(HttpHeaders.retryAfterHeader, '60')
        ..write('rate limited');
      await request.response.close();
    });

    final api = ApiService(
      Account(
        name: 'Block test',
        baseUrl: 'http://127.0.0.1:${server.port}',
        username: 'user',
        password: 'pass',
      ),
    );

    await expectLater(
      api.getSeries(),
      throwsA(
        isA<ApiRequestException>()
            .having((error) => error.statusCode, 'statusCode', 429)
            .having((error) => error.temporaryBlock, 'temporaryBlock', isTrue),
      ),
    );
    expect(requests, 1);

    await subscription.cancel();
    await server.close(force: true);
  });

  test('an unspecified 503 does not create a local half-hour refresh lockout',
      () async {
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    final subscription = server.listen((request) async {
      request.response.statusCode = HttpStatus.serviceUnavailable;
      await request.response.close();
    });
    addTearDown(() async {
      await subscription.cancel();
      await server.close(force: true);
    });
    final api = ApiService(Account(
      name: 'Temporary unavailable',
      baseUrl: 'http://127.0.0.1:${server.port}',
      username: 'synthetic',
      password: 'synthetic',
    ));
    final started = DateTime.now();
    await expectLater(
        api.getSeries(),
        throwsA(isA<ApiRequestException>()
            .having((e) => e.retryAt, 'retryAt', isNotNull)
            .having((e) => e.retryAt!.difference(started).inSeconds,
                'local backoff seconds', inInclusiveRange(59, 62))));
  });

  test('404 does not duplicate the request using POST', () async {
    var getRequests = 0;
    var postRequests = 0;
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    final subscription = server.listen((request) async {
      if (request.method == 'GET') getRequests++;
      if (request.method == 'POST') postRequests++;
      request.response
        ..statusCode = HttpStatus.notFound
        ..write('not found');
      await request.response.close();
    });

    final api = ApiService(
      Account(
        name: 'No duplicate test',
        baseUrl: 'http://127.0.0.1:${server.port}',
        username: 'user',
        password: 'pass',
      ),
    );

    await expectLater(
      api.getVodStreams(),
      throwsA(
        isA<ApiRequestException>()
            .having((error) => error.statusCode, 'statusCode', 404)
            .having((error) => error.temporaryBlock, 'temporaryBlock', isFalse),
      ),
    );
    expect(getRequests, 1);
    expect(postRequests, 0);

    await subscription.cancel();
    await server.close(force: true);
  });

  test('403 de credenciales no bloquea el host para el siguiente intento',
      () async {
    var requests = 0;
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    final subscription = server.listen((request) async {
      requests++;
      request.response
        ..statusCode = HttpStatus.forbidden
        ..write('invalid credentials');
      await request.response.close();
    });

    final api = ApiService(
      Account(
        name: 'Credential retry test',
        baseUrl: 'http://127.0.0.1:${server.port}',
        username: 'user',
        password: 'wrong',
      ),
    );

    for (var attempt = 0; attempt < 2; attempt++) {
      await expectLater(
        api.getLiveStreams(),
        throwsA(
          isA<ApiRequestException>()
              .having((error) => error.statusCode, 'statusCode', 403)
              .having(
                  (error) => error.temporaryBlock, 'temporaryBlock', isFalse),
        ),
      );
    }
    expect(requests, 2);

    await subscription.cancel();
    await server.close(force: true);
  });
}
