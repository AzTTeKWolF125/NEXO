// Local UI fixture only: no HTTP, customer data, source changes or real artwork.
import 'dart:io';
import 'dart:ui' as ui;

import 'package:nexo_player/config/device_mode.dart';
import 'package:nexo_player/models/offline_download.dart';
import 'package:nexo_player/screens/offline_downloads_screen.dart';
import 'package:nexo_player/services/offline_download_service.dart';
import 'package:nexo_player/state/app_state.dart';
import 'package:nexo_player/theme/app_theme.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _PreviewDownloads extends ChangeNotifier
    implements OfflineDownloadService {
  @override
  final List<OfflineDownloadItem> downloads;
  _PreviewDownloads(this.downloads);
  @override
  bool get isSupported => true;
  @override
  Future<void> load() async {}
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

OfflineDownloadItem _item(String id, int order, String title,
        {String? series,
        int season = 1,
        int received = 0,
        String status = 'queued'}) =>
    OfflineDownloadItem(
        key: id,
        contentId: id,
        type: series == null ? 'vod' : 'series',
        title: title,
        imageUrl: '',
        sourceUrl: '',
        localPath: '',
        parentId: series,
        parentTitle: series,
        seasonNumber: season,
        seasonTitle: 'Temporada $season',
        episodeNumber: 1,
        status: status,
        bytesReceived: received * 1024 * 1024,
        totalBytes: status == 'queued' ? 0 : 100 * 1024 * 1024,
        queueOrder: order,
        createdAt: DateTime.utc(2026, 1, 1, 0, order),
        updatedAt: DateTime.utc(2026, 1, 1, 0, order));

Future<void> _loadFonts(WidgetTester tester) async {
  await tester.runAsync(() async {
    final root = Platform.environment['FLUTTER_ROOT']!;
    final fonts = FontLoader('Roboto');
    for (final weight in ['regular', 'bold']) {
      final bytes = await File(
              '$root/bin/cache/artifacts/material_fonts/roboto-$weight.ttf')
          .readAsBytes();
      fonts.addFont(Future.value(ByteData.sublistView(bytes)));
    }
    await fonts.load();
    final icons = await File(
            '$root/bin/cache/artifacts/material_fonts/materialicons-regular.otf')
        .readAsBytes();
    await (FontLoader('MaterialIcons')
          ..addFont(Future.value(ByteData.sublistView(icons))))
        .load();
  });
}

Future<void> _capture(WidgetTester tester, GlobalKey key, String name) async {
  await tester.runAsync(() async {
    final boundary =
        key.currentContext!.findRenderObject()! as RenderRepaintBoundary;
    final image = await boundary.toImage(pixelRatio: 1);
    final png = await image.toByteData(format: ui.ImageByteFormat.png);
    final directory =
        await Directory('.tmp/offline_preview').create(recursive: true);
    await File('${directory.path}/$name.png')
        .writeAsBytes(png!.buffer.asUint8List());
    image.dispose();
  });
}

void main() {
  testWidgets('capture mobile download sections and two-season folder',
      (tester) async {
    // Screenshot-only test: isolate preferences instead of loading user data.
    // ignore: invalid_use_of_visible_for_testing_member
    SharedPreferences.setMockInitialValues({});
    DeviceMode.setUiMode(DeviceUiMode.mobile);
    await tester.binding.setSurfaceSize(const Size(390, 844));
    await _loadFonts(tester);
    final state = AppState();
    final downloads = _PreviewDownloads([
      _item('movie', 1, 'Horizonte azul', received: 63, status: 'downloading'),
      _item('a1', 2, 'Episodio 1 · El comienzo',
          series: 'Estación Aurora', received: 100, status: 'completed'),
      _item('a2', 3, 'Episodio 2 · La señal',
          series: 'Estación Aurora', received: 45, status: 'downloading'),
      _item('a3', 4, 'Episodio 1 · Nuevo rumbo',
          series: 'Estación Aurora', season: 2),
      _item('a4', 5, 'Episodio 2 · La frontera',
          series: 'Estación Aurora', season: 2),
      _item('b1', 6, 'Episodio 1 · El regreso',
          series: 'Luces del norte', received: 100, status: 'completed'),
    ]);
    addTearDown(() async {
      state.dispose();
      downloads.dispose();
      DeviceMode.setUiMode(DeviceUiMode.auto);
      await tester.binding.setSurfaceSize(null);
    });
    final capture = GlobalKey();
    final theme = AppTheme.dark;
    await tester.pumpWidget(MaterialApp(
      theme: theme.copyWith(
          textTheme: theme.textTheme.apply(fontFamily: 'Roboto'),
          primaryTextTheme: theme.primaryTextTheme.apply(fontFamily: 'Roboto'),
          appBarTheme: theme.appBarTheme.copyWith(
              titleTextStyle: theme.appBarTheme.titleTextStyle
                  ?.copyWith(fontFamily: 'Roboto'))),
      builder: (context, child) => RepaintBoundary(
          key: capture,
          child: Stack(children: [
            child!,
            const Positioned(
                bottom: 6,
                left: 8,
                right: 8,
                child: IgnorePointer(
                    child: Material(
                        color: Color(0xEE0A0D14),
                        child: Padding(
                            padding: EdgeInsets.all(8),
                            child: Text('Vista de diseño · datos de ejemplo',
                                textAlign: TextAlign.center,
                                style: TextStyle(
                                    fontFamily: 'Roboto',
                                    fontSize: 12,
                                    color: AppColors.accent))))))
          ])),
      home: OfflineDownloadsScreen(appState: state, downloads: downloads),
    ));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    await _capture(tester, capture, 'downloads_phone');
    await tester.tap(find.text('Estación Aurora'));
    await tester.pumpAndSettle();
    expect(find.text('Temporada 1'), findsOneWidget);
    expect(find.text('Temporada 2'), findsOneWidget);
    expect(tester.takeException(), isNull);
    await _capture(tester, capture, 'series_phone');
    await tester.pumpWidget(const SizedBox());
  });
}
