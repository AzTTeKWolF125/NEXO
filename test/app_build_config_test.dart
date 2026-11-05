import 'package:nexo_player/config/app_build_config.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  tearDown(() => debugDefaultTargetPlatformOverride = null);

  for (final platform in [
    TargetPlatform.windows,
    TargetPlatform.linux,
    TargetPlatform.macOS,
  ]) {
    test('$platform always offers real accounts and excludes demo', () {
      debugDefaultTargetPlatformOverride = platform;
      expect(AppBuildConfig.allowsDemo, isFalse);
      expect(AppBuildConfig.allowsXtreamLocal, isTrue);
      expect(AppBuildConfig.allowsAccountType('xtream_managed'), isTrue);
    });
  }

  for (final platform in [TargetPlatform.android, TargetPlatform.iOS]) {
    test('$platform retains its distribution policy', () {
      debugDefaultTargetPlatformOverride = platform;
      expect(AppBuildConfig.allowsDemo, AppBuildConfig.isPlayStore);
      expect(AppBuildConfig.allowsXtreamLocal, !AppBuildConfig.isPlayStore);
      expect(AppBuildConfig.allowsAccountType('xtream_managed'),
          !AppBuildConfig.isPlayStore);
      expect(AppBuildConfig.allowsAccountType('xtream_local'), isTrue);
    });
  }
}
