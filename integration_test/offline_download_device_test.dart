import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:integration_test/integration_test.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import 'package:nexo_player/models/offline_download.dart';
import 'package:nexo_player/services/offline_download_service_io.dart';

const _sizeMiB = int.fromEnvironment('NEXO_OFFLINE_QA_MIB', defaultValue: 64);
const _qaPackage = 'com.nexo.player.offlineqa';
const _blockBytes = 64 * 1024;

/// Isolated entry point: never calls the application's main(), account storage
/// or OfflineDownloadService.instance. Build with suffix .offlineqa only.
void main() {
  final binding = IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  testWidgets('Android offline HTTP, real storage, integrity, cancel and FIFO',
      (tester) async {
    final report = <String, Object?>{
      'schema': 1,
      'phase': 'starting',
      'startedUtc': DateTime.now().toUtc().toIso8601String(),
      'requestedMiB': _sizeMiB,
      'providerRequests': 0,
      'savedAccountStorageAccessed': false,
      'limitations': [
        'In-process loopback measures the client and OS-cached device filesystem, not a provider or Wi-Fi.',
        'Request concurrency is measured; it is not an independent TCP socket census.',
        'Process RSS includes Flutter/native/runtime memory and is not the buffer size.',
        'Synthetic binary payload integrity does not test media decoding.',
      ],
    };
    binding.reportData = {'offline_download_device': report};
    expect(Platform.isAndroid, isTrue,
        reason: 'Run this integration on Android.');
    expect(_sizeMiB, inInclusiveRange(64, 128));
    final package = await PackageInfo.fromPlatform();
    expect(package.packageName, _qaPackage,
        reason:
            'This QA entry point requires its separate .offlineqa package.');
    report['package'] = package.packageName;
    report['version'] = package.version;
    report['versionCode'] = package.buildNumber;
    report['operatingSystemVersion'] = Platform.operatingSystemVersion;

    await tester.pumpWidget(const MaterialApp(
      home: Scaffold(body: Center(child: Text('Offline download QA'))),
    ));
    await tester.pump();
    await tester.runAsync(() async {
      final root = await getTemporaryDirectory();
      final directory =
          await Directory(root.path).createTemp('offline_device_qa_');
      // Only this unique child directory may ever be removed by this test.
      expect(p.isWithin(root.path, directory.path), isTrue);
      addTearDown(() async {
        // Also covers a server-bind/setup failure before the service exists.
        if (p.isWithin(root.path, directory.path) && await directory.exists()) {
          await directory.delete(recursive: true);
        }
      });
      final fixture = await _LocalFixture.start(_sizeMiB * 1024 * 1024);
      final meters = <String, _TransferMeter>{};
      String? manifest;
      var manifestWrites = 0;
      var notifications = 0;
      final service = OfflineDownloadService.forTesting(
        directory: directory,
        concurrency: 1,
        clientFactory: () =>
            _LocalMeasuredClient(http.Client(), fixture, meters),
        readManifest: () async => manifest,
        writeManifest: (value) async {
          manifestWrites++;
          manifest = value;
        },
      )..addListener(() => notifications++);
      final memory = _MemorySampler()..start();
      var cleanupSucceeded = false;
      try {
        final total = fixture.largeBytes;
        final expectedHash =
            (await sha256.bind(_payload(total)).first).toString();
        report['phase'] = 'large_download';
        final completedClock = Stopwatch()..start();
        final movie = await service.startDownload(
          type: 'vod',
          contentId: 'qa-movie',
          title: 'QA local movie',
          imageUrl: '',
          sourceUrl: fixture.url('/large.mp4'),
          accountKey: 'offline-qa-account',
        );
        completedClock.stop();
        expect(movie.isCompleted, isTrue);
        expect(movie.bytesReceived, total);
        expect(await File(movie.localPath).length(), total);
        final verifyClock = Stopwatch()..start();
        final actualHash =
            (await sha256.bind(File(movie.localPath).openRead()).first)
                .toString();
        verifyClock.stop();
        expect(actualHash, expectedHash);
        final large = meters['/large.mp4']!;
        expect(large.boundaries.length, 5);
        expect(large.received, total);
        expect(fixture.requests.where((e) => e == '/large.mp4').length, 1);
        report['largeDownload'] = {
          ...large.toJson(),
          'completionElapsedMs': completedClock.elapsedMicroseconds / 1000,
          'completionMiBPerSecond':
              total / 1048576 / (completedClock.elapsedMicroseconds / 1e6),
          'sha256Matches': true,
          'sha256': actualHash,
          'verificationElapsedMs': verifyClock.elapsedMicroseconds / 1000,
          'finalFileBytes': total,
        };
        _phase(report, 'large_download_verified');

        report['phase'] = 'cancel_after_20_percent';
        final canceled = service.startDownload(
          type: 'vod',
          contentId: 'qa-cancel',
          title: 'QA canceled movie',
          imageUrl: '',
          sourceUrl: fixture.url('/cancel.mp4'),
          accountKey: 'offline-qa-account',
        );
        // Attach immediately so cancellation cannot surface as an unhandled future.
        final canceledResult =
            expectLater(canceled, throwsA(isA<OfflineDownloadException>()));
        await _until(
            () => (meters['/cancel.mp4']?.received ?? 0) >= total ~/ 4);
        final receivedAtCancel = meters['/cancel.mp4']!.received;
        expect(receivedAtCancel, greaterThan(total ~/ 5));
        final cancelClock = Stopwatch()..start();
        await service.delete(service.find('vod', 'qa-cancel',
            accountKey: 'offline-qa-account')!);
        cancelClock.stop();
        await canceledResult;
        await _until(() => fixture.activeRequests == 0);
        expect(
            service.find('vod', 'qa-cancel', accountKey: 'offline-qa-account'),
            isNull);
        final partialCount = await directory
            .list(recursive: true)
            .where((entry) => entry is File && entry.path.endsWith('.part'))
            .length;
        expect(partialCount, 0);
        expect(await File(movie.localPath).length(), total);
        report['cancellation'] = {
          'bytesBeforeCancel': receivedAtCancel,
          'percentBeforeCancel': 100 * receivedAtCancel / total,
          'cleanupElapsedMs': cancelClock.elapsedMicroseconds / 1000,
          'fixtureRequestClosed': true,
          'partialFilesRemaining': partialCount,
          'completedMoviePreserved': true,
        };
        _phase(report, 'cancellation_verified');

        report['phase'] = 'fifo_series_seasons';
        fixture.hold('/episode1.mp4');
        Future<OfflineDownloadItem> episode(int number, int season) =>
            service.startDownload(
              type: 'series',
              contentId: 'qa-episode-$number',
              title: 'QA episode $number',
              imageUrl: '',
              sourceUrl: fixture.url('/episode$number.mp4'),
              accountKey: 'offline-qa-account',
              parentId: 'qa-series',
              parentTitle: 'QA series',
              seasonNumber: season,
              seasonTitle: 'Temporada $season',
              episodeNumber: number,
            );
        final first = episode(1, 2);
        final second = episode(2, 2);
        final third = episode(3, 3);
        await _until(() =>
            fixture.requests.contains('/episode1.mp4') &&
            service.downloads.where((item) => item.type == 'series').length ==
                3);
        expect(fixture.requests.where((path) => path.startsWith('/episode')),
            ['/episode1.mp4']);
        expect(
            service.downloads
                .where((item) => item.type == 'series')
                .map((item) => item.contentId),
            ['qa-episode-1', 'qa-episode-2', 'qa-episode-3']);
        fixture.release('/episode1.mp4');
        final episodes = await Future.wait([first, second, third]);
        expect(fixture.requests.where((path) => path.startsWith('/episode')),
            ['/episode1.mp4', '/episode2.mp4', '/episode3.mp4']);
        expect(
            p.dirname(episodes[0].localPath), p.dirname(episodes[1].localPath));
        expect(p.dirname(episodes[1].localPath),
            isNot(p.dirname(episodes[2].localPath)));
        expect(p.basename(p.dirname(episodes[0].localPath)), 'Temporada_2');
        expect(p.basename(p.dirname(episodes[2].localPath)), 'Temporada_3');
        final orders = episodes.map((item) => item.queueOrder).toList();
        expect(orders[0] < orders[1] && orders[1] < orders[2], isTrue);
        final smallHash =
            await sha256.bind(_payload(_LocalFixture.episodeBytes)).first;
        for (final item in episodes) {
          expect(item.isCompleted, isTrue);
          expect(await sha256.bind(File(item.localPath).openRead()).first,
              smallHash);
        }
        final stored = (jsonDecode(manifest!) as List).cast<Map>();
        expect(stored.map((row) => row['contentId']),
            ['qa-movie', 'qa-episode-1', 'qa-episode-2', 'qa-episode-3']);
        expect(stored.every((row) => row['status'] == 'completed'), isTrue);
        expect(fixture.maxActiveRequests, 1);
        report['fifoAndGrouping'] = {
          'episodeRequestsInOrder': true,
          'sameSeriesSeasonSharesFolder': true,
          'differentSeasonHasSeparateFolder': true,
          'allEpisodeSha256Match': true,
          'persistedArrivalOrderPreserved': true,
          'episodeQueueOrders': orders,
          'maxConcurrentRequests': fixture.maxActiveRequests,
          'requestCount': fixture.requests.length,
        };
        report['manifestWritesBeforeCleanup'] = manifestWrites;
        report['notificationsBeforeCleanup'] = notifications;
        report['memory'] = memory.toJson();
        report['testStatus'] = 'passed';
        _phase(report, 'checks_verified');
      } finally {
        memory.stop();
        report['memory'] = memory.toJson();
        fixture.releaseAll();
        try {
          await service.clearAll();
          expect(service.downloads, isEmpty);
          expect(
              await directory
                  .list(recursive: true)
                  .where((entry) => entry is File)
                  .length,
              0);
          cleanupSucceeded = true;
        } finally {
          service.dispose();
          await fixture.close();
          if (p.isWithin(root.path, directory.path) &&
              await directory.exists()) {
            await directory.delete(recursive: true);
          }
          report['cleanupSucceeded'] = cleanupSucceeded;
          report['finishedUtc'] = DateTime.now().toUtc().toIso8601String();
          report['phase'] = cleanupSucceeded && report['testStatus'] == 'passed'
              ? 'complete'
              : 'failed';
          binding.reportData = {'offline_download_device': report};
          _phase(report, report['phase']! as String);
        }
      }
    });
  }, timeout: const Timeout(Duration(minutes: 20)));
}

void _phase(Map<String, Object?> report, String phase) {
  // Only neutral phase labels; no source URL, path or account is logged.
  report['phase'] = phase;
  stdout.writeln('NEXO_OFFLINE_QA ${jsonEncode({
        'phase': phase,
        'utc': DateTime.now().toUtc().toIso8601String()
      })}');
}

Stream<List<int>> _payload(int bytes) async* {
  final block = Uint8List(_blockBytes);
  for (var index = 0; index < block.length; index++) {
    block[index] = index % 251;
  }
  for (var offset = 0; offset < bytes; offset += block.length) {
    yield bytes - offset >= block.length
        ? block
        : Uint8List.sublistView(block, 0, bytes - offset);
  }
}

class _LocalFixture {
  _LocalFixture(this.server, this.largeBytes) {
    server.listen(_handle);
  }
  static const episodeBytes = _blockBytes + 17;
  static Future<_LocalFixture> start(int bytes) async => _LocalFixture(
      await HttpServer.bind(InternetAddress.loopbackIPv4, 0), bytes);
  final HttpServer server;
  final int largeBytes;
  final requests = <String>[];
  final _holds = <String, Completer<void>>{};
  int activeRequests = 0;
  int maxActiveRequests = 0;
  String url(String path) => 'http://127.0.0.1:${server.port}$path';
  bool accepts(Uri uri) =>
      uri.scheme == 'http' &&
      uri.host == '127.0.0.1' &&
      uri.port == server.port;
  void hold(String path) {
    _holds[path] = Completer<void>();
  }

  void release(String path) {
    final gate = _holds[path];
    if (gate != null && !gate.isCompleted) {
      gate.complete();
    }
  }

  void releaseAll() {
    for (final path in _holds.keys) {
      release(path);
    }
  }

  Future<void> _handle(HttpRequest request) async {
    request.response.done.ignore();
    final path = request.uri.path;
    requests.add(path);
    activeRequests++;
    if (activeRequests > maxActiveRequests) {
      maxActiveRequests = activeRequests;
    }
    try {
      if (request.method != 'GET' ||
          !{
            '/large.mp4',
            '/cancel.mp4',
            '/episode1.mp4',
            '/episode2.mp4',
            '/episode3.mp4'
          }.contains(path)) {
        request.response.statusCode = HttpStatus.notFound;
        await request.response.close();
        return;
      }
      final total = path.startsWith('/episode') ? episodeBytes : largeBytes;
      request.response.headers.contentType = ContentType.binary;
      request.response.contentLength = total;
      var sent = 0;
      await for (final block in _payload(total)) {
        request.response.add(block);
        await request.response.flush();
        sent += block.length;
        final hold = _holds[path];
        if (hold != null && !hold.isCompleted) {
          await hold.future;
        }
        if (path == '/cancel.mp4' && sent > total ~/ 5) {
          await Future<void>.delayed(const Duration(milliseconds: 1));
        }
      }
      await request.response.close();
    } catch (_) {
      /* Client cancellation is expected in this fixture. */
    } finally {
      activeRequests--;
    }
  }

  Future<void> close() async {
    releaseAll();
    await server.close(force: true);
  }
}

class _LocalMeasuredClient extends http.BaseClient {
  _LocalMeasuredClient(this.delegate, this.fixture, this.meters);
  final http.Client delegate;
  final _LocalFixture fixture;
  final Map<String, _TransferMeter> meters;
  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) async {
    if (!fixture.accepts(request.url)) {
      throw StateError('QA only permits its loopback server.');
    }
    request.followRedirects = false;
    final requestClock = Stopwatch()..start();
    final response = await delegate.send(request);
    final meter = _TransferMeter(
        response.contentLength ?? 0, requestClock.elapsedMicroseconds);
    meters[request.url.path] = meter;
    meter.watch.start();
    return http.StreamedResponse(response.stream.map((chunk) {
      meter.add(chunk.length);
      return chunk;
    }), response.statusCode,
        headers: response.headers, contentLength: response.contentLength);
  }

  @override
  void close() => delegate.close();
}

class _TransferMeter {
  _TransferMeter(this.total, this.headersElapsedUs);
  final int total;
  final int headersElapsedUs;
  final watch = Stopwatch();
  final boundaries = <Map<String, num>>[];
  int received = 0;
  int chunks = 0;
  int minChunk = 1 << 30;
  int maxChunk = 0;
  void add(int bytes) {
    received += bytes;
    chunks++;
    if (bytes < minChunk) {
      minChunk = bytes;
    }
    if (bytes > maxChunk) {
      maxChunk = bytes;
    }
    if (total <= 0) {
      return;
    }
    while (boundaries.length < 5 &&
        received >= total * (boundaries.length + 1) ~/ 5) {
      final previousUs = boundaries.isEmpty ? 0 : boundaries.last['elapsedUs']!;
      final previousBytes =
          boundaries.isEmpty ? 0 : boundaries.last['receivedBytes']!;
      final now = watch.elapsedMicroseconds;
      boundaries.add({
        'percent': (boundaries.length + 1) * 20,
        'receivedBytes': received,
        'elapsedUs': now,
        'intervalMiBPerSecond': now == previousUs
            ? 0
            : (received - previousBytes) / 1048576 / ((now - previousUs) / 1e6)
      });
    }
  }

  Map<String, Object?> toJson() => {
        'bytes': received,
        'expectedBytes': total,
        'headersElapsedMs': headersElapsedUs / 1000,
        'chunks': chunks,
        'minChunkBytes': chunks > 0 ? minChunk : 0,
        'maxChunkBytes': maxChunk,
        'meanChunkBytes': chunks > 0 ? received / chunks : 0,
        'intervals': boundaries
      };
}

class _MemorySampler {
  Timer? _timer;
  int samples = 0;
  int initialRss = 0;
  int peakRss = 0;
  int lastRss = 0;
  void start() {
    _sample();
    _timer =
        Timer.periodic(const Duration(milliseconds: 250), (_) => _sample());
  }

  void _sample() {
    final rss = ProcessInfo.currentRss;
    if (samples == 0) {
      initialRss = rss;
    }
    samples++;
    lastRss = rss;
    if (rss > peakRss) {
      peakRss = rss;
    }
  }

  void stop() {
    _timer?.cancel();
    _sample();
  }

  Map<String, Object?> toJson() => {
        'initialRssBytes': initialRss,
        'peakRssBytes': peakRss,
        'lastRssBytes': lastRss,
        'samples': samples,
        'sourcePayloadBufferBytes': _blockBytes,
        'serviceSmallWriteBufferBytesPerJob': 256 * 1024,
        'sampleIntervalMs': 250
      };
}

Future<void> _until(bool Function() ready) async {
  final clock = Stopwatch()..start();
  while (!ready()) {
    if (clock.elapsed > const Duration(minutes: 2)) {
      fail('Local fixture condition timed out.');
    }
    await Future<void>.delayed(const Duration(milliseconds: 5));
  }
}
