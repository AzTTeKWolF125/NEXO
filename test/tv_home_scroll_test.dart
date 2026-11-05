import 'package:nexo_player/config/device_mode.dart';
import 'package:nexo_player/models/models.dart';
import 'package:nexo_player/screens/home_screen.dart';
import 'package:nexo_player/state/app_state.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  testWidgets(
      'home header remains visible when Mi lista scrolls, and focus returns upward',
      (tester) async {
    SharedPreferences.setMockInitialValues({});
    await tester.binding.setSurfaceSize(const Size(960, 540));
    final state = AppState();
    const account = Account(
        name: 'Perfil prueba',
        baseUrl: 'http://test.example',
        username: 'u',
        password: 'p');
    await tester.runAsync(() => state.addAccount(account));
    await tester.runAsync(() => state.toggleWatchLater(WatchLaterItem(
          id: 'one',
          title: 'Para despues',
          imageUrl: '',
          type: 'vod',
          accountKey: account.continueAccountKey,
          addedAt: DateTime(2026),
        )));
    DeviceMode.setUiMode(DeviceUiMode.tv);
    addTearDown(() async {
      state.dispose();
      DeviceMode.setUiMode(DeviceUiMode.auto);
      await tester.binding.setSurfaceSize(null);
    });
    await tester.pumpWidget(ChangeNotifierProvider.value(
      value: state,
      child: const MaterialApp(home: HomeScreen()),
    ));
    await tester.pumpAndSettle();
    final header = find.byKey(const ValueKey('tv-home-header'));
    final before = tester.getRect(header);
    final scroll = find
        .descendant(
            of: find.byKey(const ValueKey('tv-home-content')),
            matching: find.byType(Scrollable))
        .first;
    final scrollState = tester.state<ScrollableState>(scroll);
    FocusManager.instance.primaryFocus?.unfocus();
    scrollState.position.jumpTo(scrollState.position.maxScrollExtent);
    await tester.pumpAndSettle();
    expect(scrollState.position.pixels, greaterThan(0));
    expect(tester.getRect(header), before);
    expect(find.text('Para despues').hitTestable(), findsOneWidget);
    final liveCard = find.descendant(
        of: find.byKey(const ValueKey('tv-home-section-live')),
        matching: find.text('TV en directo'));
    Focus.of(tester.element(liveCard)).requestFocus();
    await tester.pumpAndSettle();
    expect(liveCard.hitTestable(), findsOneWidget);
    expect(tester.getRect(header), before);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox());
  });
}
