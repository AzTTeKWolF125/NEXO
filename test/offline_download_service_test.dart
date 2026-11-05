import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:path/path.dart' as p;

import 'package:nexo_player/config/device_mode.dart';
import 'package:nexo_player/models/offline_download.dart';
import 'package:nexo_player/services/offline_download_service_io.dart';

void main() {
  late Directory directory;
  late _Server server;
  late OfflineDownloadService service;
  String? manifest;

  setUp(() async {
    directory = await Directory.systemTemp.createTemp('nexo_offline_test_');
    server = await _Server.start();
    manifest = null;
    service = OfflineDownloadService.forTesting(
      directory: directory,
      readManifest: () async => manifest,
      writeManifest: (value) async => manifest = value,
    );
  });
  tearDown(() async {
    await service.clearAll();
    service.dispose();
    await server.close();
    await directory.delete(recursive: true);
  });

  Future<OfflineDownloadItem> start(String id,
          {String account = '', String? path}) =>
      service.startDownload(
          type: 'vod',
          contentId: id,
          title: 'Película $id',
          imageUrl: '',
          sourceUrl: server.url(path ?? '/$id.mp4'),
          accountKey: account);

  test('TV skips the manifest, rejects transfers and preserves legacy files',
      () async {
    final legacy = await start('legacy');
    final file = File(legacy.localPath);
    service.dispose();
    var reads = 0;
    service = OfflineDownloadService.forTesting(
      directory: directory,
      readManifest: () async {
        reads++;
        return manifest;
      },
      writeManifest: (value) async => manifest = value,
    );
    debugDefaultTargetPlatformOverride = TargetPlatform.android;
    DeviceMode.setUiMode(DeviceUiMode.tv);
    addTearDown(() {
      DeviceMode.setUiMode(DeviceUiMode.auto);
      debugDefaultTargetPlatformOverride = null;
    });

    expect(service.isSupported, isFalse);
    await service.load();
    await expectLater(start('new'), throwsA(isA<OfflineDownloadException>()));
    await expectLater(
        service.retry(legacy), throwsA(isA<OfflineDownloadException>()));
    expect(service.playbackUrl(legacy), isNull);
    expect(service.downloads, isEmpty);
    expect(reads, 0);
    expect(server.paths, ['/legacy.mp4']);
    expect(await file.exists(), isTrue);

    // A user-triggered full reset still clears old files on the television.
    await service.clearAll();
    expect(await file.exists(), isFalse);
    expect(server.paths, ['/legacy.mp4']);
  });

  test(
      'FIFO stays stable during interleaved progress and at most two transfers run',
      () async {
    server.hold('/1.mp4');
    server.hold('/2.mp4');
    server.hold('/3.mp4');
    final first = start('1');
    final second = start('2');
    final third = start('3');
    await _until(
        () => server.paths.length == 2 && service.downloads.length == 3);
    expect(server.paths, ['/1.mp4', '/2.mp4']);
    expect(service.downloads.map((e) => e.contentId), ['1', '2', '3']);
    expect(service.downloads.last.isQueued, isTrue);
    server.release('/2.mp4');
    await second;
    await _until(() => server.paths.length == 3);
    expect(service.downloads.map((e) => e.contentId), ['1', '2', '3']);
    server.release('/3.mp4');
    server.release('/1.mp4');
    await Future.wait([first, third]);
    expect(server.maxActive, lessThanOrEqualTo(2));
    expect(service.downloads.map((e) => e.queueOrder), [1, 2, 3]);
    final stored = (jsonDecode(manifest!) as List).cast<Map>();
    expect(stored.map((e) => e['contentId']), ['1', '2', '3']);
    expect(await File(service.downloads.first.localPath).length(), 1024);
  });

  test(
      'duplicates share the real Future even before load completes and issue one GET',
      () async {
    service.dispose();
    final gate = Completer<String?>();
    var reads = 0;
    service = OfflineDownloadService.forTesting(
        directory: directory,
        readManifest: () {
          reads++;
          return gate.future;
        },
        writeManifest: (value) async => manifest = value);
    final loading = service.load();
    expect(identical(loading, service.load()), isTrue);
    final a = start('same');
    final b = start('same');
    expect(identical(a, b), isTrue);
    gate.complete(null);
    final result = await a;
    expect(await b, same(result));
    expect(reads, 1);
    expect(server.paths, ['/same.mp4']);
  });

  test('delete waits for an active client to close and prevents resurrection',
      () async {
    server.hold('/active.mp4');
    final active = start('active');
    final failed =
        expectLater(active, throwsA(isA<OfflineDownloadException>()));
    await _until(() => server.paths.isNotEmpty && service.downloads.isNotEmpty);
    final item = service.downloads.single;
    await service.delete(item).timeout(const Duration(seconds: 4));
    await failed;
    server.release('/active.mp4');
    await Future<void>.delayed(const Duration(milliseconds: 30));
    expect(service.downloads, isEmpty);
    expect(await directory.list(recursive: true).where((e) => e is File).length,
        0);
    expect(jsonDecode(manifest!), isEmpty);
  });

  test('clear cancels active and queued jobs without starting the third GET',
      () async {
    server.hold('/a.mp4');
    server.hold('/b.mp4');
    final jobs = [start('a'), start('b'), start('c')];
    final expectations = jobs
        .map((f) => expectLater(f, throwsA(isA<OfflineDownloadException>())))
        .toList();
    await _until(() => server.paths.length == 2);
    await service.clearAll().timeout(const Duration(seconds: 4));
    await Future.wait(expectations);
    server.releaseAll();
    expect(server.paths, ['/a.mp4', '/b.mp4']);
    expect(service.downloads, isEmpty);
    expect(await directory.list(recursive: true).where((e) => e is File).length,
        0);
  });

  test(
      'clear during preparation completes all waiters without HTTP or stale rows',
      () async {
    service.dispose();
    final gate = Completer<String?>();
    service = OfflineDownloadService.forTesting(
        directory: directory,
        readManifest: () => gate.future,
        writeManifest: (value) async => manifest = value);
    final job = start('preparing');
    final failure = expectLater(job, throwsA(isA<OfflineDownloadException>()));
    final cleared = service.clearAll();
    gate.complete(null);
    await cleared.timeout(const Duration(seconds: 4));
    await failure;
    expect(server.paths, isEmpty);
    expect(service.downloads, isEmpty);
  });

  test(
      'retry retains arrival and creation date and runs ahead of newer waiting jobs',
      () async {
    service.dispose();
    service = OfflineDownloadService.forTesting(
        directory: directory,
        concurrency: 1,
        readManifest: () async => manifest,
        writeManifest: (value) async => manifest = value);
    server.status['/old.mp4'] = 403;
    await expectLater(start('old'), throwsA(isA<OfflineDownloadException>()));
    final old = service.downloads.single;
    server.status.remove('/old.mp4');
    server.hold('/running.mp4');
    final running = start('running');
    await _until(() => server.paths.length == 2);
    final newer = start('newer');
    final retried = service.retry(old);
    await _until(() =>
        service.find('vod', 'old')!.isQueued && service.downloads.length == 3);
    server.release('/running.mp4');
    await Future.wait([running, newer, retried]);
    expect(
        server.paths, ['/old.mp4', '/running.mp4', '/old.mp4', '/newer.mp4']);
    expect(
        service.downloads.map((e) => e.contentId), ['old', 'running', 'newer']);
    expect(service.downloads.first.createdAt, old.createdAt);
    expect(service.downloads.first.queueOrder, old.queueOrder);
  });

  test(
      'same IDs and titles from different accounts have isolated keys and files',
      () async {
    final a = await start('7', account: 'xtream|http://provider-a|user');
    final b = await start('7', account: 'xtream|http://provider-b|user');
    expect(a.key, isNot(b.key));
    expect(a.localPath, isNot(b.localPath));
    expect(service.find('vod', '7', accountKey: a.accountKey), a);
    await service.delete(a);
    expect(await File(b.localPath).exists(), isTrue);
  });

  test(
      'a batch mixing completed lookups and new downloads never strands the queue',
      () async {
    final existing = await start('already');
    final batch =
        await Future.wait([start('already'), start('new-a'), start('new-b')])
            .timeout(const Duration(seconds: 4));
    expect(batch.first.localPath, existing.localPath);
    expect(server.paths, ['/already.mp4', '/new-a.mp4', '/new-b.mp4']);
    expect(service.downloads.every((e) => e.isCompleted), isTrue);
  });

  test(
      'series use account, series and season folders with separate parent artwork',
      () async {
    Future<OfflineDownloadItem> episode(int season) => service.startDownload(
        type: 'episode',
        contentId: '$season',
        title: 'Episodio ${'largo' * 80}',
        imageUrl: 'episode-frame',
        parentImageUrl: 'series-poster',
        sourceUrl: server.url('/e$season.mp4'),
        parentId: '10',
        parentTitle: 'La serie',
        seasonTitle: 'Temporada $season',
        seasonNumber: season,
        episodeNumber: 2,
        accountKey: 'xtream|http://provider|user');
    final a = await episode(1);
    final b = await episode(2);
    expect(p.dirname(a.localPath), isNot(p.dirname(b.localPath)));
    expect(p.basename(p.dirname(a.localPath)), 'Temporada_1');
    expect(p.basename(a.localPath).length, lessThan(85));
    expect(a.imageUrl, 'episode-frame');
    expect(a.parentImageUrl, 'series-poster');
  });

  test('series metadata without parent ID stays in a shared series folder',
      () async {
    Future<OfflineDownloadItem> episode(String id) => service.startDownload(
        type: 'series',
        contentId: id,
        title: 'Episodio $id',
        imageUrl: '',
        sourceUrl: server.url('/series$id.mp4'),
        parentTitle: 'La serie',
        seasonNumber: 1,
        episodeNumber: int.parse(id));
    final a = await episode('1');
    final b = await episode('2');
    expect(p.dirname(a.localPath), p.dirname(b.localPath));
    expect(p.split(a.localPath), contains('series'));
    expect(p.split(a.localPath), isNot(contains('peliculas')));
  });

  test(
      'restore interrupted queue cleans partials, retains FIFO and never auto downloads',
      () async {
    service.dispose();
    final partial = File(p.join(directory.path, 'old.mp4.part'));
    await partial.writeAsBytes([1, 2, 3]);
    final a = _item('a',
        path: p.join(directory.path, 'old.mp4'),
        status: 'downloading',
        order: 1);
    final b = _item('b', status: 'queued', order: 2);
    manifest = jsonEncode([b.toJson(), a.toJson()]);
    var reads = 0;
    service = OfflineDownloadService.forTesting(
        directory: directory,
        readManifest: () async {
          reads++;
          return manifest;
        },
        writeManifest: (value) async => manifest = value);
    await Future.wait([service.load(), service.load()]);
    expect(reads, 1);
    expect(service.downloads.map((e) => e.contentId), ['a', 'b']);
    expect(service.downloads.every((e) => e.isFailed && e.bytesReceived == 0),
        isTrue);
    expect(await partial.exists(), isFalse);
    expect(server.paths, isEmpty);
  });

  test('restore recovers final validated rename without another GET', () async {
    service.dispose();
    final finalFile = File(p.join(directory.path, 'renamed.mp4'));
    await finalFile.writeAsBytes(List.filled(64, 0));
    manifest = jsonEncode([
      _item('renamed', path: finalFile.path, status: 'downloading', order: 1)
          .toJson()
    ]);
    service = OfflineDownloadService.forTesting(
        directory: directory,
        readManifest: () async => manifest,
        writeManifest: (value) async => manifest = value);
    await service.load();
    final item = service.downloads.single;
    expect(item.isCompleted, isTrue);
    expect(item.bytesReceived, 64);
    expect((await start('renamed')).localPath, finalFile.path);
    expect(server.paths, isEmpty);
  });

  test(
      'legacy Xtream metadata migrates to the matching scoped account without redownload',
      () async {
    service.dispose();
    final file = File(p.join(directory.path, 'existing.mp4'));
    await file.writeAsBytes(List.filled(64, 0));
    final source = server.url('/base/movie/User/secret/99.mp4');
    final legacy = _item('99',
        path: file.path, status: 'completed', order: 0, source: source);
    manifest = jsonEncode([legacy.toJson()]);
    service = OfflineDownloadService.forTesting(
        directory: directory,
        readManifest: () async => manifest,
        writeManifest: (value) async => manifest = value);
    await service.load();
    final scope = 'xtream|${server.url('/base')}|user';
    final found = service.find('vod', '99', accountKey: scope);
    expect(found, isNotNull);
    expect(found!.localPath, file.path);
    expect(found.accountKey, isNot(contains('secret')));
    final reused = await start('99',
        account: scope, path: '/base/movie/User/secret/99.mp4');
    expect(reused.localPath, file.path);
    expect(
        service.find('vod', '99', accountKey: 'xtream|http://unrelated|user'),
        isNull);
    expect(server.paths, isEmpty);
  });

  test(
      'rejects empty, truncated, HTML and HLS payloads and leaves no partial files',
      () async {
    server.empty.add('/empty.mp4');
    server.truncated.add('/short.mp4');
    server.bodies['/html.mp4'] =
        utf8.encode('<html><body>denied</body></html>');
    server.bodies['/list.mp4'] = utf8.encode('#EXTM3U\n#EXT-X-VERSION:3\n');
    for (final id in ['empty', 'short', 'html', 'list']) {
      await expectLater(start(id), throwsA(isA<OfflineDownloadException>()));
      expect(service.find('vod', id)!.isFailed, isTrue);
      expect(service.find('vod', id)!.bytesReceived, 0);
    }
    expect(await directory.list(recursive: true).where((e) => e is File).length,
        0);
    expect(server.paths.length, 4);
  });

  test(
      '429 Retry-After holds subsequent requests without retrying the rejected job',
      () async {
    service.dispose();
    service = OfflineDownloadService.forTesting(
        directory: directory,
        concurrency: 1,
        readManifest: () async => manifest,
        writeManifest: (value) async => manifest = value);
    server.status['/busy.mp4'] = 429;
    server.retryAfter = '1';
    final rejected = start('busy');
    final rejection =
        expectLater(rejected, throwsA(isA<OfflineDownloadException>()));
    final next = start('next');
    await rejection;
    await Future<void>.delayed(const Duration(milliseconds: 120));
    expect(server.paths, ['/busy.mp4']);
    await next.timeout(const Duration(seconds: 3));
    expect(server.paths, ['/busy.mp4', '/next.mp4']);
    expect(service.find('vod', 'busy')!.isFailed, isTrue);
  });

  test(
      'a metadata failure after final rename does not degrade or redownload valid video',
      () async {
    service.dispose();
    var rejectCompleted = true;
    service = OfflineDownloadService.forTesting(
        directory: directory,
        readManifest: () async => manifest,
        writeManifest: (value) async {
          if (rejectCompleted &&
              (jsonDecode(value) as List)
                  .any((e) => e['status'] == 'completed')) {
            throw const FileSystemException(
                'Injected metadata storage failure');
          }
          manifest = value;
        });
    final downloaded = await start('valid');
    expect(downloaded.isCompleted, isTrue);
    expect(await File(downloaded.localPath).length(), 1024);
    expect((await start('valid')).localPath, downloaded.localPath);
    expect(server.paths, ['/valid.mp4']);
    expect((jsonDecode(manifest!) as List).single['status'], 'downloading');
    service.dispose();
    rejectCompleted = false;
    service = OfflineDownloadService.forTesting(
        directory: directory,
        readManifest: () async => manifest,
        writeManifest: (value) async => manifest = value);
    await service.load();
    expect(service.downloads.single.isCompleted, isTrue);
    expect((await start('valid')).localPath, downloaded.localPath);
    expect(server.paths, ['/valid.mp4']);
  });

  test(
      'retry of an unowned legacy path writes inside managed root and leaves original alone',
      () async {
    service.dispose();
    final outside =
        await Directory.systemTemp.createTemp('nexo_unowned_test_');
    final original = File(p.join(outside.path, 'legacy.mp4'));
    await original.writeAsBytes([10, 20, 30]);
    try {
      manifest = jsonEncode(
          [_item('foreign', path: original.path, order: 1).toJson()]);
      service = OfflineDownloadService.forTesting(
          directory: directory,
          readManifest: () async => manifest,
          writeManifest: (value) async => manifest = value);
      await service.load();
      final result = await start('foreign');
      expect(p.isWithin(directory.path, result.localPath), isTrue);
      expect(await original.readAsBytes(), [10, 20, 30]);
      expect(await File('${original.path}.part').exists(), isFalse);
    } finally {
      await outside.delete(recursive: true);
    }
  });

  test(
      'a completed zero-byte file is downloaded again instead of falsely reused',
      () async {
    service.dispose();
    final emptyFile = File(p.join(directory.path, 'empty-final.mp4'));
    await emptyFile.writeAsBytes([]);
    manifest = jsonEncode([
      _item('zero', path: emptyFile.path, status: 'completed', order: 1)
          .toJson()
    ]);
    service = OfflineDownloadService.forTesting(
        directory: directory,
        readManifest: () async => manifest,
        writeManifest: (value) async => manifest = value);
    final result = await start('zero');
    expect(result.isCompleted, isTrue);
    expect(await File(result.localPath).length(), 1024);
    expect(server.paths, ['/zero.mp4']);
  });

  test('retry can prepare the directory after a storage error is fixed',
      () async {
    service.dispose();
    final blocker = File(p.join(directory.path, 'blocked-directory'));
    await blocker.writeAsString('blocks directory creation');
    service = OfflineDownloadService.forTesting(
        directory: Directory(blocker.path),
        readManifest: () async => manifest,
        writeManifest: (value) async => manifest = value);
    await expectLater(
        start('storage'), throwsA(isA<OfflineDownloadException>()));
    final failed = service.downloads.single;
    expect(failed.isFailed, isTrue);
    expect(server.paths, isEmpty);
    await blocker.delete();
    await service.retry(failed);
    final retried = service.downloads.single;
    expect(retried.isCompleted, isTrue);
    expect(retried.queueOrder, failed.queueOrder);
    expect(retried.createdAt, failed.createdAt);
    expect(await File(retried.localPath).length(), 1024);
    expect(server.paths, ['/storage.mp4']);
  });

  test('manifest writes are serialized even while transfers complete together',
      () async {
    service.dispose();
    var writes = 0;
    var peakWrites = 0;
    service = OfflineDownloadService.forTesting(
        directory: directory,
        clientFactory: http.Client.new,
        readManifest: () async => manifest,
        writeManifest: (value) async {
          writes++;
          if (writes > peakWrites) peakWrites = writes;
          await Future<void>.delayed(const Duration(milliseconds: 8));
          manifest = value;
          writes--;
        });
    await Future.wait([start('one'), start('two'), start('three')]);
    expect(peakWrites, 1);
    final rows = (jsonDecode(manifest!) as List).cast<Map>();
    expect(rows.every((e) => e['status'] == 'completed'), isTrue);
  });

  test('fragmented large HTTP body stays intact without per-packet persistence',
      () async {
    service.dispose();
    var writes = 0;
    var notifications = 0;
    service = OfflineDownloadService.forTesting(
        directory: directory,
        concurrency: 1,
        clientFactory: () => _FragmentedClient(http.Client()),
        readManifest: () async => manifest,
        writeManifest: (value) async {
          writes++;
          manifest = value;
        })
      ..addListener(() => notifications++);
    final payload = Uint8List(4 * 1024 * 1024 + 17);
    for (var index = 0; index < payload.length; index++) {
      payload[index] = index % 251;
    }
    server.bodies['/large.mp4'] = payload;
    final item = await start('large');
    final digest = await sha256.bind(File(item.localPath).openRead()).first;
    expect(digest, sha256.convert(payload));
    expect(item.totalBytes, payload.length);
    expect(item.bytesReceived, payload.length);
    expect(writes, 3,
        reason: 'Prepare, start and complete; never per fragment.');
    expect(notifications, lessThan(25));
    expect(server.paths, ['/large.mp4']);
    expect(server.maxActive, 1);
  });

  test('cancel fragmented HTTP after 25 percent releases sink and partial file',
      () async {
    service.dispose();
    final quarter = Completer<void>();
    var received = 0;
    final payload = Uint8List(4 * 1024 * 1024)
      ..fillRange(0, 4 * 1024 * 1024, 7);
    service = OfflineDownloadService.forTesting(
        directory: directory,
        concurrency: 1,
        clientFactory: () =>
            _FragmentedClient(http.Client(), onChunk: (length) {
              received += length;
              if (received >= payload.length ~/ 4 && !quarter.isCompleted) {
                quarter.complete();
              }
            }),
        readManifest: () async => manifest,
        writeManifest: (value) async => manifest = value);
    server.bodies['/cancel-large.mp4'] = payload;
    final download = start('cancel-large');
    final rejected =
        expectLater(download, throwsA(isA<OfflineDownloadException>()));
    await quarter.future;
    await service
        .delete(service.downloads.single)
        .timeout(const Duration(seconds: 4));
    await rejected;
    expect(received, lessThan(payload.length));
    expect(service.downloads, isEmpty);
    expect(await directory.list(recursive: true).where((e) => e is File).length,
        0);
    // No unhandled IOSink.done error may escape after the request was canceled.
    await Future<void>.delayed(const Duration(milliseconds: 20));
    expect(jsonDecode(manifest!), isEmpty);
    expect(server.paths, ['/cancel-large.mp4']);
  });

  test('source failure with a pending write buffer cleans up without escaping',
      () async {
    service.dispose();
    service = OfflineDownloadService.forTesting(
        directory: directory,
        clientFactory: _FailingBodyClient.new,
        readManifest: () async => manifest,
        writeManifest: (value) async => manifest = value);
    await expectLater(
        start('failed-body'), throwsA(isA<OfflineDownloadException>()));
    expect(service.downloads.single.isFailed, isTrue);
    expect(service.downloads.single.bytesReceived, 0);
    expect(await directory.list(recursive: true).where((e) => e is File).length,
        0);
    await Future<void>.delayed(const Duration(milliseconds: 20));
  });
}

class _FragmentedClient extends http.BaseClient {
  _FragmentedClient(this.delegate, {this.onChunk});
  final http.Client delegate;
  final void Function(int)? onChunk;
  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) async {
    final response = await delegate.send(request);
    Stream<List<int>> fragments() async* {
      await for (final chunk in response.stream) {
        for (var offset = 0; offset < chunk.length; offset += 1024) {
          final end = (offset + 1024).clamp(0, chunk.length);
          final piece = chunk is Uint8List
              ? Uint8List.sublistView(chunk, offset, end)
              : chunk.sublist(offset, end);
          onChunk?.call(piece.length);
          yield piece;
        }
      }
    }

    return http.StreamedResponse(fragments(), response.statusCode,
        contentLength: response.contentLength, headers: response.headers);
  }

  @override
  void close() => delegate.close();
}

class _FailingBodyClient extends http.BaseClient {
  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) async {
    Stream<List<int>> body() async* {
      yield Uint8List(16384)..fillRange(0, 16384, 7);
      throw const HttpException('Synthetic body interruption');
    }

    return http.StreamedResponse(body(), 200, contentLength: 131072);
  }

  @override
  void close() {}
}

OfflineDownloadItem _item(String id,
    {String path = '',
    String status = 'failed',
    int order = 0,
    String source = 'http://unknown/file.mp4'}) {
  final now = DateTime.utc(2026, 1, 1).add(Duration(seconds: order));
  return OfflineDownloadItem(
      key: 'vod|$id',
      contentId: id,
      type: 'vod',
      title: id,
      imageUrl: '',
      sourceUrl: source,
      localPath: path,
      status: status,
      bytesReceived: 30,
      totalBytes: 90,
      createdAt: now,
      updatedAt: now,
      queueOrder: order);
}

Future<void> _until(bool Function() condition) async {
  final deadline = DateTime.now().add(const Duration(seconds: 4));
  while (!condition()) {
    if (DateTime.now().isAfter(deadline)) fail('Condition timed out');
    await Future<void>.delayed(const Duration(milliseconds: 5));
  }
}

class _Server {
  _Server(this.server) {
    server.listen(_handle);
  }
  static Future<_Server> start() async =>
      _Server(await HttpServer.bind(InternetAddress.loopbackIPv4, 0));
  final HttpServer server;
  final paths = <String>[];
  final holds = <String, Completer<void>>{};
  final status = <String, int>{};
  final bodies = <String, List<int>>{};
  final empty = <String>{};
  final truncated = <String>{};
  String? retryAfter;
  int active = 0;
  int maxActive = 0;
  String url(String path) => 'http://127.0.0.1:${server.port}$path';
  void hold(String path) => holds[path] = Completer<void>();
  void release(String path) {
    final gate = holds[path];
    if (gate != null && !gate.isCompleted) gate.complete();
  }

  void releaseAll() {
    for (final key in holds.keys) {
      release(key);
    }
  }

  Future<void> _handle(HttpRequest request) async {
    final path = request.uri.path;
    paths.add(path);
    active++;
    if (active > maxActive) maxActive = active;
    try {
      expect(request.method, 'GET');
      request.response.statusCode = status[path] ?? 200;
      request.response.headers.contentType = ContentType.binary;
      if (retryAfter != null) {
        request.response.headers.set('retry-after', retryAfter!);
      }
      final bytes = empty.contains(path)
          ? <int>[]
          : bodies[path] ?? List<int>.filled(1024, 0);
      request.response.contentLength =
          bytes.length + (truncated.contains(path) ? 100 : 0);
      if (holds.containsKey(path)) {
        request.response.add(bytes.take(16).toList());
        await request.response.flush();
        await holds[path]!.future;
        request.response.add(bytes.skip(16).toList());
      } else {
        request.response.add(bytes);
      }
      await request.response.close();
    } catch (_) {
      /* Cancellation and deliberately truncated responses are expected. */
    } finally {
      active--;
    }
  }

  Future<void> close() async {
    releaseAll();
    await server.close(force: true);
  }
}
