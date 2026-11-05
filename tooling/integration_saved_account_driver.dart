import 'dart:convert';
import 'dart:io';

import 'package:integration_test/integration_test_driver.dart';

Future<void> main() => integrationDriver(
      timeout: const Duration(hours: 3),
      responseDataCallback: (data) async {
        final report = data?['real_device_stress'];
        final directory = Directory(Platform.environment['NEXO_INTEGRATION_OUTPUT'] ??
            '.logs/saved_device_integration');
        await directory.create(recursive: true);
        final stamp = DateTime.now().toUtc().toIso8601String().replaceAll(':', '-');
        final file = File('${directory.path}/real_device_stress_$stamp.json');
        await file.writeAsString(const JsonEncoder.withIndent('  ').convert(
            _safeReport(report is Map ? report : {'reportMissing': true})));
        stdout.writeln('NEXO_QA_REPORT ${file.path}');
        if (report is! Map || report['status'] != 'passed' ||
            report['package'] != 'com.nexo.player.dev' ||
            report['endedWithoutPlayback'] != true || report['cleanupFailed'] == true) {
          throw StateError('El recorrido real no completó todas las fases y el cierre.');
        }
        final requested = report['requested'];
        if (requested is! Map || report['channelChangesCompleted'] != requested['channelChanges'] ||
            report['sectionCyclesCompleted'] != requested['sectionCycles'] ||
            report['continueWatchingPassed'] != true) {
          throw StateError('Faltan métricas reales de zapping/navegación/Continuar viendo.');
        }
        for (final phase in ['live', 'vod', 'series', 'pause']) {
          final minutes = requested['${phase}Minutes'];
          final seconds = report['${phase}ObservedSeconds'];
          if (minutes is! num || (minutes > 0 &&
              (seconds is! num || seconds < minutes * 60 - 1))) {
            throw StateError('No se observó la duración configurada de$phase.');
          }
        }
        if ((requested['pauseMinutes'] as num) > 0 && report['pausePassed'] != true) {
          throw StateError('No se verificó posición y pistas tras la pausa.');
        }
      },
      writeResponseOnFailure: true,
    );

Object? _safeReport(Object? value) {
  if (value is Map) {
    const forbidden = {'url', 'urls', 'streamurl', 'streamurls', 'baseurl',
      'username', 'password', 'accountkey', 'authorization', 'token'};
    return {for (final entry in value.entries)
      if (!forbidden.contains('${entry.key}'.toLowerCase()))
        '${entry.key}': _safeReport(entry.value)};
  }
  if (value is Iterable) return value.map(_safeReport).toList();
  if (value is String) {
    return value.replaceAll(RegExp(r'https?://[^\s<>"\x27]+', caseSensitive: false), '[URL REDACTED]');
  }
  return value;
}
