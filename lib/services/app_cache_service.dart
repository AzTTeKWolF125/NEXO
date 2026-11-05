import 'dart:io';

import 'package:flutter/painting.dart';
import 'package:flutter_cache_manager/flutter_cache_manager.dart';
import 'package:path_provider/path_provider.dart';

import 'image_cache_manager.dart';

class AppCacheCleanupResult {
  final int deletedFiles;
  final int deletedBytes;
  final int failedEntries;

  const AppCacheCleanupResult({
    required this.deletedFiles,
    required this.deletedBytes,
    required this.failedEntries,
  });

  String get freedLabel {
    if (deletedBytes <= 0) return '0 B';

    const units = ['B', 'KB', 'MB', 'GB'];
    double size = deletedBytes.toDouble();
    var unitIndex = 0;

    while (size >= 1024 && unitIndex < units.length - 1) {
      size /= 1024;
      unitIndex++;
    }

    final decimals = unitIndex == 0 ? 0 : 1;
    return '${size.toStringAsFixed(decimals)} ${units[unitIndex]}';
  }
}

class AppCacheService {
  static Future<AppCacheCleanupResult> clearAppCache() async {
    final imageCache = PaintingBinding.instance.imageCache;
    imageCache.clear();
    imageCache.clearLiveImages();

    try {
      await DefaultCacheManager().emptyCache();
      await NexoImageCacheManager.emptyCache();
    } catch (_) {
      // Si el gestor de imagenes falla, seguimos con la limpieza manual.
    }

    final tempDir = await getTemporaryDirectory();
    return _clearDirectoryContents(tempDir);
  }

  static Future<AppCacheCleanupResult> _clearDirectoryContents(
    Directory root,
  ) async {
    if (!await root.exists()) {
      return const AppCacheCleanupResult(
        deletedFiles: 0,
        deletedBytes: 0,
        failedEntries: 0,
      );
    }

    var deletedFiles = 0;
    var deletedBytes = 0;
    var failedEntries = 0;

    final entries = await root.list(followLinks: false).toList();
    for (final entry in entries) {
      try {
        deletedBytes += await _measureBytes(entry);
        deletedFiles += await _measureFiles(entry);
        await entry.delete(recursive: true);
      } catch (_) {
        failedEntries++;
      }
    }

    return AppCacheCleanupResult(
      deletedFiles: deletedFiles,
      deletedBytes: deletedBytes,
      failedEntries: failedEntries,
    );
  }

  static Future<int> _measureBytes(FileSystemEntity entity) async {
    if (entity is File) {
      try {
        return await entity.length();
      } catch (_) {
        return 0;
      }
    }

    if (entity is Directory) {
      var total = 0;
      try {
        await for (final child in entity.list(
          recursive: true,
          followLinks: false,
        )) {
          if (child is File) {
            try {
              total += await child.length();
            } catch (_) {
              // Ignoramos archivos bloqueados o inaccesibles.
            }
          }
        }
      } catch (_) {
        return total;
      }
      return total;
    }

    return 0;
  }

  static Future<int> _measureFiles(FileSystemEntity entity) async {
    if (entity is File) return 1;

    if (entity is Directory) {
      var total = 0;
      try {
        await for (final child in entity.list(
          recursive: true,
          followLinks: false,
        )) {
          if (child is File) total++;
        }
      } catch (_) {
        return total;
      }
      return total;
    }

    return 0;
  }
}
