import 'dart:async';
import 'dart:io';

import 'package:nexo_player/services/bounded_artwork_file_service.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;

void main() {
  Future<({HttpServer server, String url, http.Client client})> fixture(
      Future<void> Function(HttpRequest) serve) async {
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    final client = http.Client();
    server.listen((request) => unawaited(serve(request)));
    addTearDown(() async {
      client.close();
      await server.close(force: true);
    });
    return (
      server: server,
      url: 'http://127.0.0.1:${server.port}/original.jpg',
      client: client
    );
  }

  test('original bytes and cache metadata survive a successful transfer',
      () async {
    final source = await fixture((request) async {
      request.response.headers
        ..contentType = ContentType('image', 'jpeg')
        ..set('etag', 'poster-v1')
        ..set('cache-control', 'max-age=3600');
      request.response.add([1, 2, 3, 4]);
      await request.response.close();
    });
    final image =
        await BoundedArtworkFileService(client: source.client).get(source.url);
    expect(await image.content.expand((chunk) => chunk).toList(), [1, 2, 3, 4]);
    expect(image.eTag, 'poster-v1');
    expect(image.fileExtension, '.jpg');
    expect(
        image.validTill
            .isAfter(DateTime.now().add(const Duration(minutes: 59))),
        isTrue);
  });

  test('oversized chunked body fails before CacheManager can write a file',
      () async {
    final source = await fixture((request) async {
      request.response.add(List.filled(129, 5));
      await request.response.close();
    });
    await expectLater(
      BoundedArtworkFileService(client: source.client, maximumBytes: 128)
          .get(source.url),
      throwsA(isA<HttpException>()),
    );
  });

  test('deadline aborts a stalled response body instead of caching a partial',
      () async {
    final source = await fixture((request) async {
      request.response.add([1, 2]);
      await request.response.flush();
      // Deliberately keep this response open until fixture teardown.
    });
    await expectLater(
      BoundedArtworkFileService(
              client: source.client, timeout: const Duration(milliseconds: 100))
          .get(source.url),
      throwsA(isA<http.RequestAbortedException>()),
    );
  });
}
