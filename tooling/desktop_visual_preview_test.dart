// Real Flutter widgets with marked synthetic data; never fetches artwork.
import 'dart:io';
import 'dart:ui' as ui;
import 'package:nexo_player/config/device_mode.dart';
import 'package:nexo_player/models/models.dart';
import 'package:nexo_player/screens/dashboard_screen.dart';
import 'package:nexo_player/state/app_state.dart';
import 'package:nexo_player/theme/app_theme.dart';
import 'package:nexo_player/widgets/account_profile.dart';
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
          await Directory('.tmp/desktop_preview').create(recursive: true);
      await File('${dir.path}/$name.png')
          .writeAsBytes(bytes!.buffer.asUint8List());
      image.dispose();
    });

void main() {
  for (final sample in [
    (const Size(1280, 800), false),
    (const Size(1920, 1080), false),
    (const Size(1280, 800), true)
  ]) {
    final size = sample.$1;
    testWidgets('desktop design ${size.width.toInt()} expiry=${sample.$2}',
        (tester) async {
      debugDefaultTargetPlatformOverride = TargetPlatform.windows;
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
      await tester.pumpWidget(MaterialApp(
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
                            child: Text('Vista de diseño · datos de ejemplo',
                                style: TextStyle(
                                    fontFamily: 'Roboto',
                                    color: AppColors.accent,
                                    fontSize: 12)))))
              ])),
          home: DashboardScreen(account: account, state: state)));
      await tester.pumpAndSettle();
      await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 30)));
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      await _save(tester, capture,
          'home_${size.width.toInt()}${sample.$2 ? '_expiry3d' : ''}');
      if (size.width == 1920) {
        await tester.tap(find.byKey(const ValueKey('desktop-nav-vod')));
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
        await _save(tester, capture, 'catalog_1920');
      }
      await tester.pumpWidget(const SizedBox());
      state.dispose();
      DeviceMode.setUiMode(DeviceUiMode.auto);
      debugDefaultTargetPlatformOverride = null;
      await tester.binding.setSurfaceSize(null);
    });
  }
}
