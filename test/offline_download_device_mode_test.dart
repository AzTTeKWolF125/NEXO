import 'package:nexo_player/config/device_mode.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  final binding = TestWidgetsFlutterBinding.ensureInitialized();
  const resourcesChannel = MethodChannel('nexo/device_resources');

  tearDown(() {
    binding.defaultBinaryMessenger.setMockMethodCallHandler(
      resourcesChannel,
      null,
    );
    debugDefaultTargetPlatformOverride = null;
    DeviceMode.setUiMode(DeviceUiMode.auto);
  });

  test('phones and computers retain downloads with the supported layouts', () {
    debugDefaultTargetPlatformOverride = TargetPlatform.android;
    expect(DeviceMode.supportsOfflineDownloads, isTrue);
    DeviceMode.setUiMode(DeviceUiMode.mobile);
    expect(DeviceMode.supportsOfflineDownloads, isTrue);
    DeviceMode.setUiMode(DeviceUiMode.tv);
    expect(DeviceMode.supportsOfflineDownloads, isFalse);

    debugDefaultTargetPlatformOverride = TargetPlatform.windows;
    expect(DeviceMode.supportsOfflineDownloads, isTrue);
    debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
    expect(DeviceMode.supportsOfflineDownloads, isTrue);
  });

  test('Android television hardware stays excluded with mobile layout',
      () async {
    debugDefaultTargetPlatformOverride = TargetPlatform.android;
    binding.defaultBinaryMessenger.setMockMethodCallHandler(
      resourcesChannel,
      (call) async => <String, dynamic>{'androidUiModeTv': true},
    );
    await DeviceMode.initHardwareHints();

    expect(DeviceMode.hasTvHardwareHint, isTrue);
    expect(DeviceMode.supportsOfflineDownloads, isFalse);
    DeviceMode.setUiMode(DeviceUiMode.mobile);
    expect(DeviceMode.supportsOfflineDownloads, isFalse);
  });
}
