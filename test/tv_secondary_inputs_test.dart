import 'package:nexo_player/config/device_mode.dart';
import 'package:nexo_player/widgets/common.dart';
import 'package:nexo_player/widgets/tv_controls.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  tearDown(() => DeviceMode.setUiMode(DeviceUiMode.auto));
  for (final search in [true, false]) {
    testWidgets('${search ? 'search' : 'account edit'} uses TV remote keyboard',
        (tester) async {
      DeviceMode.setUiMode(DeviceUiMode.tv);
      await tester.binding.setSurfaceSize(const Size(960, 540));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      final controller = TextEditingController();
      addTearDown(controller.dispose);
      await tester.pumpWidget(MaterialApp(
          home: Scaffold(
              body: Center(
        child: SizedBox(
            width: 600,
            child: search
                ? SearchBar2(controller: controller, hint: 'Buscar prueba')
                : TvInputFieldTile(
                    controller: controller,
                    label: 'Usuario prueba',
                    icon: Icons.person,
                    hint: 'Escribir')),
      ))));
      await tester.tap(find.text(search ? 'Buscar prueba' : 'Escribir'));
      await tester.pumpAndSettle();
      expect(find.byType(EditableText), findsNothing);
      expect(find.text('LIMPIAR'), findsOneWidget);
      await tester.tap(find.text('2'));
      await tester.tap(find.text('LISTO'));
      await tester.pumpAndSettle();
      expect(controller.text, '2');
      expect(tester.takeException(), isNull);
    });
  }

  testWidgets('mobile search still edits the native text field',
      (tester) async {
    DeviceMode.setUiMode(DeviceUiMode.mobile);
    final controller = TextEditingController();
    addTearDown(controller.dispose);
    await tester.pumpWidget(MaterialApp(
        home: Scaffold(
      body: SearchBar2(controller: controller, hint: 'Buscar'),
    )));
    await tester.enterText(find.byType(TextField), 'pelicula');
    expect(controller.text, 'pelicula');
    expect(find.text('LIMPIAR'), findsNothing);
  });
}
