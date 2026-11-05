import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:media_kit/media_kit.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:nexo_player/services/player_manager.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  test('verify real local MediaKit HTTP status behavior', () async {
    SharedPreferences.setMockInitialValues({});
    MediaKit.ensureInitialized(
      libmpv: '${Directory.current.path}/build/windows/x64/libmpv/libmpv-2.dll',
    );
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    final requests = <Map<String, Object?>>[];
    final serverSub = server.listen((request) async {
      final status = request.uri.path.startsWith('/http/')
          ? int.parse(request.uri.pathSegments.last.split('.').first)
          : HttpStatus.ok;
      requests.add({'path': request.uri.path, 'status': status});
      request.response.statusCode = status;
      if (status == 401) {
        request.response.headers
            .set(HttpHeaders.wwwAuthenticateHeader, 'Basic realm="nexo-qa"');
      }
      request.response.headers.set(HttpHeaders.connectionHeader, 'close');
      if (status == HttpStatus.ok) {
        final wave = _silence();
        request.response.headers.set(HttpHeaders.acceptRangesHeader, 'bytes');
        request.response.headers.contentType = ContentType('audio', 'wav');
        final range = request.headers.value(HttpHeaders.rangeHeader);
        final start = range == null
            ? 0
            : int.parse(RegExp(r'bytes=(\d+)-').firstMatch(range)!.group(1)!);
        if (range != null) {
          request.response.statusCode = HttpStatus.partialContent;
          request.response.headers.set(HttpHeaders.contentRangeHeader,
              'bytes $start-${wave.length - 1}/${wave.length}');
        }
        request.response.contentLength = wave.length - start;
        request.response.add(wave.sublist(start));
      } else {
        request.response.contentLength = 0;
      }
      await request.response.close();
    });
    final manager = PlayerManager.instance;
    final observations = <Map<String, Object?>>[];
    try {
      await manager.ensureInitialized(
        isAndroidRuntime: false,
        isFireOs: false,
        isAndroidTvLike: false,
        isLinuxRuntime: false,
        isLive: true,
      );
      await manager.player.setVolume(0);
      for (final path in [
        '/http/401.ts',
        '/http/403.ts',
        '/http/410.ts',
        '/movies/401.mp4'
      ]) {
        final logs = <String>[];
        final errors = <String?>[];
        final logSub = manager.player.stream.log.listen((entry) {
          if (entry.level == 'error' || entry.level == 'warn') {
            logs.add('${entry.prefix}: ${entry.text}');
          }
        });
        final errorSub = manager.errorStream.listen(errors.add);
        final before = requests.length;
        final opened = await manager.openCandidates(
          ['http://127.0.0.1:${server.port}$path'],
          isLive: true,
        ).timeout(const Duration(seconds: 20));
        await Future<void>.delayed(const Duration(milliseconds: 1400));
        final expectedStatus =
            int.tryParse(path.split('/').last.split('.').first);
        if (path.startsWith('/http/')) {
          expect(opened, isNull);
          expect(manager.engineState.reasonCode, 'http_$expectedStatus');
          // libav may perform the HTTP Basic challenge handshake twice;
          // this is bounded inside one load, not another app open/retry.
          expect(requests.skip(before).length,
              lessThanOrEqualTo(expectedStatus == 401 ? 2 : 1));
        } else {
          expect(opened, isNotNull);
          expect(manager.engineState.reasonCode, isNull);
          expect(manager.currentPosition.inMilliseconds, greaterThan(300));
        }
        observations.add({
          'path': path,
          'openReportedSuccess': opened != null,
          'managerReason': manager.engineState.reasonCode,
          'requests': requests.skip(before).toList(),
          'errorCount': errors.length,
          'errorMessages': errors,
          'mpvErrors': logs.take(20).toList(),
          'positionMs': manager.currentPosition.inMilliseconds,
        });
        await manager.stop();
        await logSub.cancel();
        await errorSub.cancel();
      }
      final target =
          File('.logs/resume_kill_latency_20261028/windows_http_fixed.json');
      await target.parent.create(recursive: true);
      await target.writeAsString(const JsonEncoder.withIndent('  ').convert({
        'utc': DateTime.now().toUtc().toIso8601String(),
        'scope': 'actual_libmpv_loopback_HTTP_no_external_server_no_UI',
        'cases': observations,
      }));
      expect(requests.where((e) => e['status'] == 401), isNotEmpty);
      expect(requests.where((e) => e['status'] == 403), isNotEmpty);
      expect(requests.where((e) => e['status'] == 410), isNotEmpty);
      expect(requests.where((e) => e['status'] == 200), isNotEmpty);
    } finally {
      await manager.dispose();
      await serverSub.cancel();
      await server.close(force: true);
    }
  },
      timeout: const Timeout(Duration(minutes: 2)),
      skip: !Platform.isWindows ||
          Platform.environment['NEXO_RUN_LOCAL_MPV_HTTP_TEST'] != '1');
}

Uint8List _silence() {
  const samples = 16000;
  final bytes = Uint8List(44 + samples * 2);
  final data = ByteData.sublistView(bytes);
  void tag(int offset, String value) =>
      bytes.setRange(offset, offset + value.length, value.codeUnits);
  tag(0, 'RIFF');
  data.setUint32(4, bytes.length - 8, Endian.little);
  tag(8, 'WAVE');
  tag(12, 'fmt ');
  data.setUint32(16, 16, Endian.little);
  data.setUint16(20, 1, Endian.little);
  data.setUint16(22, 1, Endian.little);
  data.setUint32(24, 8000, Endian.little);
  data.setUint32(28, 16000, Endian.little);
  data.setUint16(32, 2, Endian.little);
  data.setUint16(34, 16, Endian.little);
  tag(36, 'data');
  data.setUint32(40, samples * 2, Endian.little);
  return bytes;
}
