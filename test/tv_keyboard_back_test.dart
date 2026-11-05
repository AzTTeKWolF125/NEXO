import 'dart:async';

import 'package:nexo_player/config/device_mode.dart';
import 'package:nexo_player/widgets/app_back_handler.dart';
import 'package:nexo_player/widgets/common.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  testWidgets('disposing an old playback route preserves the new Back handler',
      (tester) async {
    final navigator = GlobalKey<NavigatorState>();
    final oldPlayer = Object();
    final newPlayer = Object();
    var oldCalls = 0;
    var newCalls = 0;
    addTearDown(() => AppBackHandler.routeInterceptor = null);
    await tester.pumpWidget(MaterialApp(
      navigatorKey: navigator,
      builder: (_, child) => AppBackHandler(
        navigatorKey: navigator,
        child: child!,
      ),
      home: const Scaffold(body: Text('Reproduccion nueva')),
    ));
    AppBackHandler.registerRouteInterceptor(oldPlayer, () {
      oldCalls++;
      return true;
    });
    AppBackHandler.registerRouteInterceptor(newPlayer, () {
      newCalls++;
      return true;
    });
    AppBackHandler.unregisterRouteInterceptor(oldPlayer);
    final reply = Completer<void>();
    tester.binding.defaultBinaryMessenger.handlePlatformMessage(
      'nexo/back',
      const StandardMethodCodec().encodeMethodCall(const MethodCall('back')),
      (_) => reply.complete(),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 200));
    await reply.future;
    expect(newCalls, 1);
    expect(oldCalls, 0);
    expect(find.text('Reproduccion nueva'), findsOneWidget);
    AppBackHandler.unregisterRouteInterceptor(newPlayer);
    expect(AppBackHandler.routeInterceptor, isNull);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('a deliberate second Back after 350ms is not swallowed',
      (tester) async {
    final navigator = GlobalKey<NavigatorState>();
    var intercepted = 0;
    addTearDown(() => AppBackHandler.routeInterceptor = null);
    await tester.pumpWidget(MaterialApp(
      navigatorKey: navigator,
      builder: (context, child) => AppBackHandler(
        navigatorKey: navigator,
        child: child!,
      ),
      home: const Scaffold(body: Text('Catalogo')),
    ));
    AppBackHandler.routeInterceptor = () {
      intercepted++;
      return true;
    };
    const codec = StandardMethodCodec();
    void back() {
      tester.binding.defaultBinaryMessenger.handlePlatformMessage(
        'nexo/back',
        codec.encodeMethodCall(const MethodCall('back')),
        (_) {},
      );
    }

    back();
    back(); // Same physical key dispatched twice: only one action.
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 200));
    expect(intercepted, 1);
    // The production guard uses a monotonic clock, not wall-clock time.
    await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 350)));
    back();
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 200));
    expect(intercepted, 2);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('native Back invokes the player interceptor exactly once',
      (tester) async {
    final navigator = GlobalKey<NavigatorState>();
    var intercepted = 0;
    addTearDown(() => AppBackHandler.routeInterceptor = null);
    await tester.pumpWidget(MaterialApp(
      navigatorKey: navigator,
      builder: (context, child) => AppBackHandler(
        navigatorKey: navigator,
        child: child!,
      ),
      home: const Scaffold(body: Text('Catalogo')),
    ));
    unawaited(navigator.currentState!.push(MaterialPageRoute<void>(
      builder: (_) => const Scaffold(body: Text('Reproduccion')),
    )));
    await tester.pumpAndSettle();
    AppBackHandler.routeInterceptor = () {
      intercepted++;
      return true;
    };
    const codec = StandardMethodCodec();
    final reply = Completer<void>();
    tester.binding.defaultBinaryMessenger.handlePlatformMessage(
      'nexo/back',
      codec.encodeMethodCall(const MethodCall('back')),
      (_) => reply.complete(),
    );
    await tester.pumpAndSettle();
    await tester.pump(const Duration(milliseconds: 500));
    await reply.future;
    expect(intercepted, 1);
    expect(find.text('Reproduccion'), findsOneWidget);
    expect(navigator.currentState!.canPop(), isTrue);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('native TV Back closes only the keyboard, not the catalog',
      (tester) async {
    DeviceMode.setUiMode(DeviceUiMode.tv);
    final navigator = GlobalKey<NavigatorState>();
    final controller = TextEditingController();
    addTearDown(() {
      DeviceMode.setUiMode(DeviceUiMode.auto);
      AppBackHandler.routeInterceptor = null;
      controller.dispose();
    });
    await tester.pumpWidget(MaterialApp(
      navigatorKey: navigator,
      builder: (context, child) => AppBackHandler(
        navigatorKey: navigator,
        child: child!,
      ),
      home: Scaffold(
        body: SearchBar2(controller: controller, hint: 'Buscar en catalogo'),
      ),
    ));
    await tester.tap(find.text('Buscar en catalogo'));
    await tester.pumpAndSettle();
    expect(find.text('LIMPIAR'), findsOneWidget);
    const codec = StandardMethodCodec();
    final reply = Completer<void>();
    tester.binding.defaultBinaryMessenger.handlePlatformMessage(
      'nexo/back',
      codec.encodeMethodCall(const MethodCall('back')),
      (_) => reply.complete(),
    );
    await tester.pumpAndSettle();
    await tester.pump(const Duration(milliseconds: 500));
    await reply.future;
    expect(find.text('LIMPIAR'), findsNothing);
    expect(find.text('Buscar en catalogo'), findsOneWidget);
    expect(navigator.currentState!.canPop(), isFalse);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox());
  });
}
