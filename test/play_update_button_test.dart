import 'package:nexo_player/widgets/play_update_button.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const channel = MethodChannel('nexo/play_update');
  final calls = <String>[];
  setUp(() {
    calls.clear();
  });
  tearDown(() {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, null);
  });
  Future<void> open(WidgetTester tester, Map<String, Object> status,
      {bool fail = false}) async {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, (call) async {
      calls.add(call.method);
      if (call.method == 'check') {
        if (fail) throw PlatformException(code: 'unavailable');
        return status;
      }
      return call.method == 'openStore';
    });
    await tester.pumpWidget(
        const MaterialApp(home: Scaffold(body: PlayUpdateButton())));
    await tester.tap(find.text('Buscar actualización'));
    await tester.pumpAndSettle();
  }

  testWidgets('TV delegates update availability to Google Play',
      (tester) async {
    await open(tester,
        {'supported': false, 'installedFromPlay': true, 'available': false});
    expect(calls, ['check', 'openStore']);
  }, variant: TargetPlatformVariant.only(TargetPlatform.android));
  testWidgets('APK installs never pretend to have a Play update',
      (tester) async {
    await open(tester,
        {'supported': false, 'installedFromPlay': false, 'available': false});
    expect(calls, ['check']);
    expect(find.text('Esta versión se instaló mediante APK.'), findsOneWidget);
  }, variant: TargetPlatformVariant.only(TargetPlatform.android));
  testWidgets('available but immediate disallowed opens Play instead',
      (tester) async {
    await open(tester,
        {'supported': true, 'installedFromPlay': true, 'available': true});
    expect(calls, ['check', 'startImmediate', 'openStore']);
  }, variant: TargetPlatformVariant.only(TargetPlatform.android));
  testWidgets('failed checks are not reported as up to date', (tester) async {
    await open(tester, {}, fail: true);
    expect(calls, ['check']);
    expect(find.text('No se pudo consultar Google Play. Intenta nuevamente.'),
        findsOneWidget);
  }, variant: TargetPlatformVariant.only(TargetPlatform.android));
}
