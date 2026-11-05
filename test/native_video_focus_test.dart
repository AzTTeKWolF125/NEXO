import 'package:nexo_player/widgets/native_player_view.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  testWidgets('Android video is excluded from remote focus traversal',
      (tester) async {
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      SystemChannels.platform_views,
      (call) async => null,
    );
    addTearDown(() => tester.binding.defaultBinaryMessenger
        .setMockMethodCallHandler(SystemChannels.platform_views, null));
    final controls = FocusNode(debugLabel: 'controls');
    addTearDown(controls.dispose);
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
        body: Column(children: [
          const Expanded(child: NativePlayerView()),
          TextButton(
            autofocus: true,
            focusNode: controls,
            onPressed: () {},
            child: const Text('Audio'),
          ),
        ]),
      ),
    ));
    await tester.pumpAndSettle();
    expect(controls.hasPrimaryFocus, isTrue);
    final videoContext = tester.element(find.byType(NativePlayerView));
    final videoNodes = FocusScope.of(videoContext)
        .descendants
        .where((node) => node.debugLabel?.contains('PlatformView(id:') == true);
    expect(videoNodes, isNotEmpty);
    expect(videoNodes.every((node) => !node.canRequestFocus), isTrue);
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowUp);
    await tester.pumpAndSettle();
    expect(controls.hasPrimaryFocus, isTrue);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox());
    await tester.pumpAndSettle();
  }, variant: TargetPlatformVariant.only(TargetPlatform.android));
}
