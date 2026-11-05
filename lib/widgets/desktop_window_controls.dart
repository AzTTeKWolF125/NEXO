import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import '../services/desktop_window_service.dart';

class DesktopWindowControls extends StatefulWidget {
  const DesktopWindowControls({super.key, required this.child});
  final Widget child;
  @override
  State<DesktopWindowControls> createState() => _DesktopWindowControlsState();
}

class _DesktopWindowControlsState extends State<DesktopWindowControls> {
  final _consumedKeys = <LogicalKeyboardKey>{};
  @override
  void initState() {
    super.initState();
    FocusManager.instance.addEarlyKeyEventHandler(_handleKey);
  }

  @override
  void dispose() {
    FocusManager.instance.removeEarlyKeyEventHandler(_handleKey);
    super.dispose();
  }

  KeyEventResult _handleKey(KeyEvent event) {
    if (!DesktopWindowService.supported) return KeyEventResult.ignored;
    final key = event.logicalKey;
    if (event is KeyUpEvent && _consumedKeys.remove(key)) {
      return KeyEventResult.handled;
    }
    if (event is KeyRepeatEvent && _consumedKeys.contains(key)) {
      return KeyEventResult.handled;
    }
    final toggle = key == LogicalKeyboardKey.f11 ||
        (key == LogicalKeyboardKey.enter &&
            HardwareKeyboard.instance.isAltPressed);
    final escape = key == LogicalKeyboardKey.escape &&
        DesktopWindowService.fullscreen.value;
    if (!toggle && !escape) return KeyEventResult.ignored;
    if (event is KeyDownEvent) {
      _consumedKeys.add(key);
      unawaited(escape
          ? DesktopWindowService.setFullscreen(false)
          : DesktopWindowService.toggle());
    }
    return KeyEventResult.handled;
  }

  @override
  Widget build(BuildContext context) => widget.child;
}
