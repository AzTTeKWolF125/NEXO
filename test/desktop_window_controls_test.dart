import 'package:nexo_player/services/desktop_window_service.dart';
import 'package:nexo_player/widgets/desktop_window_controls.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final calls = <bool>[];
  setUp(() {
    debugDefaultTargetPlatformOverride = TargetPlatform.windows;
    DesktopWindowService.fullscreen.value = false;
    calls.clear();
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(DesktopWindowService.channel, (call) async {
      expect(call.method, 'setFullscreen');
      calls.add(call.arguments as bool);
      return call.arguments;
    });
  });
  tearDown(() {
    debugDefaultTargetPlatformOverride = null;
    DesktopWindowService.fullscreen.value = false;
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(DesktopWindowService.channel, null);
  });
  testWidgets('F11 enters fullscreen and Esc restores without leaving playback',
      (tester) async {
    var backCalls = 0;
    await tester.pumpWidget(MaterialApp(
        home: DesktopWindowControls(
            child: Focus(
                autofocus: true,
                onKeyEvent: (_, event) {
                  if (event.logicalKey == LogicalKeyboardKey.escape) {
                    backCalls++;
                  }
                  return KeyEventResult.ignored;
                },
                child: const Text('Player')))));
    await tester.pump();
    await tester.sendKeyEvent(LogicalKeyboardKey.f11);
    await tester.pump();
    expect(DesktopWindowService.fullscreen.value, isTrue);
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pump();
    expect(calls, [true, false]);
    expect(backCalls, 0);
    await tester.pumpWidget(const SizedBox());
    debugDefaultTargetPlatformOverride = null;
  });
}
