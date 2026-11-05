import 'dart:async';
import 'dart:developer' as developer;
import 'dart:io';

import 'package:device_info_plus/device_info_plus.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';

class SecureAccountStorage {
  static const _accountsKey = 'nexo.accounts.v1';
  static const _storage = FlutterSecureStorage();
  static const _operationTimeout = Duration(seconds: 2);
  static bool? _available;
  static bool _fallbackLogged = false;

  static Future<bool> get isAvailable async {
    if (_available case final available?) return available;

    if (kIsWeb || !Platform.isAndroid) {
      return _available = true;
    }

    try {
      final info = await DeviceInfoPlugin().androidInfo;
      final manufacturer = info.manufacturer.toLowerCase();
      final brand = info.brand.toLowerCase();

      // Fire OS 9 on some Fire TV models rejects the RSA-OAEP operation used
      // by flutter_secure_storage and can block startup while retrying.
      if (manufacturer.contains('amazon') || brand.contains('amazon')) {
        _logFallback('fire_os_keystore_incompatible');
        return _available = false;
      }
      return _available = true;
    } catch (_) {
      _logFallback('device_detection_failed');
      return _available = false;
    }
  }

  static Future<String?> readAccounts() async {
    if (!await isAvailable) return null;
    try {
      return await _storage.read(key: _accountsKey).timeout(_operationTimeout);
    } catch (_) {
      _disable('secure_read_failed');
      return null;
    }
  }

  static Future<bool> writeAccounts(String value) async {
    if (!await isAvailable) return false;
    try {
      await _storage
          .write(key: _accountsKey, value: value)
          .timeout(_operationTimeout);
      return true;
    } catch (_) {
      _disable('secure_write_failed');
      return false;
    }
  }

  static Future<void> clearAccounts() async {
    if (!await isAvailable) return;
    try {
      await _storage.delete(key: _accountsKey).timeout(_operationTimeout);
    } catch (_) {
      _disable('secure_delete_failed');
    }
  }

  static void _disable(String reason) {
    _available = false;
    _logFallback(reason);
  }

  static void _logFallback(String reason) {
    if (_fallbackLogged) return;
    _fallbackLogged = true;
    developer.log(
      'secure_storage_fallback reason=$reason',
      name: 'NexoSecurity',
    );
  }
}
