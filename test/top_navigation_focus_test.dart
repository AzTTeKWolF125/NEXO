import 'dart:ui' show PointerDeviceKind;

import 'package:nexo_player/config/device_mode.dart';
import 'package:nexo_player/models/models.dart';
import 'package:nexo_player/theme/app_theme.dart';
import 'package:nexo_player/widgets/common.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

const _account = Account(
    name: 'Perfil prueba',
    baseUrl: 'http://test.example',
    username: 'u',
    password: 'p');

Finder _button(String tooltip) => find.byWidgetPredicate(
    (widget) => widget is IconButton && widget.tooltip == tooltip);

FocusNode _buttonFocus(WidgetTester tester, String tooltip) =>
    Focus.of(tester.element(find
        .descendant(of: _button(tooltip), matching: find.byType(Icon))
        .first));

void _expectFocusStyle(WidgetTester tester, String tooltip) {
  expect(_buttonFocus(tester, tooltip).hasFocus, isTrue);
  final style = tester.widget<IconButton>(_button(tooltip)).style!;
  const focused = {WidgetState.focused};
  expect(style.backgroundColor!.resolve(focused), AppColors.accent);
  expect(style.foregroundColor!.resolve(focused), AppColors.bg);
  expect(style.iconColor!.resolve(focused), AppColors.bg);
  expect(style.side!.resolve(focused)!.color, Colors.white);
  expect(style.side!.resolve(focused)!.width, 2.5);
  final materials = tester.widgetList<Material>(
      find.descendant(of: _button(tooltip), matching: find.byType(Material)));
  expect(
      materials.any((material) =>
          material.color == AppColors.accent &&
          material.shape is OutlinedBorder &&
          (material.shape! as OutlinedBorder).side.color == Colors.white),
      isTrue);
}

void main() {
  testWidgets(
      'remote focus stays cyan from Back to Home to Search after hover exits',
      (tester) async {
    DeviceMode.setUiMode(DeviceUiMode.tv);
    await tester.binding.setSurfaceSize(const Size(960, 540));
    addTearDown(() async {
      DeviceMode.setUiMode(DeviceUiMode.auto);
      await tester.binding.setSurfaceSize(null);
    });
    await tester.pumpWidget(MaterialApp(
      theme: AppTheme.dark,
      home: Scaffold(
        appBar: ContentDetailToolbar(account: _account, onSearch: () {}),
        body: const SizedBox.expand(),
      ),
    ));
    await tester.pumpAndSettle();
    _buttonFocus(tester, 'Atrás').requestFocus();
    await tester.pumpAndSettle();
    _expectFocusStyle(tester, 'Atrás');
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
    await tester.pumpAndSettle();
    _expectFocusStyle(tester, 'Inicio');
    expect(_buttonFocus(tester, 'Atrás').hasFocus, isFalse);
    await tester.sendKeyEvent(LogicalKeyboardKey.arrowRight);
    await tester.pumpAndSettle();
    _expectFocusStyle(tester, 'Buscar contenido');
    final mouse = await tester.createGesture(kind: PointerDeviceKind.mouse);
    await mouse.addPointer(location: const Offset(20, 200));
    await mouse.moveTo(tester.getCenter(_button('Inicio')));
    await tester.pumpAndSettle();
    await mouse.moveTo(const Offset(20, 200));
    await tester.pumpAndSettle();
    _expectFocusStyle(tester, 'Buscar contenido');
    await mouse.removePointer();
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('top actions retain 48dp targets and fit a narrow phone',
      (tester) async {
    DeviceMode.setUiMode(DeviceUiMode.mobile);
    await tester.binding.setSurfaceSize(const Size(320, 640));
    addTearDown(() async {
      DeviceMode.setUiMode(DeviceUiMode.auto);
      await tester.binding.setSurfaceSize(null);
    });
    await tester.pumpWidget(MaterialApp(
        theme: AppTheme.dark,
        home: Scaffold(
          appBar: ContentDetailToolbar(account: _account, onSearch: () {}),
        )));
    await tester.pumpAndSettle();
    for (final tooltip in [
      'Atrás',
      'Inicio',
      'Buscar contenido',
      'Perfil: Perfil prueba'
    ]) {
      final size = tester.getSize(_button(tooltip));
      expect(size.width, greaterThanOrEqualTo(48));
      expect(size.height, greaterThanOrEqualTo(48));
    }
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox());
  });
}
