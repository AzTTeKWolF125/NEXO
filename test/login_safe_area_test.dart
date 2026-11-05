import 'package:nexo_player/config/device_mode.dart';
import 'package:nexo_player/screens/login_screen.dart';
import 'package:nexo_player/state/app_state.dart';
import 'package:nexo_player/theme/app_theme.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

const _phoneSize = Size(390, 600);
const _phoneInsets = EdgeInsets.only(top: 56, bottom: 48);

Future<ValueNotifier<double>> _mount(WidgetTester tester,
    {Size size = _phoneSize,
    EdgeInsets insets = _phoneInsets,
    bool tv = false}) async {
  SharedPreferences.setMockInitialValues({});
  DeviceMode.setUiMode(tv ? DeviceUiMode.tv : DeviceUiMode.mobile);
  final state = AppState();
  final keyboard = ValueNotifier<double>(0);
  await tester.binding.setSurfaceSize(size);
  addTearDown(() async {
    await tester.pumpWidget(const SizedBox());
    state.dispose();
    keyboard.dispose();
    DeviceMode.setUiMode(DeviceUiMode.auto);
    await tester.binding.setSurfaceSize(null);
  });
  await tester.pumpWidget(ChangeNotifierProvider<AppState>.value(
      value: state,
      child: MaterialApp(
          theme: AppTheme.dark,
          builder: (context, child) => ValueListenableBuilder<double>(
              valueListenable: keyboard,
              builder: (_, height, __) => MediaQuery(
                  data: MediaQuery.of(context).copyWith(
                      padding: insets.copyWith(
                          bottom: height > 0 ? 0 : insets.bottom),
                      viewPadding: insets,
                      viewInsets: EdgeInsets.only(bottom: height),
                      textScaler: const TextScaler.linear(1.3)),
                  child: child!)),
          home: const LoginScreen())));
  await tester.pumpAndSettle();
  return keyboard;
}

Future<void> _scrollToEnd(WidgetTester tester) async {
  final scroll = tester.state<ScrollableState>(find
      .descendant(
          of: find.byType(SingleChildScrollView).first,
          matching: find.byType(Scrollable))
      .first);
  scroll.position.jumpTo(scroll.position.maxScrollExtent);
  await tester.pumpAndSettle();
}

void main() {
  final variant = TargetPlatformVariant.only(TargetPlatform.android);

  testWidgets(
      'phone login keeps branding and actionable mode controls clear of cutout and navigation',
      (tester) async {
    await _mount(tester);
    expect(tester.getRect(find.byType(Image).first).top,
        greaterThanOrEqualTo(_phoneInsets.top));
    final viewport = tester.getRect(find.byType(SingleChildScrollView).first);
    expect(viewport.top, greaterThanOrEqualTo(_phoneInsets.top));
    expect(viewport.bottom,
        lessThanOrEqualTo(_phoneSize.height - _phoneInsets.bottom));
    await _scrollToEnd(tester);
    final mode = tester.getRect(find
        .ancestor(of: find.text('Celular'), matching: find.byType(InkWell))
        .first);
    expect(mode.bottom,
        lessThanOrEqualTo(_phoneSize.height - _phoneInsets.bottom));
    expect(tester.takeException(), isNull);
  }, variant: variant);

  testWidgets(
      'phone login form remains scrollable above a keyboard without submitting credentials',
      (tester) async {
    final keyboard = await _mount(tester);
    await tester.ensureVisible(find.text('M3U List'));
    await tester.tap(find.text('M3U List'));
    await tester.pumpAndSettle();
    expect(find.text('URL M3U'), findsOneWidget);
    keyboard.value = 260;
    await tester.pumpAndSettle();
    await _scrollToEnd(tester);
    final button =
        tester.getRect(find.widgetWithText(OutlinedButton, 'Borrar datos'));
    expect(
        button.bottom, lessThanOrEqualTo(_phoneSize.height - keyboard.value));
    expect(button.top, greaterThanOrEqualTo(_phoneInsets.top));
    expect(find.text('Conectar'), findsOneWidget);
    expect(tester.takeException(), isNull);
  }, variant: variant);

  testWidgets(
      'zero-inset TV login preserves its full viewport and existing scroll padding',
      (tester) async {
    await _mount(tester,
        size: const Size(1280, 720), insets: EdgeInsets.zero, tv: true);
    final align = find.byWidgetPredicate(
        (widget) => widget is Align && widget.alignment == Alignment.topRight);
    expect(tester.getRect(align), const Rect.fromLTWH(0, 0, 1280, 720));
    expect(
        tester
            .widget<SingleChildScrollView>(
                find.byType(SingleChildScrollView).first)
            .padding,
        const EdgeInsets.fromLTRB(24, 18, 78, 18));
    expect(tester.takeException(), isNull);
  }, variant: variant);

  for (final tv in [false, true]) {
    testWidgets(
        'unconfigured private access shows an editable server on ${tv ? 'TV' : 'phone'}',
        (tester) async {
      await _mount(tester,
          size: tv ? const Size(1280, 720) : _phoneSize,
          insets: tv ? EdgeInsets.zero : _phoneInsets,
          tv: tv);
      final privateAccess = find.text('ACCESO PRIVADO');
      await tester.ensureVisible(privateAccess);
      await tester.tap(privateAccess);
      await tester.pumpAndSettle();

      expect(find.text('URL del servidor'), findsOneWidget);
      expect(tester.takeException(), isNull);
    }, variant: variant);
  }
}
