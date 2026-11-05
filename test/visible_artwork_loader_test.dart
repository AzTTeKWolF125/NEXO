import 'dart:async';
import 'package:file/file.dart';
import 'package:file/memory.dart';

import 'package:nexo_player/services/visible_artwork_loader.dart';
import 'package:flutter_cache_manager/flutter_cache_manager.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;

class ControlledClient extends http.BaseClient {
  final pending = <String, Completer<http.StreamedResponse>>{};
  final requested = <String>[];
  final aborted = <String>[];

  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) {
    final url = request.url.toString();
    requested.add(url);
    final result = Completer<http.StreamedResponse>();
    pending[url] = result;
    (request as http.Abortable).abortTrigger!.then((_) {
      if (!result.isCompleted) {
        aborted.add(url);
        result.completeError(http.RequestAbortedException(request.url));
      }
    });
    return result.future;
  }

  void finish(String url) => pending[url]!.complete(
        http.StreamedResponse(Stream.value([1, 2, 3]), 200),
      );
}

Future<void> flush() async {
  for (var i = 0; i < 12; i++) {
    await Future<void>.delayed(Duration.zero);
  }
}

void main() {
  late Directory directory;
  late File cacheFile;
  late ControlledClient client;
  late VisibleArtworkLoader loader;
  late List<String> writes;

  setUp(() async {
    final fs = MemoryFileSystem();
    directory = await fs.directory('/artwork').create();
    cacheFile =
        await fs.file('${directory.path}/image.jpg').writeAsBytes([1, 2, 3]);
    client = ControlledClient();
    writes = [];
    loader = VisibleArtworkLoader(
      maxConcurrent: 4,
      client: client,
      readCache: (_) async => null,
      writeCache: (url, bytes, extension) async {
        writes.add(url);
        return FileInfo(cacheFile, FileSource.Online, DateTime(2030), url);
      },
    );
  });

  tearDown(() async {
    loader.dispose();
    await flush();
    await directory.delete(recursive: true);
  });

  test('disk hits bypass network defer and recycled misses never request HTTP',
      () async {
    loader.dispose();
    loader = VisibleArtworkLoader(
      maxConcurrent: 1,
      networkDefer: const Duration(seconds: 2),
      client: client,
      readCache: (url) async => url.endsWith('/cached')
          ? FileInfo(cacheFile, FileSource.Cache, DateTime(2030), url)
          : null,
      writeCache: (_, __, ___) async => throw StateError('Unexpected write'),
    );
    final miss = loader.acquire('https://art.test/discarded');
    final cached = loader.acquire('https://art.test/cached');
    final watch = Stopwatch()..start();
    expect(await cached.result.timeout(const Duration(milliseconds: 500)),
        isNotNull);
    expect(watch.elapsed, lessThan(const Duration(seconds: 1)));
    miss.release();
    cached.release();
    await flush();
    expect(client.requested, isEmpty);
  });

  test('scroll past 356 posters drops queued work and frees the final four',
      () async {
    final leases =
        List.generate(360, (i) => loader.acquire('https://art.test/$i'));
    await flush();
    expect(client.requested, hasLength(4));
    for (final lease in leases.take(356)) {
      lease.release();
    }
    await flush();
    expect(client.aborted, hasLength(4));
    expect(client.requested.skip(4),
        [for (var i = 356; i < 360; i++) 'https://art.test/$i']);
    for (var i = 356; i < 360; i++) {
      client.finish('https://art.test/$i');
      expect(await leases[i].result, isNotNull);
      leases[i].release();
    }
    expect(writes, hasLength(4));
  });

  test('shared poster survives while another visible card still needs it',
      () async {
    final first = loader.acquire('https://art.test/shared');
    final second = loader.acquire('https://art.test/shared');
    await flush();
    first.release();
    await flush();
    expect(client.aborted, isEmpty);
    expect(client.requested, hasLength(1));
    client.finish('https://art.test/shared');
    expect(await second.result, isNotNull);
    expect(writes, hasLength(1));
    second.release();
    second.release(); // Releasing a widget twice is harmless.
  });

  test('disk hit displays without opening a network request', () async {
    loader.dispose();
    loader = VisibleArtworkLoader(
      maxConcurrent: 1,
      client: client,
      readCache: (url) async =>
          FileInfo(cacheFile, FileSource.Cache, DateTime(2030), url),
      writeCache: (_, __, ___) async => throw StateError('Unexpected write'),
    );
    final lease = loader.acquire('https://art.test/cached');
    expect(await lease.result, isNotNull);
    expect(client.requested, isEmpty);
    lease.release();
  });

  test('cached visible poster does not wait behind a stalled download',
      () async {
    loader.dispose();
    loader = VisibleArtworkLoader(
      maxConcurrent: 1,
      client: client,
      readCache: (url) async => url.endsWith('/cached')
          ? FileInfo(cacheFile, FileSource.Cache, DateTime(2030), url)
          : null,
      writeCache: (_, __, ___) async => throw StateError('Unexpected write'),
    );
    final slow = loader.acquire('https://art.test/slow');
    await flush();
    expect(client.requested, ['https://art.test/slow']);

    FileInfo? displayed;
    final cached = loader.acquire('https://art.test/cached');
    unawaited(cached.result.then((info) => displayed = info));
    await flush();
    expect(displayed, isNotNull,
        reason: 'A disk hit must display even while HTTP capacity is full.');
    expect(client.requested, ['https://art.test/slow']);
    slow.release();
    cached.release();
  });

  test('disk work stays bounded and discarded cards never download', () async {
    loader.dispose();
    final reads = <String, Completer<FileInfo?>>{};
    loader = VisibleArtworkLoader(
      maxConcurrent: 4,
      maxConcurrentCacheLookups: 2,
      client: client,
      readCache: (url) => (reads[url] = Completer<FileInfo?>()).future,
      writeCache: (url, _, __) async =>
          FileInfo(cacheFile, FileSource.Online, DateTime(2030), url),
    );
    final leases =
        List.generate(2000, (i) => loader.acquire('https://art.test/$i'));
    await flush();
    expect(reads, hasLength(2));
    for (final lease in leases.take(1996)) {
      lease.release();
    }
    reads['https://art.test/0']!.complete(null);
    reads['https://art.test/1']!.complete(null);
    await flush();
    expect(reads.keys, [
      'https://art.test/0',
      'https://art.test/1',
      'https://art.test/1996',
      'https://art.test/1997',
    ]);
    expect(client.requested, isEmpty);
    for (var i = 1996; i < 2000; i++) {
      reads['https://art.test/$i']!.complete(null);
      await flush();
    }
    expect(client.requested,
        [for (var i = 1996; i < 2000; i++) 'https://art.test/$i']);
    for (final lease in leases.skip(1996)) {
      lease.release();
    }
  });

  test('disposal during disk lookup cannot start a late download', () async {
    loader.dispose();
    final read = Completer<FileInfo?>();
    loader = VisibleArtworkLoader(
      maxConcurrent: 1,
      client: client,
      readCache: (_) => read.future,
      writeCache: (_, __, ___) async => throw StateError('Unexpected write'),
    );
    final lease = loader.acquire('https://art.test/disposed');
    loader.dispose();
    read.complete(null);
    expect(await lease.result, isNull);
    lease.release();
    await flush();
    expect(client.requested, isEmpty);
    expect(() => loader.acquire('https://art.test/new'), throwsStateError);
  });

  test('unreadable disk cache falls back to one network request', () async {
    loader.dispose();
    loader = VisibleArtworkLoader(
      maxConcurrent: 1,
      client: client,
      readCache: (_) async => throw StateError('Cache unavailable'),
      writeCache: (url, _, __) async =>
          FileInfo(cacheFile, FileSource.Online, DateTime(2030), url),
    );
    final lease = loader.acquire('https://art.test/recover');
    await flush();
    expect(client.requested, ['https://art.test/recover']);
    client.finish('https://art.test/recover');
    expect(await lease.result, isNotNull);
    lease.release();
  });

  test('timeout releases network capacity instead of blocking later posters',
      () async {
    loader.dispose();
    loader = VisibleArtworkLoader(
      maxConcurrent: 1,
      timeout: const Duration(milliseconds: 30),
      client: client,
      readCache: (_) async => null,
      writeCache: (url, _, __) async =>
          FileInfo(cacheFile, FileSource.Online, DateTime(2030), url),
    );
    final slow = loader.acquire('https://art.test/slow');
    final next = loader.acquire('https://art.test/next');
    expect(await slow.result, isNull);
    await flush();
    expect(client.requested, contains('https://art.test/next'));
    client.finish('https://art.test/next');
    expect(await next.result, isNotNull);
    slow.release();
    next.release();
  });
}
