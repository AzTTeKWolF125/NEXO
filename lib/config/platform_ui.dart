import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

import 'device_mode.dart';

class PlatformUi {
  static bool get isDesktop => DeviceMode.isDesktopPlatform;

  static bool get _supportsMobileSystemUi =>
      !kIsWeb &&
      (defaultTargetPlatform == TargetPlatform.android ||
          defaultTargetPlatform == TargetPlatform.iOS);

  static bool get _hasTvHardware =>
      !kIsWeb &&
      defaultTargetPlatform == TargetPlatform.android &&
      DeviceMode.hasTvHardwareHint;

  static List<DeviceOrientation> get _appOrientations => _hasTvHardware
      ? const [
          DeviceOrientation.landscapeLeft,
          DeviceOrientation.landscapeRight,
        ]
      : const [
          DeviceOrientation.portraitUp,
        ];

  static Future<void> configureAppUi() async {
    if (!_supportsMobileSystemUi) return;

    await SystemChrome.setPreferredOrientations(_appOrientations);
    await SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge);

    // Android 15+ controls transparent system-bar colors in edge-to-edge
    // mode. Avoid setting deprecated status/navigation bar colors here.
  }

  static Future<void> enterVideoUi() async {
    if (!_supportsMobileSystemUi) return;
    // TV launchers already keep the app in landscape. Flutter still owns the
    // controls while IJK renders into the embedded Android surface.
    if (_hasTvHardware) return;

    await SystemChrome.setPreferredOrientations([
      DeviceOrientation.landscapeLeft,
      DeviceOrientation.landscapeRight,
    ]);
    await SystemChrome.setEnabledSystemUIMode(SystemUiMode.immersiveSticky);
  }

  static Future<void> exitVideoUi() async {
    if (!_supportsMobileSystemUi) return;
    if (_hasTvHardware) return;

    await SystemChrome.setPreferredOrientations(_appOrientations);
    await SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge);
  }

  static Future<void> restoreAppUi() => configureAppUi();
}
