import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;

import 'package:nexo_player/services/offline_download_service_io.dart';

/// Opt-in host benchmark of the actual service, never a provider URL.
/// The HTTP body is synthetic binary data, not a playable media fixture.
void main() {
  final enabled = Platform.environment['NEXO_OFFLINE_BENCHMARK'] == '1';
  test('large loopback download measures five intervals and cancellation',
      () async {
    final sizeMiB = int.tryParse(
            Platform.environment['NEXO_OFFLINE_BENCHMARK_MIB'] ?? '') ??
        256;
    final total = sizeMiB.clamp(32, 1024) * 1024 * 1024;
    final directory =
        await Directory.systemTemp.createTemp('nexo_throughput_');
    final throttle =
        Platform.environment['NEXO_OFFLINE_BENCHMARK_THROTTLE'] == '1';
    final split = int.tryParse(
            Platform.environment['NEXO_OFFLINE_BENCHMARK_SPLIT'] ?? '') ??
        0;
    final server = await _Fixture.start(total, throttle: throttle);
    final wire = _WireMeasurement(total);
    var manifestWrites = 0;
    var notifications = 0;
    final service = OfflineDownloadService.forTesting(
      directory: directory,
      concurrency: 1,
      clientFactory: () => _MeasuredClient(http.Client(), wire, split),
      readManifest: () async => null,
      writeManifest: (_) async => manifestWrites++,
    )..addListener(() => notifications++);
    try {
      final watch = Stopwatch()..start();
      final item = await service.startDownload(
        type: 'vod',
        contentId: 'large',
        title: 'Local fixture',
        imageUrl: '',
        sourceUrl: server.url('/large.mp4'),
      );
      watch.stop();
      expect(item.isCompleted, isTrue);
      expect(item.bytesReceived, total);
      expect(await File(item.localPath).length(), total);
      final actualHash =
          await sha256.bind(File(item.localPath).openRead()).first;
      final expectedHash = await sha256.bind(_body(total)).first;
      expect(actualHash, expectedHash);
      expect(server.requests, 1);
      expect(server.maxActive, 1);
      expect(wire.boundaries.length, 5);
      expect(wire.received, total);

      // Cancel a second actual HTTP transfer only after it passed 20%.
      wire.reset();
      final canceled = service.startDownload(
        type: 'vod',
        contentId: 'cancel',
        title: 'Cancel fixture',
        imageUrl: '',
        sourceUrl: server.url('/cancel.mp4'),
      );
      final rejection = expectLater(canceled, throwsA(anything));
      await _until(() => wire.received >= total ~/ 4);
      final cancelAt = wire.received;
      final cancelWatch = Stopwatch()..start();
      await service.delete(service.find('vod', 'cancel')!);
      cancelWatch.stop();
      await rejection;
      await _until(() => server.active == 0);
      expect(service.find('vod', 'cancel'), isNull);
      expect(
          await directory
              .list(recursive: true)
              .where((e) => e is File && e.path.endsWith('.part'))
              .length,
          0);
      expect(await File(item.localPath).length(), total);

      final result = <String, Object?>{
        'schema': 1,
        'label':
            Platform.environment['NEXO_OFFLINE_BENCHMARK_LABEL'] ?? 'current',
        'utc': DateTime.now().toUtc().toIso8601String(),
        'environment': 'Flutter host test / Windows loopback / temporary disk',
        'bytes': total,
        'clientFragmentBytes': split,
        'sourceDelayAfter20PercentMsPer64KiB': throttle ? 2 : 0,
        'requestCount': server.requests,
        'maxActiveTransfers': server.maxActive,
        'completed': wire.completedSnapshot,
        'completionElapsedMs': watch.elapsedMicroseconds / 1000,
        'completionMiBPerSecond':
            total / 1048576 / (watch.elapsedMicroseconds / 1e6),
        'manifestWritesBeforeCleanup': manifestWrites,
        'notificationsBeforeCleanup': notifications,
        'sha256Matches': true,
        'cancelAfterBytes': cancelAt,
        'cancelCleanupMs': cancelWatch.elapsedMicroseconds / 1000,
        'partialFilesAfterCancel': 0,
        'limitations': [
          'Receive measurements run before each disk-backed sink write; completion includes disk drain.',
          'Local filesystem OS cache is not durable flash throughput or Android TV performance.',
          'No real provider, throttling policy, Wi-Fi, disk pressure or server limit is measured.',
        ],
      };
      final output = Platform.environment['NEXO_OFFLINE_BENCHMARK_OUTPUT'];
      if (output != null && output.isNotEmpty) {
        final file = File(output);
        await file.parent.create(recursive: true);
        await file
            .writeAsString(const JsonEncoder.withIndent('  ').convert(result));
      }
      // This record contains only aggregate bytes/times, never account data.
      stdout.writeln('OFFLINE_BENCHMARK ${jsonEncode(result)}');
    } finally {
      await service.clearAll();
      service.dispose();
      await server.close();
      await directory.delete(recursive: true);
    }
  }, skip: !enabled, timeout: const Timeout(Duration(minutes: 3)));
}

class _MeasuredClient extends http.BaseClient {
  _MeasuredClient(this.delegate, this.measurement, this.split);
  final http.Client delegate;
  final _WireMeasurement measurement;
  final int split;
  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) async {
    final response = await delegate.send(request);
    measurement.watch.start();
    Stream<List<int>> measured() async* {
      await for (final chunk in response.stream) {
        if (split <= 0) {
          measurement.add(chunk.length);
          yield chunk;
        } else {
          for (var offset = 0; offset < chunk.length; offset += split) {
            final end = (offset + split).clamp(0, chunk.length);
            final part = chunk is Uint8List
                ? Uint8List.sublistView(chunk, offset, end)
                : chunk.sublist(offset, end);
            measurement.add(part.length);
            yield part;
          }
        }
      }
    }

    return http.StreamedResponse(measured(), response.statusCode,
        contentLength: response.contentLength,
        headers: response.headers,
        request: response.request,
        isRedirect: response.isRedirect,
        persistentConnection: response.persistentConnection,
        reasonPhrase: response.reasonPhrase);
  }

  @override
  void close() => delegate.close();
}

class _WireMeasurement {
  _WireMeasurement(this.total);
  final int total;
  final watch = Stopwatch();
  int received = 0;
  int chunks = 0;
  int minChunk = 1 << 30;
  int maxChunk = 0;
  final boundaries = <Map<String, num>>[];
  Map<String, Object?>? completedSnapshot;
  void add(int bytes) {
    received += bytes;
    chunks++;
    if (bytes < minChunk) minChunk = bytes;
    if (bytes > maxChunk) maxChunk = bytes;
    while (boundaries.length < 5 &&
        received >= total * (boundaries.length + 1) ~/ 5) {
      final previousUs = boundaries.isEmpty ? 0 : boundaries.last['elapsedUs']!;
      final now = watch.elapsedMicroseconds;
      boundaries.add({
        'percent': (boundaries.length + 1) * 20,
        'elapsedUs': now,
        'intervalMiBPerSecond':
            (total / 5 / 1048576) / ((now - previousUs) / 1e6)
      });
    }
    if (received == total) {
      completedSnapshot = {
        'chunks': chunks,
        'minChunkBytes': minChunk,
        'maxChunkBytes': maxChunk,
        'meanChunkBytes': total / chunks,
        'receiveElapsedMs': watch.elapsedMicroseconds / 1000,
        'intervals': List<Map<String, num>>.of(boundaries)
      };
    }
  }

  void reset() {
    received = 0;
    chunks = 0;
    minChunk = 1 << 30;
    maxChunk = 0;
    boundaries.clear();
    watch
      ..stop()
      ..reset();
  }
}

Stream<List<int>> _body(int size) async* {
  final chunk = Uint8List.fromList(List.generate(64 * 1024, (i) => i % 251));
  for (var sent = 0; sent < size; sent += chunk.length) {
    yield size - sent >= chunk.length
        ? chunk
        : Uint8List.sublistView(chunk, 0, size - sent);
  }
}

class _Fixture {
  _Fixture(this.server, this.total, this.throttle) {
    server.listen(_handle);
  }
  static Future<_Fixture> start(int total, {bool throttle = false}) async =>
      _Fixture(await HttpServer.bind(InternetAddress.loopbackIPv4, 0), total,
          throttle);
  final HttpServer server;
  final int total;
  final bool throttle;
  int active = 0;
  int maxActive = 0;
  int requests = 0;
  String url(String path) => 'http://127.0.0.1:${server.port}$path';
  Future<void> _handle(HttpRequest request) async {
    requests++;
    active++;
    if (active > maxActive) maxActive = active;
    try {
      request.response.headers.contentType = ContentType.binary;
      request.response.contentLength = total;
      var sent = 0;
      await for (final chunk in _body(total)) {
        request.response.add(chunk);
        await request.response.flush();
        sent += chunk.length;
        if (throttle && request.uri.path == '/large.mp4' && sent > total ~/ 5) {
          await Future<void>.delayed(const Duration(milliseconds: 2));
        }
        if (request.uri.path == '/cancel.mp4' && sent > total ~/ 5) {
          await Future<void>.delayed(const Duration(milliseconds: 1));
        }
      }
      await request.response.close();
    } catch (_) {/* Closing the canceled transfer is expected. */} finally {
      active--;
    }
  }

  Future<void> close() => server.close(force: true);
}

Future<void> _until(bool Function() ready) async {
  final until = DateTime.now().add(const Duration(seconds: 10));
  while (!ready()) {
    if (DateTime.now().isAfter(until)) {
      fail('Local fixture condition timed out');
    }
    await Future<void>.delayed(const Duration(milliseconds: 2));
  }
}
