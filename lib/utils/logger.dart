import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:path_provider/path_provider.dart';

import 'sensitive_log.dart';

/// Logger de la app con REGISTRO PERSISTENTE para diagnostico en campo.
///
/// Ademas de la consola, INFO/WARN/ERROR se guardan en un archivo con
/// rotacion en el almacenamiento externo de la app, extraible sin root:
///   /sdcard/Android/data/com.nexo.player/files/nexo_log.txt   (actual)
///   /sdcard/Android/data/com.nexo.player/files/nexo_log.prev.txt
/// (adb pull o cualquier explorador de archivos del TV/box). Cuando algo
/// falle en un equipo real, ese archivo cuenta la historia completa.
class Logger {
  static const int _maxBytes = 512 * 1024; // 512KB por archivo, x2 archivos
  static IOSink? _sink;
  static File? _file;
  static int _bytes = 0;
  static bool _initStarted = false;
  static final List<String> _pending = <String>[];

  static Future<void> _ensureFile() async {
    if (_initStarted) return;
    _initStarted = true;
    try {
      Directory? base;
      if (!kIsWeb && Platform.isAndroid) {
        // Android/media/<pkg>: el sistema la crea con permisos correctos
        // (via externalMediaDirs en el lado nativo) y es visible para adb y
        // exploradores de archivos, a diferencia de Android/data (oculto
        // desde Android 11): /sdcard/Android/media/com.nexo.player/
        try {
          const channel =
              MethodChannel('com.nexo.player/video_engine/methods');
          final dir = await channel.invokeMethod<String>('getLogDir');
          if (dir != null && dir.isNotEmpty) {
            base = Directory(dir);
          }
        } catch (_) {}
        base ??= (await getExternalStorageDirectories())?.firstOrNull;
      }
      base ??= await getApplicationSupportDirectory();
      final f = File('${base.path}${Platform.pathSeparator}nexo_log.txt');
      if (await f.exists() && await f.length() > _maxBytes) {
        await _rotate(f);
      }
      _file = f;
      _bytes = await f.exists() ? await f.length() : 0;
      _sink = f.openWrite(mode: FileMode.append);
      if (_pending.isNotEmpty) {
        for (final line in _pending) {
          _sink!.writeln(line);
          _bytes += line.length + 1;
        }
        _pending.clear();
      }
    } catch (_) {
      // Sin almacenamiento disponible: la app sigue; solo queda la consola.
    }
  }

  static Future<void> _rotate(File f) async {
    try {
      final prev = File(f.path.replaceFirst('.txt', '.prev.txt'));
      if (await prev.exists()) await prev.delete();
      await f.rename(prev.path);
    } catch (_) {}
  }

  static void _toFile(String line) {
    final sink = _sink;
    if (sink == null) {
      _pending.add(line);
      if (_pending.length > 300) _pending.removeAt(0);
      unawaited(_ensureFile());
      return;
    }
    try {
      sink.writeln(line);
      _bytes += line.length + 1;
      if (_bytes > _maxBytes) {
        _bytes = 0;
        final f = _file;
        _sink = null;
        _initStarted = false;
        unawaited(
          sink.close().then((_) async {
            if (f != null) await _rotate(f);
            await _ensureFile();
          }).catchError((_) {}),
        );
      }
    } catch (_) {}
  }

  static void _print(String level, String message) {
    final ts = DateTime.now().toIso8601String();
    final line = '[$level] $ts - ${redactLogText(message)}';
    if (!kReleaseMode) {
      debugPrint(line);
    } else if (level == 'ERROR' || level == 'WARN') {
      // In release mode, still print warnings/errors to console.
      debugPrint(line);
    }
    if (level != 'DEBUG') {
      _toFile(line);
    }
  }

  static void info(String message) => _print('INFO', message);
  static void debug(String message) => _print('DEBUG', message);
  static void warn(String message) => _print('WARN', message);
  static void error(String message) => _print('ERROR', message);
}
