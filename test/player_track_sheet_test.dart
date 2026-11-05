import 'dart:async';

import 'package:nexo_player/widgets/player_track_sheet.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

List<Map<String, dynamic>> tracks({int count = 100, int selected = 0}) =>
    List.generate(
        count,
        (i) => {
              'id': '$i',
              'displayLabel': 'Español · Pista $i',
              'selected': i == selected
            });

Widget sheet(
        {required Future<void> Function(String?) onSelected,
        int selected = 0,
        bool subtitles = true,
        double scale = 1,
        Future<void> Function(double)? onScale}) =>
    MaterialApp(
        home: Scaffold(
            body: PlayerTrackSheet(
                title: 'Subtítulos',
                tracks: tracks(selected: selected),
                onTrackSelected: onSelected,
                subtitles: subtitles,
                subtitleScale: scale,
                onSubtitleScaleChanged: onScale)));

void main() {
  testWidgets('large text remains navigable without building the whole list',
      (tester) async {
    await tester.binding.setSurfaceSize(const Size(360, 640));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.pumpWidget(MaterialApp(
        home: MediaQuery(
            data: const MediaQueryData(
                size: Size(360, 640), textScaler: TextScaler.linear(1.8)),
            child: Scaffold(
                body: PlayerTrackSheet(
                    title: 'Subtítulos',
                    tracks: tracks(count: 500, selected: 300),
                    subtitles: true,
                    onTrackSelected: (_) async {})))));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('player-track-track-300')).hitTestable(),
        findsOneWidget);
    expect(find.byType(GestureDetector).evaluate().length, lessThan(25));
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('player-track-track-301')).hitTestable(),
        findsOneWidget);
    expect(tester.takeException(), isNull);
  });
  testWidgets(
      'remote traverses 100 tracks, selects twice and never returns to the beginning',
      (tester) async {
    final selected = <String?>[];
    await tester.pumpWidget(
        sheet(onSelected: (id) async => selected.add(id), selected: 38));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('player-track-track-38')).hitTestable(),
        findsOneWidget);
    for (var i = 0; i < 45; i++) {
      await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
      await tester.pump();
    }
    await tester.pumpAndSettle();
    await tester.sendKeyEvent(LogicalKeyboardKey.select);
    await tester.pumpAndSettle();
    expect(selected, ['83']);
    expect(find.byKey(const ValueKey('player-track-track-83')).hitTestable(),
        findsOneWidget);
    // External playback/subtitle updates must not replace the focus owner.
    await tester.pumpWidget(
        sheet(onSelected: (id) async => selected.add(id), selected: 38));
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
    await tester.sendKeyEvent(LogicalKeyboardKey.select);
    await tester.pumpAndSettle();
    expect(selected, ['83', '84']);
    expect(find.byKey(const ValueKey('player-track-track-84')).hitTestable(),
        findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('audio list also handles held arrows beyond lazily built rows',
      (tester) async {
    String? selected;
    await tester.pumpWidget(
        sheet(onSelected: (id) async => selected = id, subtitles: false));
    await tester.pumpAndSettle();
    await tester.sendKeyDownEvent(LogicalKeyboardKey.arrowDown);
    for (var i = 0; i < 30; i++) {
      await tester.sendKeyRepeatEvent(LogicalKeyboardKey.arrowDown);
      await tester.pump();
    }
    await tester.sendKeyUpEvent(LogicalKeyboardKey.arrowDown);
    await tester.pumpAndSettle();
    await tester.sendKeyEvent(LogicalKeyboardKey.select);
    await tester.pumpAndSettle();
    expect(selected, '31');
    expect(find.byKey(const ValueKey('player-track-track-31')).hitTestable(),
        findsOneWidget);
  });

  testWidgets('selection does not close a modal and Back returns to the video',
      (tester) async {
    final selected = <String?>[];
    await tester.pumpWidget(MaterialApp(
        home: Builder(
            builder: (context) => Scaffold(
                body: TextButton(
                    onPressed: () => showModalBottomSheet<void>(
                        context: context,
                        isScrollControlled: true,
                        builder: (_) => PlayerTrackSheet(
                            title: 'Subtítulos',
                            tracks: tracks(),
                            subtitles: true,
                            onTrackSelected: (id) async => selected.add(id))),
                    child: const Text('Video'))))));
    await tester.tap(find.text('Video'));
    await tester.pumpAndSettle();
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
    await tester.sendKeyEvent(LogicalKeyboardKey.select);
    await tester.pumpAndSettle();
    expect(selected, ['1']);
    expect(find.byType(PlayerTrackSheet), findsOneWidget);
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();
    expect(find.byType(PlayerTrackSheet), findsNothing);
    expect(find.text('Video'), findsOneWidget);
  });

  testWidgets(
      'last rapid choice wins, operations are serialized, including after closing',
      (tester) async {
    final calls = <String?>[];
    final first = Completer<void>();
    await tester.pumpWidget(sheet(onSelected: (id) {
      calls.add(id);
      return calls.length == 1 ? first.future : Future<void>.value();
    }));
    await tester.pumpAndSettle();
    await tester.sendKeyEvent(LogicalKeyboardKey.select);
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
    await tester.sendKeyEvent(LogicalKeyboardKey.select);
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
    await tester.sendKeyEvent(LogicalKeyboardKey.select);
    expect(calls, ['0']);
    await tester.pumpWidget(const SizedBox());
    first.complete();
    await tester.pumpAndSettle();
    expect(calls, ['0', '2']);
    expect(tester.takeException(), isNull);
  });

  testWidgets('a failed selection leaves the list navigable', (tester) async {
    var fail = true;
    final calls = <String?>[];
    await tester.pumpWidget(sheet(onSelected: (id) async {
      if (fail) throw StateError('test');
      calls.add(id);
    }));
    await tester.pumpAndSettle();
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
    await tester.sendKeyEvent(LogicalKeyboardKey.select);
    await tester.pumpAndSettle();
    expect(find.textContaining('No se pudo aplicar'), findsOneWidget);
    fail = false;
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowDown);
    await tester.sendKeyEvent(LogicalKeyboardKey.select);
    await tester.pumpAndSettle();
    expect(calls, ['2']);
    expect(find.textContaining('No se pudo aplicar'), findsNothing);
  });

  testWidgets(
      'touch scrolling and size changes preserve the selected row on a small screen',
      (tester) async {
    await tester.binding.setSurfaceSize(const Size(360, 640));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    double? size;
    await tester.pumpWidget(sheet(
        onSelected: (_) async {},
        selected: 99,
        onScale: (v) async => size = v));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('player-track-track-99')).hitTestable(),
        findsOneWidget);
    await tester.drag(
        find.byKey(const ValueKey('player-track-list')), const Offset(0, -250));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('player-track-size-1.5')));
    await tester.pumpAndSettle();
    expect(size, 1.5);
    expect(find.byKey(const ValueKey('player-track-size-1.5')).hitTestable(),
        findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
