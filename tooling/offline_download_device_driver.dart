import 'dart:convert';
import 'dart:io';

import 'package:integration_test/integration_test_driver.dart';

Future<void> main() => integrationDriver(
      timeout: const Duration(minutes: 25),
      writeResponseOnFailure: true,
      responseDataCallback: (data) async {
        final directory = Directory(
            Platform.environment['NEXO_OFFLINE_QA_OUTPUT'] ??
                '.logs/offline_device_qa');
        await directory.create(recursive: true);
        final stamp =
            DateTime.now().toUtc().toIso8601String().replaceAll(':', '-');
        // Persist only this fixture's aggregate report, not framework failure
        // strings or data from another integration entry point.
        final report = data?['offline_download_device'];
        final file =
            File('${directory.path}/offline_download_device_$stamp.json');
        await file.writeAsString(const JsonEncoder.withIndent('  ').convert(
            report is Map
                ? report
                : {'schema': 1, 'fixtureReportMissing': true}));
        stdout.writeln('OFFLINE_DEVICE_REPORT ${file.path}');
        if (report is! Map ||
            report['package'] != 'com.nexo.player.offlineqa' ||
            report['phase'] != 'complete' ||
            report['testStatus'] != 'passed' ||
            report['cleanupSucceeded'] != true) {
          throw StateError('The isolated offline QA fixture did not complete.');
        }
        final large = report['largeDownload'];
        final cancel = report['cancellation'];
        final fifo = report['fifoAndGrouping'];
        if (large is! Map ||
            large['sha256Matches'] != true ||
            large['intervals'] is! List ||
            (large['intervals'] as List).length != 5 ||
            cancel is! Map ||
            cancel['partialFilesRemaining'] != 0 ||
            fifo is! Map ||
            fifo['maxConcurrentRequests'] != 1) {
          throw StateError(
              'Required offline integrity/interval/cancel metrics are missing.');
        }
      },
    );
