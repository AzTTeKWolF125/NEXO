import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

class DesktopWindowService {
  DesktopWindowService._();
  static const channel = MethodChannel('nexo/window');
  static final fullscreen = ValueNotifier<bool>(false);
  static bool _busy = false;
  static bool get supported =>
      !kIsWeb && defaultTargetPlatform == TargetPlatform.windows;

  static Future<void> toggle() => setFullscreen(!fullscreen.value);

  static Future<void> setFullscreen(bool enabled) async {
    if (!supported || _busy) return;
    _busy = true;
    try {
      final result = await channel.invokeMethod<bool>('setFullscreen', enabled);
      if (result != null) fullscreen.value = result;
    } on PlatformException catch (error) {
      debugPrint('Window mode unavailable: ${error.code}');
    } on MissingPluginException {
      // Old Windows runners remain usable while being upgraded.
    } finally {
      _busy = false;
    }
  }
}
