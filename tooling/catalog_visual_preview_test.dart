// Local layout preview: flutter test tooling/catalog_visual_preview_test.dart
// Uses synthetic catalog data, no network and no customer account.
import 'dart:io';
import 'dart:ui' as ui;

import 'package:nexo_player/config/device_mode.dart';
import 'package:nexo_player/models/models.dart';
import 'package:nexo_player/screens/vod_tab.dart';
import 'package:nexo_player/screens/vod_detail_screen.dart';
import 'package:nexo_player/services/api_service.dart';
import 'package:nexo_player/state/app_state.dart';
import 'package:nexo_player/theme/app_theme.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

Future<void> _loadFonts(WidgetTester tester) async {
  await tester.runAsync(() async {
    final flutterRoot = Platform.environment['FLUTTER_ROOT']!;
    final fonts = FontLoader('Roboto');
    // Match Android's default font for RichText spans without a fontFamily;
    // the widget-test Ahem fallback otherwise produces blocks in the reference.
    final androidFallback = FontLoader('Ahem');
    for (final weight in ['regular', 'bold']) {
      final bytes = await File(
              '$flutterRoot/bin/cache/artifacts/material_fonts/roboto-$weight.ttf')
          .readAsBytes();
      fonts.addFont(Future.value(ByteData.sublistView(bytes)));
      androidFallback.addFont(Future.value(ByteData.sublistView(bytes)));
    }
    await fonts.load();
    await androidFallback.load();
    final iconBytes = await File(
            '$flutterRoot/bin/cache/artifacts/material_fonts/materialicons-regular.otf')
        .readAsBytes();
    await (FontLoader('MaterialIcons')
          ..addFont(Future.value(ByteData.sublistView(iconBytes))))
        .load();
  });
}

void main() {
  for (final television in [true, false]) {
    testWidgets('capture catalog ${television ? 'TV' : 'phone'} layout',
        (tester) async {
      // Screenshot-only test: isolate preferences instead of loading user data.
      // ignore: invalid_use_of_visible_for_testing_member
      SharedPreferences.setMockInitialValues({});
      DeviceMode.setUiMode(television ? DeviceUiMode.tv : DeviceUiMode.mobile);
      await tester.binding.setSurfaceSize(
          television ? const Size(1280, 720) : const Size(390, 844));
      await _loadFonts(tester);
      final state = AppState();
      const account = Account(
          name: 'Vista de diseño',
          baseUrl: 'http://test.example',
          username: 'synthetic',
          password: 'synthetic');
      await tester.runAsync(() => state.addAccount(account));
      await tester.runAsync(() => state.toggleFavorite(account, 'vod', '0'));
      state.setAccountCache(
          account,
          'vod_cats',
          [
            {'category_id': 'one', 'category_name': 'Aventura'},
            {'category_id': 'two', 'category_name': 'Drama'},
          ],
          scheduleSave: false);
      final names = [
        'Horizonte azul',
        'La última órbita',
        'Rumbo al norte',
        'Luces de invierno',
        'Al otro lado',
        'Un nuevo comienzo',
        'Sombras del océano',
        'Tiempo de volver'
      ];
      state.setAccountCache(
          account,
          'vod_streams',
          [
            for (var i = 0; i < 32; i++)
              {
                'stream_id': '$i',
                'name': i < names.length
                    ? names[i]
                    : '${names[i % names.length]} · ${i ~/ names.length + 1}',
                'stream_icon': '',
                'category_id': i.isEven ? 'one' : 'two',
                'added': '${1000 - i}',
                'year': '${2026 - i % 3}',
                'rating': '${8.6 - (i % 8) * 0.2}',
                'genre': i.isEven ? 'Aventura' : 'Drama',
              }
          ],
          scheduleSave: false);
      addTearDown(() async {
        state.dispose();
        DeviceMode.setUiMode(DeviceUiMode.auto);
        await tester.binding.setSurfaceSize(null);
      });
      final capture = GlobalKey();
      final theme = AppTheme.dark;
      await tester.pumpWidget(MaterialApp(
        theme: theme.copyWith(
            appBarTheme: theme.appBarTheme.copyWith(
                titleTextStyle: theme.appBarTheme.titleTextStyle
                    ?.copyWith(fontFamily: 'Roboto'))),
        home: RepaintBoundary(
            key: capture,
            child: Stack(children: [
              VodTab(account: account, state: state),
              const Positioned(
                  bottom: 8,
                  right: 8,
                  child: Material(
                    color: Color(0xDD0A0D14),
                    borderRadius: BorderRadius.all(Radius.circular(8)),
                    child: Padding(
                        padding:
                            EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                        child: Text('Vista de diseño · datos de ejemplo',
                            style: TextStyle(
                                fontFamily: 'Roboto',
                                fontSize: 12,
                                color: AppColors.textSecondary))),
                  )),
            ])),
      ));
      await tester.pumpAndSettle();
      Focus.of(tester.element(
              find.text(television ? 'Tiempo de volver' : 'Horizonte azul')))
          .requestFocus();
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      await tester.runAsync(() async {
        final boundary = capture.currentContext!.findRenderObject()!
            as RenderRepaintBoundary;
        final image = await boundary.toImage(pixelRatio: 1);
        final data = await image.toByteData(format: ui.ImageByteFormat.png);
        final directory =
            await Directory('.tmp/catalog_preview').create(recursive: true);
        await File(
                '${directory.path}/${television ? 'catalog_tv' : 'catalog_phone'}.png')
            .writeAsBytes(data!.buffer.asUint8List());
        image.dispose();
      });
      await tester.pumpWidget(const SizedBox());
    });
  }
  testWidgets('capture technological detail and top navigation focus',
      (tester) async {
    // Screenshot-only test: isolate preferences instead of loading user data.
    // ignore: invalid_use_of_visible_for_testing_member
    SharedPreferences.setMockInitialValues({});
    DeviceMode.setUiMode(DeviceUiMode.tv);
    await tester.binding.setSurfaceSize(const Size(1280, 720));
    await _loadFonts(tester);
    final state = AppState();
    const account = Account(
        name: 'Vista de diseño',
        baseUrl: 'http://test.example',
        username: 'synthetic',
        password: 'synthetic');
    await tester.runAsync(() => state.addAccount(account));
    state.setAccountCache(
        account,
        'vod_info_preview',
        [
          {
            'info': {
              'plot': 'Una historia de ejemplo para comprobar la presentación de la ficha, '
                  'la información disponible y la distribución de sus controles.',
              'rating': '8.6',
              'genre': 'Aventura, Ciencia ficción',
              'releasedate': '2026-06-01',
              'duration': '1 h 48 min',
              'director': 'Dirección de ejemplo',
              'cast': 'Reparto de ejemplo'
            },
          }
        ],
        scheduleSave: false);
    addTearDown(() async {
      state.dispose();
      DeviceMode.setUiMode(DeviceUiMode.auto);
      await tester.binding.setSurfaceSize(null);
    });
    final capture = GlobalKey();
    final theme = AppTheme.dark;
    await tester.pumpWidget(MaterialApp(
      theme: theme.copyWith(
          appBarTheme: theme.appBarTheme.copyWith(
              titleTextStyle: theme.appBarTheme.titleTextStyle
                  ?.copyWith(fontFamily: 'Roboto'))),
      home: RepaintBoundary(
          key: capture,
          child: Stack(children: [
            VodDetailScreen(item: const {
              'stream_id': 'preview',
              'name': 'Un nuevo horizonte',
              'stream_icon': ''
            }, api: ApiService(account), appState: state, onSearch: () {}),
            const Positioned(
                bottom: 8,
                right: 8,
                child: Material(
                    color: Color(0xDD0A0D14),
                    child: Padding(
                        padding: EdgeInsets.all(8),
                        child: Text('Vista de diseño · datos de ejemplo',
                            style: TextStyle(
                                fontFamily: 'Roboto',
                                fontSize: 12,
                                color: AppColors.textSecondary))))),
          ])),
    ));
    await tester.pumpAndSettle();
    final search = find.byWidgetPredicate((widget) =>
        widget is IconButton && widget.tooltip == 'Buscar contenido');
    Focus.of(tester.element(
            find.descendant(of: search, matching: find.byType(Icon)).first))
        .requestFocus();
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    await tester.runAsync(() async {
      final boundary =
          capture.currentContext!.findRenderObject()! as RenderRepaintBoundary;
      final image = await boundary.toImage(pixelRatio: 1);
      final data = await image.toByteData(format: ui.ImageByteFormat.png);
      final directory =
          await Directory('.tmp/catalog_preview').create(recursive: true);
      await File('${directory.path}/detail_tv.png')
          .writeAsBytes(data!.buffer.asUint8List());
      image.dispose();
    });
    await tester.pumpWidget(const SizedBox());
  });
}
