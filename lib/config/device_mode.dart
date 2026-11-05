import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:device_info_plus/device_info_plus.dart';
import 'device_resource_budget.dart';
import 'web_user_agent_stub.dart'
    if (dart.library.html) 'web_user_agent_web.dart';

enum DeviceUiMode { auto, tv, mobile }

class DeviceMode {
  static final bool _forceTvMode = const String.fromEnvironment(
        'FORCE_TV_MODE',
        defaultValue: 'false',
      ).toLowerCase() ==
      'true';

  static DeviceUiMode _uiMode = DeviceUiMode.auto;

  // Cache para no recalcular en cada frame.
  static bool? _cachedIsTv;
  static bool _hasTvHardwareHint = false;
  static bool _hardwareHintsReady = false;
  static bool _lowResourceDevice = false;
  static int? _totalMemoryBytes;
  static int? _processors;
  static bool _androidLowRam = false;
  static bool _legacyLowEnd = false;

  static DeviceUiMode get uiMode => _uiMode;

  static bool get hasTvHardwareHint =>
      _forceTvMode || isKnownTvWebPlatform || _hasTvHardwareHint;

  static bool get isLowResourceDevice => _lowResourceDevice;

  static DeviceResourceBudget get resourceBudget => DeviceResourceBudget(
        lowResource: isLowResourceDevice,
        television: hasTvHardwareHint,
        totalMemoryBytes: _totalMemoryBytes,
        processors: _processors,
        androidLowRam: _androidLowRam,
        legacyLowEnd: _legacyLowEnd,
      );

  static Future<Map<String, dynamic>> _readNativeResources() async {
    try {
      return await const MethodChannel('nexo/device_resources')
              .invokeMapMethod<String, dynamic>('get')
              .timeout(const Duration(seconds: 1)) ??
          const {};
    } catch (_) {
      // Older platform hosts/tests may not expose these facts yet.
      return const {};
    }
  }

  static DeviceUiMode parseUiMode(String value) {
    switch (value.toLowerCase()) {
      case 'tv':
        return DeviceUiMode.tv;
      case 'mobile':
        return DeviceUiMode.mobile;
      default:
        return DeviceUiMode.auto;
    }
  }

  static String uiModeToString(DeviceUiMode mode) {
    switch (mode) {
      case DeviceUiMode.tv:
        return 'tv';
      case DeviceUiMode.mobile:
        return 'mobile';
      case DeviceUiMode.auto:
        return 'auto';
    }
  }

  static void setUiMode(DeviceUiMode mode) {
    _uiMode = mode;
    _cachedIsTv = null;
  }

  // Hook mantenido por compatibilidad con main().
  static Future<void> initHardwareHints() async {
    if (_hardwareHintsReady) return;
    _hardwareHintsReady = true;

    if (kIsWeb || defaultTargetPlatform != TargetPlatform.android) {
      return;
    }

    final resourcesFuture = _readNativeResources();
    var legacyLowEnd = false;
    var androidLowRam = false;
    try {
      final info = await DeviceInfoPlugin().androidInfo;
      final features = info.systemFeatures.map((f) => f.toLowerCase()).toSet();

      final model = (info.model).toLowerCase();
      final manufacturer = (info.manufacturer).toLowerCase();
      final sdk = info.version.sdkInt;
      final data = info.data;
      final hardware = '${data['hardware'] ?? ''}'.toLowerCase();
      androidLowRam = info.isLowRamDevice;

      _hasTvHardwareHint = features.contains('android.software.leanback') ||
          features.contains('android.hardware.type.television') ||
          model.startsWith('aft') ||
          manufacturer.contains('ktc') ||
          hardware.contains('mstar') ||
          hardware.contains('m7632') ||
          (manufacturer.contains('amazon') && model.contains('fire'));
      final knownLowEndTv = _hasTvHardwareHint &&
          (manufacturer.contains('ktc') ||
              hardware.contains('mstar') ||
              hardware.contains('m7632') ||
              hardware.contains('mtk'));
      legacyLowEnd = knownLowEndTv ||
          sdk <= 27 ||
          model.contains('aftm') ||
          model.contains('aftt') ||
          model.contains('aftb');
    } catch (_) {
      _hasTvHardwareHint = false;
    }
    final resources = await resourcesFuture;
    _hasTvHardwareHint |= resources['androidUiModeTv'] == true;
    _totalMemoryBytes = (resources['totalMemoryBytes'] as num?)?.toInt();
    _processors = (resources['processors'] as num?)?.toInt();
    _androidLowRam = androidLowRam || resources['lowRam'] == true;
    _legacyLowEnd = legacyLowEnd;
    _lowResourceDevice = DeviceResourceBudget.needsLowResourceMode(
      totalMemoryBytes: _totalMemoryBytes,
      processors: _processors,
      androidLowRam: _androidLowRam,
      legacyLowEnd: _legacyLowEnd,
    );
  }

  static bool get isMobilePlatform =>
      !kIsWeb &&
      (defaultTargetPlatform == TargetPlatform.android ||
          defaultTargetPlatform == TargetPlatform.iOS);

  static bool get isDesktopPlatform =>
      !kIsWeb &&
      (defaultTargetPlatform == TargetPlatform.windows ||
          defaultTargetPlatform == TargetPlatform.linux ||
          defaultTargetPlatform == TargetPlatform.macOS);

  static bool get supportsOfflineDownloads =>
      isDesktopPlatform ||
      (isMobilePlatform &&
          !hasTvHardwareHint &&
          (defaultTargetPlatform != TargetPlatform.android ||
              _uiMode != DeviceUiMode.tv));

  static bool get isKnownTvWebPlatform {
    if (!kIsWeb) return false;
    final userAgent = getWebUserAgent();
    return userAgent.contains('tizen') ||
        userAgent.contains('webos') ||
        userAgent.contains('web0s') ||
        userAgent.contains('smart-tv') ||
        userAgent.contains('smarttv') ||
        userAgent.contains('netcast');
  }

  static bool isTv(BuildContext context) {
    if (_uiMode == DeviceUiMode.tv) return true;
    if (_uiMode == DeviceUiMode.mobile) return false;

    if (_forceTvMode || isKnownTvWebPlatform || _hasTvHardwareHint) {
      return true;
    }

    if (_cachedIsTv != null) return _cachedIsTv!;

    final size = MediaQuery.of(context).size;
    final shortest = size.shortestSide;

    bool result;

    if (kIsWeb) {
      result = shortest >= 700 && size.width >= 1100;
    } else if (isDesktopPlatform) {
      result = shortest >= 850 && size.width >= 1300;
    } else if (defaultTargetPlatform == TargetPlatform.android) {
      // Android TV: generalmente landscape y shortestSide >= 480.
      result = size.width > size.height && shortest >= 480;
    } else {
      result = shortest >= 600;
    }

    _cachedIsTv = result;
    return result;
  }

  static bool isMobile(BuildContext context) => !isTv(context);

  static int responsiveColumns(BuildContext context) {
    final width = MediaQuery.of(context).size.width;
    if (width >= 1400) return 6;
    if (width >= 1100) return 5;
    if (width >= 800) return 4;
    if (width >= 550) return 3;
    return 2;
  }
}
