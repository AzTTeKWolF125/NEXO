import 'device_mode.dart';

abstract final class AppBuildConfig {
  /// Enabled only for the Google Play artifact with
  /// `--dart-define=PLAY_STORE=true`.
  static const bool isPlayStore = bool.fromEnvironment('PLAY_STORE');

  static bool get allowsXtreamLocal =>
      DeviceMode.isDesktopPlatform || !isPlayStore;

  static bool get allowsDemo => isPlayStore && !DeviceMode.isDesktopPlatform;

  static bool allowsAccountType(String accountType) {
    return DeviceMode.isDesktopPlatform ||
        !isPlayStore ||
        accountType != 'xtream_managed';
  }
}
