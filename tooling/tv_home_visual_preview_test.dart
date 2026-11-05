// Real Flutter widgets with marked synthetic data; never fetches artwork.
import 'dart:io';
import 'dart:convert';
import 'dart:ui' as ui;
import 'package:nexo_player/config/device_mode.dart';
import 'package:nexo_player/models/models.dart';
import 'package:nexo_player/screens/home_screen.dart';
import 'package:provider/provider.dart';
import 'package:nexo_player/state/app_state.dart';
import 'package:nexo_player/theme/app_theme.dart';
import 'package:nexo_player/widgets/account_profile.dart';
import 'package:nexo_player/widgets/common.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

Future<void> _fonts(WidgetTester tester) async {
  await tester.runAsync(() async {
    final root = Platform.environment['FLUTTER_ROOT']!;
    final font = FontLoader('Roboto');
    for (final weight in ['regular', 'bold']) {
      final bytes = await File(
              '$root/bin/cache/artifacts/material_fonts/roboto-$weight.ttf')
          .readAsBytes();
      font.addFont(Future.value(ByteData.sublistView(bytes)));
    }
    await font.load();
    final icons = await File(
            '$root/bin/cache/artifacts/material_fonts/materialicons-regular.otf')
        .readAsBytes();
    await (FontLoader('MaterialIcons')
          ..addFont(Future.value(ByteData.sublistView(icons))))
        .load();
  });
}

Future<void> _save(WidgetTester tester, GlobalKey key, String name) =>
    tester.runAsync(() async {
      final boundary =
          key.currentContext!.findRenderObject()! as RenderRepaintBoundary;
      final image = await boundary.toImage(pixelRatio: 1);
      final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
      final dir =
          await Directory('.tmp/tv_modern_preview').create(recursive: true);
      await File('${dir.path}/$name.png')
          .writeAsBytes(bytes!.buffer.asUint8List());
      final geometry = <String, dynamic>{'viewport': {'width': image.width, 'height': image.height}, 'rectangles': <String, dynamic>{}, 'source': 'Actual Flutter production RenderBoxes; synthetic fixture'};
      void record(String label, Finder finder) {
        if (finder.evaluate().isEmpty) return;
        final rect = tester.getRect(finder.first);
        (geometry['rectangles'] as Map<String, dynamic>)[label] = {'x': rect.left, 'y': rect.top, 'width': rect.width, 'height': rect.height};
      }
      final rail = find.byKey(const ValueKey('tv-navigation-rail'));
      record('rail', find.descendant(of: rail, matching: find.byType(DecoratedBox)).first);
      record('homeHeader', find.byKey(const ValueKey('tv-home-header')));
      record('homeGreeting', find.text('Hola, Perfil de ejemplo'));
      record('homeLive', find.byKey(const ValueKey('tv-home-section-live')));
      record('homeVod', find.byKey(const ValueKey('tv-home-section-vod')));
      record('homeSeries', find.byKey(const ValueKey('tv-home-section-series')));
      record('catalogToolbar', find.byType(AppBar));
      record('catalogSearch', find.byType(SearchBar2));
      record('categoryBar', find.byType(CategoryBar));
      final cards = find.byType(ContentCard);
      if (cards.evaluate().isNotEmpty) {
        record('catalogCard0', cards.at(0));
        if(cards.evaluate().length > 1) record('catalogCard1', cards.at(1));
        if(cards.evaluate().length > 6) record('catalogCard6', cards.at(6));
      }
      await File('${dir.path}/$name-geometry.json').writeAsString(const JsonEncoder.withIndent('  ').convert(geometry));
      image.dispose();
    });

void main() {
  for (final sample in [
    (const Size(960, 540), false),
    (const Size(1280, 720), false)
  ]) {
    final size = sample.$1;
    testWidgets('TV design ${size.width.toInt()} synthetic data',
        (tester) async {
      debugDefaultTargetPlatformOverride = TargetPlatform.android;
      DeviceMode.setUiMode(DeviceUiMode.auto);
      // Screenshot-only test: isolate preferences instead of loading user data.
      // ignore: invalid_use_of_visible_for_testing_member
      SharedPreferences.setMockInitialValues({});
      await tester.binding.setSurfaceSize(size);
      await _fonts(tester);
      final account = Account(
          name: 'Perfil de ejemplo',
          baseUrl: 'https://synthetic.invalid',
          username: 'synthetic',
          password: 'synthetic',
          expiresAtSeconds: sample.$2
              ? DateTime.now()
                      .add(const Duration(days: 3, hours: 1))
                      .millisecondsSinceEpoch ~/
                  1000
              : null);
      final state = AppState();
      await tester.runAsync(() => state.addAccount(account));
      for (final scope in ['live', 'vod', 'series']) {
        state.setAccountCache(
            account,
            '${scope}_cats',
            [
              {'category_id': '1', 'category_name': 'Aventura'},
              {'category_id': '2', 'category_name': 'Drama'},
            ],
            scheduleSave: false);
        state.setAccountCache(
            account,
            scope == 'series' ? scope : '${scope}_streams',
            [
              for (var i = 0; i < 36; i++)
                {
                  'stream_id': '$i',
                  'series_id': '$i',
                  'name': [
                    'Horizonte azul',
                    'La última órbita',
                    'Luces de invierno',
                    'Rumbo al norte',
                    'Tiempo de volver',
                    'Al otro lado'
                  ][i % 6],
                  'stream_icon': '',
                  'cover': '',
                  'category_id': i.isEven ? '1' : '2',
                  'added': '${1000 - i}',
                  'year': '2026',
                  'rating': '8.4'
                }
            ],
            scheduleSave: false);
      }
      for (var i = 0; i < 5; i++) {
        await tester.runAsync(() => state.addToHistory(WatchedItem(
            id: '$i',
            title: [
              'Horizonte azul',
              'La última órbita',
              'Luces de invierno',
              'Rumbo al norte',
              'Tiempo de volver'
            ][i],
            imageUrl: '',
            streamUrl: '',
            type: 'vod',
            watchedAt: DateTime.utc(2026, 1, i + 1),
            progressSeconds: 400 + i * 200,
            durationSeconds: 7000)));
      }
      final capture = GlobalKey();
      final theme = AppTheme.dark;
      await tester.pumpWidget(ChangeNotifierProvider<AppState>.value(
          value: state,
          child: MaterialApp(
              theme: theme.copyWith(
                  textTheme: theme.textTheme.apply(fontFamily: 'Roboto'),
                  appBarTheme: theme.appBarTheme.copyWith(
                      titleTextStyle: theme.appBarTheme.titleTextStyle
                          ?.copyWith(fontFamily: 'Roboto'))),
              builder: (context, child) => RepaintBoundary(
                  key: capture,
                  child: Stack(children: [
                    AccountExpiryFrame(account: account, child: child!),
                    const Positioned(
                        right: 24,
                        bottom: 10,
                        child: Material(
                            color: Color(0xED0A0D14),
                            child: Padding(
                                padding: EdgeInsets.all(8),
                                child: Text(
                                    'Vista de diseño · datos de ejemplo',
                                    style: TextStyle(
                                        fontFamily: 'Roboto',
                                        color: AppColors.accent,
                                        fontSize: 12)))))
                  ])),
              home: const HomeScreen())));
      await tester.pumpAndSettle();
      await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 30)));
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      await _save(tester, capture,
          'home_${size.width.toInt()}${sample.$2 ? '_expiry3d' : ''}');
      if (size.width == 1280) {
        await tester.tap(find.byKey(const ValueKey('tv-home-section-vod')));
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
        await _save(tester, capture, 'catalog_1280');
        final grid = tester.widget<GridView>(find.byType(GridView));
        final columns =
            (grid.gridDelegate as SliverGridDelegateWithFixedCrossAxisCount)
                .crossAxisCount;
        final cards = find.descendant(
            of: find.byType(GridView), matching: find.byType(ContentCard));
        final title = tester.widget<ContentCard>(cards.at(columns)).title;
        Focus.of(tester.element(find.descendant(
                of: cards.at(columns), matching: find.text(title))))
            .requestFocus();
        await tester.pumpAndSettle();
        await _save(tester, capture, 'catalog_focused_row_1280');
      }
      await tester.pumpWidget(const SizedBox());
      state.dispose();
      DeviceMode.setUiMode(DeviceUiMode.auto);
      debugDefaultTargetPlatformOverride = null;
      await tester.binding.setSurfaceSize(null);
    });
  }
}
