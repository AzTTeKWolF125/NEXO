import 'dart:async';

import 'package:nexo_player/config/device_mode.dart';
import 'package:nexo_player/models/models.dart';
import 'package:nexo_player/services/api_service.dart';
import 'package:nexo_player/services/continue_watching_launcher.dart';
import 'package:nexo_player/state/app_state.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

const _account = Account(
  name: 'Cuenta de prueba',
  baseUrl: 'https://example.invalid',
  username: 'test',
  password: 'test',
);

class _DelayedSeriesApi extends ApiService {
  _DelayedSeriesApi() : super(_account);
  final result = Completer<Map<String, dynamic>?>();
  var requests = 0;

  @override
  Future<Map<String, dynamic>?> getSeriesInfo(String seriesId) {
    requests++;
    return result.future;
  }
}

void main() {
  for (final coverWithAnotherPage in [false, true]) {
    testWidgets(
        'late Continue reply cannot navigate after '
        '${coverWithAnotherPage ? 'another page covers loading' : 'Back cancels loading'}',
        (tester) async {
      SharedPreferences.setMockInitialValues({});
      DeviceMode.setUiMode(DeviceUiMode.tv);
      final state = AppState();
      final api = _DelayedSeriesApi();
      final navigator = GlobalKey<NavigatorState>();
      var completed = false;
      final item = WatchedItem(
        id: 'episode',
        parentId: 'series',
        title: 'Episodio guardado',
        imageUrl: '',
        streamUrl: '',
        type: 'series',
        watchedAt: DateTime(2026, 11, 4),
        progressSeconds: 120,
      );
      addTearDown(() {
        state.dispose();
        DeviceMode.setUiMode(DeviceUiMode.auto);
      });
      await tester.pumpWidget(MaterialApp(
        navigatorKey: navigator,
        home: Builder(builder: (context) {
          return Scaffold(
            body: TextButton(
              onPressed: () {
                unawaited(ContinueWatchingLauncher.open(context,
                        item: item, api: api, appState: state)
                    .whenComplete(() => completed = true));
              },
              child: const Text('Continuar'),
            ),
          );
        }),
      ));
      await tester.tap(find.text('Continuar'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));
      expect(find.text('Cargando episodio...'), findsOneWidget);
      expect(api.requests, 1);

      if (coverWithAnotherPage) {
        unawaited(navigator.currentState!.push(MaterialPageRoute<void>(
          builder: (_) => const Scaffold(body: Text('Nueva pantalla')),
        )));
        await tester.pumpAndSettle();
      } else {
        navigator.currentState!.pop();
        await tester.pumpAndSettle();
      }
      api.result.complete({'episodes': <String, dynamic>{}});
      await tester.pumpAndSettle();
      expect(completed, isTrue);
      expect(api.requests, 1);
      expect(find.text('Cargando episodio...'), findsNothing);
      expect(find.text(coverWithAnotherPage ? 'Nueva pantalla' : 'Continuar'),
          findsOneWidget);
      expect(navigator.currentState!.canPop(), coverWithAnotherPage);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox());
    });
  }

  testWidgets('repeated Continue intent shares one pending series request',
      (tester) async {
    SharedPreferences.setMockInitialValues({});
    final state = AppState();
    final api = _DelayedSeriesApi();
    final navigator = GlobalKey<NavigatorState>();
    late BuildContext launchContext;
    await tester.pumpWidget(MaterialApp(
      navigatorKey: navigator,
      home: Builder(builder: (context) {
        launchContext = context;
        return const Scaffold(body: Text('Catalogo'));
      }),
    ));
    final item = WatchedItem(
      id: 'episode',
      title: 'Episodio',
      imageUrl: '',
      streamUrl: '',
      type: 'series',
      watchedAt: DateTime(2026, 11, 4),
    );
    final first = ContinueWatchingLauncher.open(launchContext,
        item: item, api: api, appState: state);
    final duplicate = ContinueWatchingLauncher.open(launchContext,
        item: item, api: api, appState: state);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 400));
    expect(api.requests, 1);
    navigator.currentState!.pop();
    await tester.pumpAndSettle();
    api.result.complete(null);
    await tester.pumpAndSettle();
    await first;
    await duplicate;
    expect(find.text('Catalogo'), findsOneWidget);
    expect(navigator.currentState!.canPop(), isFalse);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox());
    state.dispose();
  });
}
