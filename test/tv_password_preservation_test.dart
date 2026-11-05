import 'package:nexo_player/config/device_mode.dart';
import 'package:nexo_player/widgets/tv_controls.dart';
import 'package:nexo_player/widgets/tv_keyboard_dialog.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const channel = MethodChannel('nexo/keyboard');
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;

  setUp(() {
    messenger.setMockMethodCallHandler(channel, (_) async => null);
  });
  tearDown(() {
    debugDefaultTargetPlatformOverride = null;
    DeviceMode.setUiMode(DeviceUiMode.auto);
    messenger.setMockMethodCallHandler(channel, null);
  });

  Future<void> mountTile(WidgetTester tester, TextEditingController controller,
      {bool obscure = false, bool preserve = false}) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.android;
    DeviceMode.setUiMode(DeviceUiMode.tv);
    await tester.binding.setSurfaceSize(const Size(960, 540));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.pumpWidget(MaterialApp(
        home: Scaffold(
            body: Center(
      child: SizedBox(
          width: 600,
          child: TvInputFieldTile(
            controller: controller,
            label: 'Campo de prueba',
            hint: 'Escribir',
            icon: Icons.lock_outline,
            obscureText: obscure,
            preserveWhitespace: preserve,
          )),
    ))));
    await tester.tap(find.text('Campo de prueba'));
    await tester.pumpAndSettle();
  }

  Future<void> enterSpacedValue(WidgetTester tester) async {
    await tester.tap(find.text('LIMPIAR'));
    await tester.tap(find.text('ESPACIO'));
    await tester.tap(find.text('x'));
    await tester.tap(find.text('.'));
    await tester.tap(find.text('ESPACIO'));
  }

  Future<void> finish(WidgetTester tester) async {
    await tester.pumpWidget(const SizedBox());
    debugDefaultTargetPlatformOverride = null;
  }

  for (final obscure in [true, false]) {
    testWidgets(
        'TV ${obscure ? 'hidden' : 'revealed'} password keeps leading and trailing spaces',
        (tester) async {
      final controller = TextEditingController(text: ' old. ');
      addTearDown(controller.dispose);
      await mountTile(tester, controller, obscure: obscure, preserve: true);
      await enterSpacedValue(tester);
      await tester.tap(find.text('LISTO'));
      await tester.pumpAndSettle();
      expect(controller.text, ' x. ');
      expect(tester.takeException(), isNull);
      await finish(tester);
    });
  }

  testWidgets('ordinary TV fields retain their existing trimming behavior',
      (tester) async {
    final controller = TextEditingController();
    addTearDown(controller.dispose);
    await mountTile(tester, controller);
    await enterSpacedValue(tester);
    await tester.tap(find.text('LISTO'));
    await tester.pumpAndSettle();
    expect(controller.text, 'x.');
    await finish(tester);
  });

  testWidgets(
      'cancelling password editing preserves the complete original value',
      (tester) async {
    final controller = TextEditingController(text: ' original. ');
    addTearDown(controller.dispose);
    await mountTile(tester, controller, preserve: true);
    await enterSpacedValue(tester);
    await tester.tap(find.text('CANCELAR'));
    await tester.pumpAndSettle();
    expect(controller.text, ' original. ');
    await finish(tester);
  });

  testWidgets(
      'Flutter fallback preserves password whitespace even when revealed',
      (tester) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.windows;
    DeviceMode.setUiMode(DeviceUiMode.mobile);
    String? result;
    await tester.pumpWidget(MaterialApp(
        home: Builder(
            builder: (context) => Scaffold(
                  body: FilledButton(
                      onPressed: () async {
                        result = await showTvKeyboardDialog(context,
                            title: 'Password',
                            initialValue: '',
                            keyboardType: TvKeyboardType.password,
                            obscureText: false);
                      },
                      child: const Text('Open')),
                ))));
    await tester.tap(find.text('Open'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField), ' value. ');
    await tester.tap(find.text('Listo'));
    await tester.pumpAndSettle();
    expect(result, ' value. ');
    await finish(tester);
  });

  testWidgets(
      'Android native editing receives preservation for password type and revealed fields',
      (tester) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.android;
    DeviceMode.setUiMode(DeviceUiMode.mobile);
    final calls = <MethodCall>[];
    messenger.setMockMethodCallHandler(channel, (call) async {
      calls.add(call);
      return call.method == 'editText' ? ' native. ' : null;
    });
    for (final typedPassword in [true, false]) {
      String? result;
      await tester.pumpWidget(MaterialApp(
          home: Builder(
              builder: (context) => Scaffold(
                    body: FilledButton(
                        onPressed: () async {
                          result = await showTvKeyboardDialog(context,
                              title: 'Password',
                              initialValue: '',
                              keyboardType: typedPassword
                                  ? TvKeyboardType.password
                                  : TvKeyboardType.text,
                              obscureText: false,
                              preserveWhitespace: !typedPassword);
                        },
                        child: const Text('Open')),
                  ))));
      await tester.tap(find.text('Open'));
      await tester.pumpAndSettle();
      expect(result, ' native. ');
      expect((calls.last.arguments as Map)['preserveWhitespace'], isTrue);
      await tester.pumpWidget(const SizedBox());
    }
    expect(calls.where((call) => call.method == 'editText'), hasLength(2));
    debugDefaultTargetPlatformOverride = null;
  });
}
