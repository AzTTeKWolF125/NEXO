import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:nexo_player/widgets/tv_keyboard_dialog.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  testWidgets(
    'el teclado TV conserva el foco DPAD entre filas y escribe en el campo',
    (tester) async {
      // Un Android TV 1080p con densidad 2x se presenta a Flutter como
      // 960x540. Esta es la geometria que antes cortaba la fila inferior.
      await tester.binding.setSurfaceSize(const Size(960, 540));
      addTearDown(() => tester.binding.setSurfaceSize(null));

      var liveValue = '';
      String? result;
      await tester.pumpWidget(
        MaterialApp(
          home: Builder(
            builder: (context) => Scaffold(
              body: Center(
                child: FilledButton(
                  onPressed: () async {
                    result = await showTvRemoteKeyboard(
                      context,
                      title: 'URL del servidor',
                      initialValue: '',
                      keyboardType: TvKeyboardType.url,
                      obscureText: false,
                      nextAction: true,
                      onChanged: (value) => liveValue = value,
                    );
                  },
                  child: const Text('Abrir teclado'),
                ),
              ),
            ),
          ),
        ),
      );

      await tester.tap(find.text('Abrir teclado'));
      await tester.pumpAndSettle();
      expect(FocusManager.instance.primaryFocus?.debugLabel, 'tv_key_0_0');

      await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
      await tester.sendKeyEvent(LogicalKeyboardKey.select);
      await tester.pump();
      expect(liveValue, '2');
      expect(FocusManager.instance.primaryFocus?.debugLabel, 'tv_key_0_1');

      for (var step = 0; step < 5; step++) {
        await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
      }
      for (var step = 0; step < 20; step++) {
        await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
      }
      await tester.pump();
      expect(FocusManager.instance.primaryFocus?.debugLabel, 'tv_key_5_9');

      await tester.sendKeyEvent(LogicalKeyboardKey.select);
      await tester.pumpAndSettle();
      expect(result, '2');
      expect(find.text('URL del servidor'), findsNothing);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'el teclado TV permite ver y volver a ocultar la contrase\u00f1a',
    (tester) async {
      await tester.binding.setSurfaceSize(const Size(960, 540));
      addTearDown(() => tester.binding.setSurfaceSize(null));

      await tester.pumpWidget(
        MaterialApp(
          home: Builder(
            builder: (context) => Scaffold(
              body: Center(
                child: FilledButton(
                  onPressed: () => showTvRemoteKeyboard(
                    context,
                    title: 'Contrase\u00f1a',
                    initialValue: '',
                    keyboardType: TvKeyboardType.password,
                    obscureText: true,
                    nextAction: false,
                  ),
                  child: const Text('Abrir contrase\u00f1a'),
                ),
              ),
            ),
          ),
        ),
      );

      await tester.tap(find.text('Abrir contrase\u00f1a'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('2'));
      await tester.pump();
      expect(find.text('\u2022|'), findsOneWidget);

      await tester.tap(find.text('VER CLAVE'));
      await tester.pump();
      expect(find.text('2|'), findsOneWidget);
      expect(find.text('Contrase\u00f1a visible'), findsOneWidget);

      await tester.tap(find.text('OCULTAR'));
      await tester.pump();
      expect(find.text('\u2022|'), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );
}
