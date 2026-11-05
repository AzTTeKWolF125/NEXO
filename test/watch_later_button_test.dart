import 'package:nexo_player/models/models.dart';
import 'package:nexo_player/state/app_state.dart';
import 'package:nexo_player/theme/app_theme.dart';
import 'package:nexo_player/widgets/watch_later_button.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  for (final type in ['vod', 'series']) {
    testWidgets('$type membership updates without reopening its details',
        (tester) async {
      SharedPreferences.setMockInitialValues({});
      final state = AppState();
      addTearDown(state.dispose);
      const account = Account(
          name: 'Test',
          baseUrl: 'http://test.example',
          username: 'u',
          password: 'p');
      final item = WatchLaterItem(
          id: '1',
          title: 'Test',
          imageUrl: '',
          type: type,
          accountKey: account.continueAccountKey,
          addedAt: DateTime(2026));
      await tester.pumpWidget(MaterialApp(
          home: Scaffold(
              body: WatchLaterButton(
                  state: state,
                  account: account,
                  type: type,
                  id: '1',
                  onPressed: () => state.toggleWatchLater(item)))));
      expect(find.text('Agregar a Mi lista'), findsOneWidget);
      Focus.of(tester.element(find.text('Agregar a Mi lista'))).requestFocus();
      await tester.pumpAndSettle();
      final originalFocus = FocusManager.instance.primaryFocus;
      await tester.runAsync(() async {
        await tester.tap(find.text('Agregar a Mi lista'));
        await Future<void>.delayed(const Duration(milliseconds: 20));
      });
      await tester.pumpAndSettle();
      expect(find.text('Quitar de Mi lista'), findsOneWidget);
      expect(find.byIcon(Icons.bookmark_added_rounded), findsOneWidget);
      expect(FocusManager.instance.primaryFocus, same(originalFocus));
      final style =
          tester.widget<OutlinedButton>(find.byType(OutlinedButton)).style!;
      expect(style.backgroundColor!.resolve({WidgetState.focused}),
          AppColors.accent);
      expect(style.side!.resolve({WidgetState.focused})!.color, Colors.white);
      await tester.runAsync(() => state.removeFromWatchLater(item));
      await tester.pumpAndSettle();
      expect(find.text('Agregar a Mi lista'), findsOneWidget);
      expect(FocusManager.instance.primaryFocus, same(originalFocus));
      await tester.pumpWidget(const SizedBox());
    });
  }
}
