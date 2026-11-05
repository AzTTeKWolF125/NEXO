import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../config/device_mode.dart';
import '../services/native_keyboard_service.dart';
import '../theme/app_theme.dart';

enum TvKeyboardType { text, url, password, search }

/// Teclado propio para controles DPAD.
///
/// Los teclados flotantes de algunos Google TV no reciben las flechas cuando
/// el editor pertenece a un TextField de Flutter: Android entrega esos eventos
/// al cursor del campo. Este teclado mantiene la edicion dentro de la misma
/// interfaz y cada tecla es un foco Flutter real, por lo que funciona igual con
/// DPAD, teclado fisico, TV box y controles Bluetooth.
Future<String?> showTvRemoteKeyboard(
  BuildContext context, {
  required String title,
  required String initialValue,
  required TvKeyboardType keyboardType,
  required bool obscureText,
  required bool nextAction,
  ValueChanged<String>? onChanged,
}) {
  return showGeneralDialog<String>(
    context: context,
    barrierDismissible: false,
    barrierLabel: 'Teclado para TV',
    barrierColor: Colors.black.withValues(alpha: 0.46),
    transitionDuration: const Duration(milliseconds: 120),
    pageBuilder: (_, __, ___) => _TvRemoteKeyboardOverlay(
      title: title,
      initialValue: initialValue,
      keyboardType: keyboardType,
      obscureText: obscureText,
      nextAction: nextAction,
      onChanged: onChanged,
    ),
    transitionBuilder: (_, animation, __, child) => FadeTransition(
      opacity: animation,
      child: child,
    ),
  );
}

enum _RemoteKeyAction {
  input,
  backspace,
  caps,
  symbols,
  space,
  clear,
  toggleVisibility,
  cancel,
  done,
}

class _RemoteKeySpec {
  final String label;
  final String value;
  final _RemoteKeyAction action;
  final int flex;

  const _RemoteKeySpec(
    this.label, {
    this.value = '',
    this.action = _RemoteKeyAction.input,
    this.flex = 1,
  });
}

class _TvRemoteKeyboardOverlay extends StatefulWidget {
  final String title;
  final String initialValue;
  final TvKeyboardType keyboardType;
  final bool obscureText;
  final bool nextAction;
  final ValueChanged<String>? onChanged;

  const _TvRemoteKeyboardOverlay({
    required this.title,
    required this.initialValue,
    required this.keyboardType,
    required this.obscureText,
    required this.nextAction,
    required this.onChanged,
  });

  @override
  State<_TvRemoteKeyboardOverlay> createState() =>
      _TvRemoteKeyboardOverlayState();
}

class _TvRemoteKeyboardOverlayState extends State<_TvRemoteKeyboardOverlay> {
  late String _value;
  late final List<List<FocusNode>> _keyFocusNodes;
  bool _uppercase = false;
  bool _symbols = false;
  late bool _obscureValue;

  @override
  void initState() {
    super.initState();
    _value = widget.initialValue;
    _obscureValue = widget.obscureText;
    _keyFocusNodes = List.generate(
      6,
      (row) => List.generate(
        10,
        (column) => FocusNode(debugLabel: 'tv_key_${row}_$column'),
      ),
    );
  }

  @override
  void dispose() {
    for (final row in _keyFocusNodes) {
      for (final node in row) {
        node.dispose();
      }
    }
    super.dispose();
  }

  List<_RemoteKeySpec> _characters(String characters) => characters.characters
      .map((character) => _RemoteKeySpec(character, value: character))
      .toList(growable: false);

  List<List<_RemoteKeySpec>> get _rows {
    final doneLabel = widget.nextAction ? 'SIGUIENTE' : 'LISTO';
    final actionRow = <_RemoteKeySpec>[
      _RemoteKeySpec(
        _symbols ? 'ABC' : '123#+',
        action: _RemoteKeyAction.symbols,
        flex: 2,
      ),
      if (widget.keyboardType == TvKeyboardType.password)
        _RemoteKeySpec(
          _obscureValue ? 'VER CLAVE' : 'OCULTAR',
          action: _RemoteKeyAction.toggleVisibility,
          flex: 3,
        )
      else ...[
        const _RemoteKeySpec('@', value: '@'),
        const _RemoteKeySpec('/', value: '/'),
        const _RemoteKeySpec(':', value: ':'),
      ],
      const _RemoteKeySpec(
        'ESPACIO',
        action: _RemoteKeyAction.space,
        flex: 4,
      ),
      const _RemoteKeySpec('-', value: '-'),
      const _RemoteKeySpec('_', value: '_'),
      const _RemoteKeySpec(
        'LIMPIAR',
        action: _RemoteKeyAction.clear,
        flex: 2,
      ),
      const _RemoteKeySpec(
        'CANCELAR',
        action: _RemoteKeyAction.cancel,
        flex: 2,
      ),
      _RemoteKeySpec(
        doneLabel,
        action: _RemoteKeyAction.done,
        flex: 3,
      ),
    ];

    if (_symbols) {
      return [
        _characters('1234567890'),
        _characters(r'!@#$%^&*()'),
        _characters(r'-_=+[]{}\|'),
        _characters(';:\'",.<>/?'),
        actionRow,
      ];
    }

    final firstLetters = _uppercase ? 'QWERTYUIOP' : 'qwertyuiop';
    final secondLetters = _uppercase ? 'ASDFGHJKLÑ' : 'asdfghjklñ';
    final thirdLetters = _uppercase ? 'ZXCVBNM' : 'zxcvbnm';
    final fourthRow = <_RemoteKeySpec>[
      _RemoteKeySpec(
        _uppercase ? '⇩' : '⇧',
        action: _RemoteKeyAction.caps,
      ),
      ..._characters(thirdLetters),
      const _RemoteKeySpec('.', value: '.'),
      const _RemoteKeySpec(
        '⌫',
        action: _RemoteKeyAction.backspace,
      ),
    ];

    return [
      _characters('1234567890'),
      _characters(firstLetters),
      _characters(secondLetters),
      fourthRow,
      if (widget.keyboardType == TvKeyboardType.url)
        const [
          _RemoteKeySpec('http://', value: 'http://', flex: 2),
          _RemoteKeySpec('https://', value: 'https://', flex: 2),
          _RemoteKeySpec('.com', value: '.com', flex: 2),
          _RemoteKeySpec('.tv', value: '.tv', flex: 2),
          _RemoteKeySpec('www.', value: 'www.', flex: 2),
        ],
      actionRow,
    ];
  }

  void _setValue(String value) {
    if (value.length > 512) return;
    setState(() => _value = value);
    widget.onChanged?.call(value);
  }

  void _handleKey(_RemoteKeySpec key) {
    switch (key.action) {
      case _RemoteKeyAction.input:
        _setValue('$_value${key.value}');
      case _RemoteKeyAction.backspace:
        if (_value.isNotEmpty) {
          final characters = _value.characters;
          _setValue(characters.take(characters.length - 1).toString());
        }
      case _RemoteKeyAction.caps:
        setState(() => _uppercase = !_uppercase);
      case _RemoteKeyAction.symbols:
        setState(() => _symbols = !_symbols);
        // El modo de símbolos tiene una fila menos cuando el teclado es URL.
        // Devuelve el foco a la misma acción en su nueva fila para que nunca
        // quede apuntando a un widget que acaba de desaparecer.
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (!mounted) return;
          final actionRow = _rows.length - 1;
          _keyFocusNodes[actionRow][0].requestFocus();
        });
      case _RemoteKeyAction.space:
        _setValue('$_value ');
      case _RemoteKeyAction.clear:
        _setValue('');
      case _RemoteKeyAction.toggleVisibility:
        setState(() => _obscureValue = !_obscureValue);
      case _RemoteKeyAction.cancel:
        Navigator.of(context).pop();
      case _RemoteKeyAction.done:
        Navigator.of(context).pop(_value);
    }
  }

  double _horizontalCenter(List<_RemoteKeySpec> row, int index) {
    final totalFlex = row.fold<int>(0, (total, key) => total + key.flex);
    var before = 0;
    for (var i = 0; i < index; i++) {
      before += row[i].flex;
    }
    return (before + (row[index].flex / 2)) / totalFlex;
  }

  int _nearestKeyIndex(
    List<_RemoteKeySpec> row,
    double horizontalCenter,
  ) {
    var nearest = 0;
    var nearestDistance = double.infinity;
    for (var index = 0; index < row.length; index++) {
      final distance = (_horizontalCenter(row, index) - horizontalCenter).abs();
      if (distance < nearestDistance) {
        nearestDistance = distance;
        nearest = index;
      }
    }
    return nearest;
  }

  void _moveFocus(
    int rowIndex,
    int keyIndex,
    LogicalKeyboardKey key,
  ) {
    final rows = _rows;
    var targetRow = rowIndex;
    var targetKey = keyIndex;

    if (key == LogicalKeyboardKey.arrowLeft) {
      targetKey = (keyIndex - 1).clamp(0, rows[rowIndex].length - 1);
    } else if (key == LogicalKeyboardKey.arrowRight) {
      targetKey = (keyIndex + 1).clamp(0, rows[rowIndex].length - 1);
    } else if (key == LogicalKeyboardKey.arrowUp ||
        key == LogicalKeyboardKey.arrowDown) {
      final delta = key == LogicalKeyboardKey.arrowUp ? -1 : 1;
      targetRow = (rowIndex + delta).clamp(0, rows.length - 1);
      final center = _horizontalCenter(rows[rowIndex], keyIndex);
      targetKey = _nearestKeyIndex(rows[targetRow], center);
    } else {
      return;
    }

    _keyFocusNodes[targetRow][targetKey].requestFocus();
  }

  KeyEventResult _handlePhysicalKey(FocusNode _, KeyEvent event) {
    if (event is! KeyDownEvent && event is! KeyRepeatEvent) {
      return KeyEventResult.ignored;
    }
    final key = event.logicalKey;
    if (key == LogicalKeyboardKey.backspace ||
        key == LogicalKeyboardKey.delete) {
      _handleKey(
        const _RemoteKeySpec(
          '⌫',
          action: _RemoteKeyAction.backspace,
        ),
      );
      return KeyEventResult.handled;
    }
    final character = event.character;
    if (character != null &&
        character.isNotEmpty &&
        character.runes.every((rune) => rune >= 32)) {
      _setValue('$_value$character');
      return KeyEventResult.handled;
    }
    return KeyEventResult.ignored;
  }

  @override
  Widget build(BuildContext context) {
    final rows = _rows;
    final screen = MediaQuery.sizeOf(context);
    // Android TV suele exponer 1080p como un lienzo logico de 960x540 (2x).
    // Seis filas de 48 dp no caben dentro del 72 % disponible y cortaban la
    // fila de acciones. Mantener las teclas un poco mas compactas en alturas
    // logicas pequenas conserva un blanco grande para DPAD y evita overflow
    // tanto en 720p como en 1080p; celulares no usan este teclado.
    final compactLayout = screen.height <= 600;
    final keyHeight = compactLayout ? 42.0 : 48.0;
    final rowSpacing = compactLayout ? 5.0 : 6.0;
    final visibleValue = _obscureValue
        ? List.filled(_value.characters.length, '\u2022').join()
        : _value;
    return Material(
      type: MaterialType.transparency,
      child: SafeArea(
        child: Align(
          alignment: Alignment.bottomCenter,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(18, 12, 18, 18),
            child: ConstrainedBox(
              constraints: BoxConstraints(
                maxWidth: 1040,
                maxHeight: screen.height * 0.72,
              ),
              child: Focus(
                canRequestFocus: false,
                skipTraversal: true,
                onKeyEvent: _handlePhysicalKey,
                child: Container(
                  padding: const EdgeInsets.fromLTRB(16, 12, 16, 16),
                  decoration: BoxDecoration(
                    color: AppColors.surface,
                    borderRadius: BorderRadius.circular(20),
                    border: Border.all(
                      color: AppColors.accent.withValues(alpha: 0.72),
                      width: 1.2,
                    ),
                    boxShadow: [
                      BoxShadow(
                        color: Colors.black.withValues(alpha: 0.55),
                        blurRadius: 28,
                        spreadRadius: 3,
                      ),
                    ],
                  ),
                  child: FocusTraversalGroup(
                    policy: ReadingOrderTraversalPolicy(),
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Row(
                          children: [
                            const Icon(
                              Icons.keyboard_alt_outlined,
                              color: AppColors.accent,
                              size: 22,
                            ),
                            const SizedBox(width: 10),
                            Expanded(
                              child: Text(
                                widget.title,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: const TextStyle(
                                  color: AppColors.textPrimary,
                                  fontSize: 16,
                                  fontWeight: FontWeight.w800,
                                ),
                              ),
                            ),
                            Text(
                              _obscureValue
                                  ? '${_value.length} caracteres'
                                  : widget.keyboardType ==
                                          TvKeyboardType.password
                                      ? 'Contrase\u00f1a visible'
                                      : 'Flechas + OK',
                              style: const TextStyle(
                                color: AppColors.textSecondary,
                                fontSize: 11.5,
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 8),
                        Container(
                          width: double.infinity,
                          height: 38,
                          alignment: Alignment.centerLeft,
                          padding: const EdgeInsets.symmetric(horizontal: 12),
                          decoration: BoxDecoration(
                            color: AppColors.accentBg,
                            borderRadius: BorderRadius.circular(9),
                            border: Border.all(
                              color: AppColors.accent.withValues(alpha: 0.42),
                            ),
                          ),
                          child: Text(
                            visibleValue.isEmpty
                                ? 'Escribe aqui...'
                                : '$visibleValue|',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              color: visibleValue.isEmpty
                                  ? AppColors.textHint
                                  : AppColors.textPrimary,
                              fontSize: 14,
                              fontWeight: FontWeight.w700,
                              letterSpacing: _obscureValue ? 2 : 0.2,
                            ),
                          ),
                        ),
                        const SizedBox(height: 10),
                        for (var rowIndex = 0;
                            rowIndex < rows.length;
                            rowIndex++) ...[
                          SizedBox(
                            height: keyHeight,
                            child: Row(
                              children: [
                                for (var keyIndex = 0;
                                    keyIndex < rows[rowIndex].length;
                                    keyIndex++) ...[
                                  Expanded(
                                    flex: rows[rowIndex][keyIndex].flex,
                                    child: _TvRemoteKeyboardKey(
                                      spec: rows[rowIndex][keyIndex],
                                      focusNode: _keyFocusNodes[rowIndex]
                                          [keyIndex],
                                      autofocus: rowIndex == 0 && keyIndex == 0,
                                      onPressed: () =>
                                          _handleKey(rows[rowIndex][keyIndex]),
                                      onNavigate: (key) => _moveFocus(
                                        rowIndex,
                                        keyIndex,
                                        key,
                                      ),
                                    ),
                                  ),
                                  if (keyIndex != rows[rowIndex].length - 1)
                                    const SizedBox(width: 6),
                                ],
                              ],
                            ),
                          ),
                          if (rowIndex != rows.length - 1)
                            SizedBox(height: rowSpacing),
                        ],
                      ],
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _TvRemoteKeyboardKey extends StatefulWidget {
  final _RemoteKeySpec spec;
  final FocusNode focusNode;
  final bool autofocus;
  final VoidCallback onPressed;
  final ValueChanged<LogicalKeyboardKey> onNavigate;

  const _TvRemoteKeyboardKey({
    required this.spec,
    required this.focusNode,
    required this.autofocus,
    required this.onPressed,
    required this.onNavigate,
  });

  @override
  State<_TvRemoteKeyboardKey> createState() => _TvRemoteKeyboardKeyState();
}

class _TvRemoteKeyboardKeyState extends State<_TvRemoteKeyboardKey> {
  bool _focused = false;

  bool _isConfirm(LogicalKeyboardKey key) =>
      key == LogicalKeyboardKey.enter ||
      key == LogicalKeyboardKey.numpadEnter ||
      key == LogicalKeyboardKey.select ||
      key == LogicalKeyboardKey.space;

  KeyEventResult _handleKey(FocusNode _, KeyEvent event) {
    final key = event.logicalKey;
    if (_isConfirm(key)) {
      if (event is KeyDownEvent) widget.onPressed();
      return KeyEventResult.handled;
    }
    if (event is! KeyDownEvent && event is! KeyRepeatEvent) {
      return KeyEventResult.ignored;
    }
    final isArrow = key == LogicalKeyboardKey.arrowUp ||
        key == LogicalKeyboardKey.arrowDown ||
        key == LogicalKeyboardKey.arrowLeft ||
        key == LogicalKeyboardKey.arrowRight;
    if (!isArrow) return KeyEventResult.ignored;
    widget.onNavigate(key);
    return KeyEventResult.handled;
  }

  @override
  Widget build(BuildContext context) {
    final isPrimary = widget.spec.action == _RemoteKeyAction.done;
    final isDanger = widget.spec.action == _RemoteKeyAction.cancel ||
        widget.spec.action == _RemoteKeyAction.clear;
    return Focus(
      focusNode: widget.focusNode,
      autofocus: widget.autofocus,
      onFocusChange: (focused) {
        if (mounted) setState(() => _focused = focused);
      },
      onKeyEvent: _handleKey,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: widget.onPressed,
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 90),
          alignment: Alignment.center,
          decoration: BoxDecoration(
            color: _focused
                ? Colors.white
                : isPrimary
                    ? AppColors.accent
                    : AppColors.cardHover,
            borderRadius: BorderRadius.circular(10),
            border: Border.all(
              color: _focused
                  ? Colors.white
                  : isDanger
                      ? AppColors.warning.withValues(alpha: 0.65)
                      : AppColors.border,
              width: _focused ? 2 : 0.8,
            ),
            boxShadow: _focused
                ? [
                    BoxShadow(
                      color: AppColors.accent.withValues(alpha: 0.42),
                      blurRadius: 16,
                      spreadRadius: 2,
                    ),
                  ]
                : null,
          ),
          child: Text(
            widget.spec.label,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
              color: _focused || isPrimary
                  ? Colors.black
                  : isDanger
                      ? AppColors.warning
                      : AppColors.textPrimary,
              fontSize: widget.spec.label.length > 5 ? 10.5 : 17,
              fontWeight: FontWeight.w800,
            ),
          ),
        ),
      ),
    );
  }
}

Future<String?> showTvKeyboardDialog(
  BuildContext context, {
  required String title,
  required String initialValue,
  String hint = '',
  TvKeyboardType keyboardType = TvKeyboardType.text,
  bool obscureText = false,
  bool preserveWhitespace = false,
  String? imeAction,
}) async {
  final preserveResult = preserveWhitespace ||
      obscureText ||
      keyboardType == TvKeyboardType.password;
  if (DeviceMode.isTv(context)) {
    await SystemChannels.textInput.invokeMethod<void>('TextInput.hide');
    if (!context.mounted) return null;
    return showTvRemoteKeyboard(
      context,
      title: title,
      initialValue: initialValue,
      keyboardType: keyboardType,
      obscureText: obscureText,
      nextAction: false,
    );
  }
  if (!kIsWeb && defaultTargetPlatform == TargetPlatform.android) {
    try {
      return await NativeKeyboardService.editText(
        title: title,
        initialValue: initialValue,
        hint: hint,
        keyboardType: keyboardType.name,
        obscureText: obscureText,
        preserveWhitespace: preserveResult,
        imeAction: imeAction ??
            (keyboardType == TvKeyboardType.search ? 'search' : 'done'),
      );
    } catch (_) {
      // Fallback for non-standard Android runtimes where the native channel is unavailable.
    }
  }

  return showDialog<String>(
    context: context,
    barrierDismissible: false,
    builder: (_) => _TvNativeInputDialog(
      title: title,
      initialValue: initialValue,
      hint: hint,
      keyboardType: keyboardType,
      obscureText: obscureText,
      preserveWhitespace: preserveResult,
    ),
  );
}

class _TvNativeInputDialog extends StatefulWidget {
  final String title;
  final String initialValue;
  final String hint;
  final TvKeyboardType keyboardType;
  final bool obscureText;
  final bool preserveWhitespace;

  const _TvNativeInputDialog({
    required this.title,
    required this.initialValue,
    required this.hint,
    required this.keyboardType,
    required this.obscureText,
    required this.preserveWhitespace,
  });

  @override
  State<_TvNativeInputDialog> createState() => _TvNativeInputDialogState();
}

class _TvNativeInputDialogState extends State<_TvNativeInputDialog> {
  late final TextEditingController _controller;
  late final FocusNode _inputFocusNode;
  late bool _obscureValue;
  Timer? _keyboardTimer;

  @override
  void initState() {
    super.initState();
    _obscureValue = widget.obscureText;
    _controller = TextEditingController(text: widget.initialValue);
    _controller.selection = TextSelection.collapsed(
      offset: _controller.text.length,
    );
    _inputFocusNode = FocusNode(debugLabel: 'tv_native_text_input');
    WidgetsBinding.instance.addPostFrameCallback((_) => _openNativeKeyboard());
  }

  @override
  void dispose() {
    _keyboardTimer?.cancel();
    _inputFocusNode.dispose();
    _controller.dispose();
    super.dispose();
  }

  TextInputType get _textInputType {
    switch (widget.keyboardType) {
      case TvKeyboardType.url:
        return TextInputType.url;
      case TvKeyboardType.password:
        return TextInputType.visiblePassword;
      case TvKeyboardType.search:
        return TextInputType.text;
      case TvKeyboardType.text:
        return TextInputType.text;
    }
  }

  TextInputAction get _textInputAction {
    switch (widget.keyboardType) {
      case TvKeyboardType.search:
        return TextInputAction.search;
      case TvKeyboardType.text:
      case TvKeyboardType.url:
      case TvKeyboardType.password:
        return TextInputAction.done;
    }
  }

  void _openNativeKeyboard() {
    if (!mounted) return;
    _inputFocusNode.requestFocus();
    NativeKeyboardService.show();

    // Some Android TV keyboards need a second request after the dialog settles.
    _keyboardTimer?.cancel();
    _keyboardTimer = Timer(const Duration(milliseconds: 350), () {
      if (!mounted) return;
      _inputFocusNode.requestFocus();
      NativeKeyboardService.show();
    });
  }

  void _submit() {
    Navigator.of(context).pop(
        widget.preserveWhitespace ? _controller.text : _controller.text.trim());
  }

  void _cancel() {
    Navigator.of(context).pop();
  }

  @override
  Widget build(BuildContext context) {
    return Dialog(
      backgroundColor: AppColors.card,
      insetPadding: const EdgeInsets.symmetric(horizontal: 22, vertical: 24),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(18)),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 680),
        child: Padding(
          padding: const EdgeInsets.all(20),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                widget.title,
                style: const TextStyle(
                  color: AppColors.textPrimary,
                  fontSize: 20,
                  fontWeight: FontWeight.w800,
                ),
              ),
              const SizedBox(height: 8),
              const Text(
                'Usa el teclado nativo de tu Android TV. Pulsa Listo para guardar.',
                style: TextStyle(
                  color: AppColors.textSecondary,
                  fontSize: 12,
                  fontWeight: FontWeight.w500,
                ),
              ),
              const SizedBox(height: 18),
              TextField(
                controller: _controller,
                focusNode: _inputFocusNode,
                autofocus: true,
                obscureText: _obscureValue,
                keyboardType: _textInputType,
                textInputAction: _textInputAction,
                textCapitalization: TextCapitalization.none,
                autocorrect: false,
                enableSuggestions: !widget.obscureText,
                enableIMEPersonalizedLearning: false,
                style: const TextStyle(
                  color: AppColors.textPrimary,
                  fontSize: 18,
                  fontWeight: FontWeight.w600,
                ),
                cursorColor: AppColors.accent,
                decoration: InputDecoration(
                  hintText: widget.hint,
                  prefixIcon: const Icon(
                    Icons.keyboard_alt_outlined,
                    color: AppColors.accent,
                  ),
                  suffixIcon: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      if (widget.keyboardType == TvKeyboardType.password)
                        IconButton(
                          tooltip: _obscureValue
                              ? 'Ver contrase\u00f1a'
                              : 'Ocultar contrase\u00f1a',
                          onPressed: () {
                            setState(() => _obscureValue = !_obscureValue);
                            _inputFocusNode.requestFocus();
                          },
                          icon: Icon(
                            _obscureValue
                                ? Icons.visibility_outlined
                                : Icons.visibility_off_outlined,
                            color: AppColors.accent,
                          ),
                        ),
                      IconButton(
                        tooltip: 'Abrir teclado',
                        onPressed: _openNativeKeyboard,
                        icon: const Icon(
                          Icons.keyboard_outlined,
                          color: AppColors.textSecondary,
                        ),
                      ),
                    ],
                  ),
                ),
                onTap: _openNativeKeyboard,
                onSubmitted: (_) => _submit(),
              ),
              const SizedBox(height: 18),
              Row(
                mainAxisAlignment: MainAxisAlignment.end,
                children: [
                  TextButton(
                    onPressed: _cancel,
                    child: const Text(
                      'Cancelar',
                      style: TextStyle(color: AppColors.textSecondary),
                    ),
                  ),
                  const SizedBox(width: 10),
                  ElevatedButton(
                    onPressed: _submit,
                    child: const Text('Listo'),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}
