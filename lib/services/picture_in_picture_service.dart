import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

typedef PictureInPictureListener = void Function(bool active);

class PictureInPictureService {
  PictureInPictureService._();

  static const _channel = MethodChannel('nexo/picture_in_picture');
  static PictureInPictureListener? _listener;
  static bool _active = false;

  static bool get active => _active;
  static bool get _supportedPlatform =>
      !kIsWeb && defaultTargetPlatform == TargetPlatform.android;

  static void attach(PictureInPictureListener listener) {
    if (!_supportedPlatform) return;
    _listener = listener;
    _channel.setMethodCallHandler((call) async {
      if (call.method == 'stateChanged') {
        _active = (call.arguments as Map?)?['active'] == true;
        _listener?.call(_active);
      }
    });
  }

  static void detach() {
    _listener = null;
    if (_supportedPlatform) _channel.setMethodCallHandler(null);
  }

  static Future<void> setPlaybackActive(bool value) async {
    if (!_supportedPlatform) return;
    try {
      await _channel.invokeMethod<void>('setPlaybackActive', {
        'active': value,
      });
      if (!value) _active = false;
    } on PlatformException {
      // PiP es una mejora opcional.
    } on MissingPluginException {
      // Plataforma no Android.
    }
  }

  static Future<bool> queryActive() async {
    if (!_supportedPlatform) return false;
    try {
      _active = await _channel.invokeMethod<bool>('isActive') ?? false;
    } on PlatformException {
      _active = false;
    } on MissingPluginException {
      _active = false;
    }
    return _active;
  }
}
