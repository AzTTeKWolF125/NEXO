import 'package:nexo_player/screens/demo_mode_screen.dart';
import 'package:nexo_player/theme/app_theme.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  testWidgets('demo mode is usable without credentials or network content',
      (tester) async {
    await tester.binding.setSurfaceSize(const Size(800, 1280));
    addTearDown(() => tester.binding.setSurfaceSize(null));

    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.dark,
        home: const DemoModeScreen(),
      ),
    );
    await tester.pump();

    expect(find.text('MODO DEMOSTRACIÓN'), findsOneWidget);
    expect(find.byType(TextField), findsNothing);
    expect(find.text('Salir'), findsOneWidget);

    await tester.tap(find.text('TV de muestra'));
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.text('Señal Demo Uno'), findsOneWidget);

    await tester.pumpWidget(
      MaterialApp(
        theme: AppTheme.dark,
        home: const DemoPlayerScreen(
          item: DemoContentItem(
            title: 'Señal Demo Uno',
            icon: Icons.graphic_eq_rounded,
            colors: [Color(0xFF00BCD4), Color(0xFF1565C0)],
            badge: 'DEMO 01',
          ),
        ),
      ),
    );
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.text('DEMO LOCAL'), findsOneWidget);
    expect(find.text('Pausar'), findsOneWidget);
  });
}
