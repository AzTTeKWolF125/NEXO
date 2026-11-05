import 'dart:ui';

import 'package:nexo_player/config/device_mode.dart';
import 'package:nexo_player/config/platform_ui.dart';
import 'package:nexo_player/models/models.dart';
import 'package:nexo_player/screens/dashboard_screen.dart';
import 'package:nexo_player/screens/home_screen.dart';
import 'package:nexo_player/services/desktop_window_service.dart';
import 'package:nexo_player/state/app_state.dart';
import 'package:nexo_player/theme/app_theme.dart';
import 'package:nexo_player/widgets/common.dart';
import 'package:nexo_player/widgets/account_editor.dart';
import 'package:nexo_player/widgets/desktop_effects.dart';
import 'package:nexo_player/widgets/desktop_shell.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:provider/provider.dart';

const _account = Account(
    name: 'Perfil de prueba',
    baseUrl: 'https://synthetic.invalid',
    username: 'synthetic',
    password: 'synthetic');

Future<AppState> _state(WidgetTester tester) async {
  SharedPreferences.setMockInitialValues({});
  final state = AppState();
  await tester.runAsync(() => state.addAccount(_account));
  for (final scope in ['live', 'vod', 'series']) {
    state.setAccountCache(
        _account,
        '${scope}_cats',
        [
          {'category_id': '1', 'category_name': 'Prueba'}
        ],
        scheduleSave: false);
    state.setAccountCache(
        _account,
        scope == 'series' ? scope : '${scope}_streams',
        [
          {
            'stream_id': '1',
            'series_id': '1',
            'name': 'Café del norte',
            'stream_icon': '',
            'cover': '',
            'added': '1',
            'category_id': '1'
          }
        ],
        scheduleSave: false);
  }
  addTearDown(state.dispose);
  return state;
}

void main() {
  for (final value in [
    (TargetPlatform.windows, false),
    (TargetPlatform.android, false),
    (TargetPlatform.android, true)
  ]) {
    testWidgets(
        'profile opens the complete editor on ${value.$1} TV=${value.$2}',
        (tester) async {
      debugDefaultTargetPlatformOverride = value.$1;
      DeviceMode.setUiMode(value.$2 ? DeviceUiMode.tv : DeviceUiMode.mobile);
      await tester.binding.setSurfaceSize(value.$2
          ? const Size(960, 540)
          : value.$1 == TargetPlatform.windows
              ? const Size(1280, 800)
              : const Size(390, 844));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      final state = await _state(tester);
      await tester.pumpWidget(ChangeNotifierProvider<AppState>.value(
          value: state,
          child: MaterialApp(
              home: value.$2
                  ? const HomeScreen()
                  : DashboardScreen(account: _account, state: state))));
      await tester.pumpAndSettle();
      await tester.tap(value.$1 == TargetPlatform.windows
          ? find.byKey(const ValueKey('desktop-account-action'))
          : find.byTooltip(RegExp(r'^Editar perfil')));
      await tester.pumpAndSettle();
      expect(find.byType(AccountEditorDialog), findsOneWidget);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox());
      debugDefaultTargetPlatformOverride = null;
    });
  }
  tearDown(() {
    debugDefaultTargetPlatformOverride = null;
    DeviceMode.setUiMode(DeviceUiMode.auto);
    DesktopWindowService.fullscreen.value = false;
  });

  for (final platform in [
    TargetPlatform.windows,
    TargetPlatform.linux,
    TargetPlatform.macOS
  ]) {
    test('desktop presentation is enabled on $platform', () {
      debugDefaultTargetPlatformOverride = platform;
      expect(PlatformUi.isDesktop, isTrue);
    });
  }

  for (final platform in [TargetPlatform.android, TargetPlatform.iOS]) {
    testWidgets('$platform keeps the existing dashboard even at TV width',
        (tester) async {
      debugDefaultTargetPlatformOverride = platform;
      DeviceMode.setUiMode(platform == TargetPlatform.android
          ? DeviceUiMode.tv
          : DeviceUiMode.mobile);
      await tester.binding.setSurfaceSize(const Size(1920, 1080));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      final state = await _state(tester);
      await tester.pumpWidget(
          MaterialApp(home: DashboardScreen(account: _account, state: state)));
      await tester.pumpAndSettle();
      expect(PlatformUi.isDesktop, isFalse);
      expect(find.byKey(const ValueKey('desktop-shell')), findsNothing);
      expect(find.byType(DesktopEnter), findsNothing);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox());
      debugDefaultTargetPlatformOverride = null;
    });
  }

  testWidgets('desktop navigation opens a native search and returns Home',
      (tester) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.windows;
    DeviceMode.setUiMode(DeviceUiMode.tv);
    await tester.binding.setSurfaceSize(const Size(1280, 800));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    final state = await _state(tester);
    await tester.pumpWidget(MaterialApp(
        theme: AppTheme.dark,
        home: DashboardScreen(account: _account, state: state)));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('desktop-shell')), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('desktop-nav-vod')));
    await tester.pumpAndSettle();
    expect(find.byType(TextField), findsOneWidget,
        reason: 'A wide PC must not open the television keyboard');
    await tester.enterText(find.byType(TextField), 'cafe');
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.text('Café del norte'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('desktop-nav-series')));
    await tester.pumpAndSettle();
    expect(find.byType(TextField), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('desktop-nav-home')));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('desktop-section-live')), findsOneWidget);
    expect(find.text('ENTRA. ELIGE. DISFRUTA.'), findsNothing);
    expect(find.text('Tu próxima historia\nempieza aquí.'), findsNothing);
    expect(tester.binding.transientCallbackCount, 0,
        reason: 'The desktop must stop ticking after finite entrances settle');
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox());
    debugDefaultTargetPlatformOverride = null;
  });

  testWidgets('hover is finite, clickable and disabled motion stays immediate',
      (tester) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.windows;
    var clicks = 0;
    var reduced = false;
    Future<void> mount() => tester.pumpWidget(MaterialApp(
        builder: (context, child) => MediaQuery(
            data: MediaQuery.of(context).copyWith(disableAnimations: reduced),
            child: child!),
        home: Scaffold(
            body: Center(
                child: DesktopEnter(
                    child: DesktopSurface(
                        key: const ValueKey('hover-surface'),
                        onTap: () => clicks++,
                        child: const SizedBox(
                            width: 220,
                            height: 100,
                            child: Text('Abrir'))))))));
    await mount();
    await tester.pumpAndSettle();
    final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
    await mouse.addPointer(location: Offset.zero);
    await mouse
        .moveTo(tester.getCenter(find.byKey(const ValueKey('hover-surface'))));
    await tester.pumpAndSettle();
    final surface = tester.widget<AnimatedContainer>(find.descendant(
        of: find.byKey(const ValueKey('hover-surface')),
        matching: find.byType(AnimatedContainer)));
    expect(surface.transform!.storage[13], -3);
    await tester.tap(find.text('Abrir'));
    expect(clicks, 1);
    expect(tester.binding.transientCallbackCount, 0);
    reduced = true;
    await mount();
    await tester.pumpAndSettle();
    expect(find.byType(TweenAnimationBuilder<double>), findsNothing);
    expect(
        tester
            .widget<AnimatedContainer>(find.descendant(
                of: find.byKey(const ValueKey('hover-surface')),
                matching: find.byType(AnimatedContainer)))
            .duration,
        Duration.zero);
    await mouse.removePointer();
    await tester.pumpWidget(const SizedBox());
    debugDefaultTargetPlatformOverride = null;
  });

  testWidgets('desktop fullscreen button uses the existing Windows channel',
      (tester) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.windows;
    final calls = <bool>[];
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(DesktopWindowService.channel, (call) async {
      calls.add(call.arguments as bool);
      return call.arguments;
    });
    addTearDown(() => TestDefaultBinaryMessengerBinding
        .instance.defaultBinaryMessenger
        .setMockMethodCallHandler(DesktopWindowService.channel, null));
    await tester.pumpWidget(MaterialApp(
        home: DesktopShell(
            account: _account,
            activeId: 'home',
            onNavigate: (_) {},
            child: const SizedBox())));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('desktop-fullscreen')));
    await tester.pumpAndSettle();
    expect(calls, [true]);
    expect(DesktopWindowService.fullscreen.value, isTrue);
    await tester.pumpWidget(const SizedBox());
    debugDefaultTargetPlatformOverride = null;
  });

  for (final platform in [TargetPlatform.windows, TargetPlatform.android]) {
    testWidgets('catalog hover is desktop only on $platform', (tester) async {
      debugDefaultTargetPlatformOverride = platform;
      DeviceMode.setUiMode(DeviceUiMode.tv);
      var opened = 0;
      var secondary = 0;
      await tester.pumpWidget(MaterialApp(
          builder: (context, child) => MediaQuery(
              data: MediaQuery.of(context).copyWith(disableAnimations: true),
              child: child!),
          home: Scaffold(
              body: Center(
                  child: SizedBox(
                      width: 180,
                      height: 250,
                      child: ContentCard(
                          title: 'Catálogo',
                          imageUrl: '',
                          onTap: () => opened++,
                          onLongPress: () => secondary++))))));
      await tester.pumpAndSettle();
      final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
      await mouse.addPointer(location: Offset.zero);
      await mouse.moveTo(tester.getCenter(find.byType(ContentCard)));
      await tester.pumpAndSettle();
      final BoxDecoration decoration;
      if (platform == TargetPlatform.windows) {
        final card = tester.widget<AnimatedContainer>(find.descendant(
            of: find.byType(ContentCard),
            matching: find.byType(AnimatedContainer)));
        expect(card.duration, Duration.zero);
        decoration = card.decoration! as BoxDecoration;
      } else {
        expect(
            find.descendant(
                of: find.byType(ContentCard),
                matching: find.byType(AnimatedContainer)),
            findsNothing);
        final card = tester.widget<Container>(find.descendant(
            of: find.byType(ContentCard),
            matching: find.byWidgetPredicate(
                (widget) => widget is Container && widget.transform != null)));
        decoration = card.decoration! as BoxDecoration;
      }
      expect(
          (decoration.border! as Border).top.color,
          platform == TargetPlatform.windows
              ? AppColors.accent
              : AppColors.border);
      await tester.tap(find.byType(ContentCard), kind: PointerDeviceKind.mouse);
      expect(opened, 1);
      await tester.tap(find.byType(ContentCard),
          kind: PointerDeviceKind.mouse, buttons: kSecondaryMouseButton);
      expect(secondary, 1);
      await mouse.removePointer();
      await tester.pumpWidget(const SizedBox());
      debugDefaultTargetPlatformOverride = null;
    });
  }
}
