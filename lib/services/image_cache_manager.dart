import 'dart:async';
import 'dart:io' as io;

import 'package:flutter/foundation.dart';
import 'package:flutter_cache_manager/flutter_cache_manager.dart';
import 'package:path/path.dart' as path;
import 'package:shared_preferences/shared_preferences.dart';

import '../config/device_mode.dart';
import '../utils/logger.dart';
import 'artwork_disk_budget.dart';
import 'bounded_artwork_file_service.dart';
import 'visible_artwork_loader.dart';

class NexoImageCacheManager {
  static const _legacyCleanupKey = 'nexoImageCacheMigratedV5Thumbnails';

  static final CacheManager instance = _NexoCacheManager();

  static final VisibleArtworkLoader visibleArtwork = VisibleArtworkLoader(
    maxConcurrent: DeviceMode.resourceBudget.concurrentImageRequests,
    networkDefer: DeviceMode.isLowResourceDevice
        ? const Duration(milliseconds: 80)
        : Duration.zero,
    readCache: (url) => instance.getFileFromCache(url),
    writeCache: (url, bytes, extension) async {
      const maxAge = Duration(days: 45);
      final file = await instance.putFile(
        url,
        bytes,
        fileExtension: extension,
        maxAge: maxAge,
      );
      (instance as _NexoCacheManager).noteFileWrite(url, bytes.length);
      return FileInfo(file, FileSource.Online, DateTime.now().add(maxAge), url);
    },
  );

  static String normalizeUrl(String url) {
    final trimmed = url
        .trim()
        .replaceAll(r'\/', '/')
        .replaceAll(r'\u0026', '&')
        .replaceAll('&amp;', '&');
    if (trimmed.isEmpty) return '';
    final withScheme = trimmed.startsWith('//')
        ? 'https:$trimmed'
        : (trimmed.startsWith('www.') ? 'https://$trimmed' : trimmed);
    // Uri normalizes raw spaces/unicode while preserving existing escapes.
    // encodeFull encoded '%' again on every API/card pass, breaking poster
    // paths and signed query strings (e.g. %20 -> %2520 -> %252520).
    final uri = Uri.tryParse(withScheme);
    if (uri == null || !uri.hasScheme) return trimmed;
    return uri.toString();
  }

  /// Preserve the provider's image and signed query. Cards bound decoded pixels
  /// to their actual display size; the visible loader bounds network work.
  static String thumbnailUrl(String url) => normalizeUrl(url);

  static Future<void> cleanupLegacyCacheOnce() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      if (prefs.getBool(_legacyCleanupKey) == true) return;
      await DefaultCacheManager().emptyCache();
      await instance.emptyCache();
      await prefs.setBool(_legacyCleanupKey, true);
    } catch (_) {
      // La limpieza de imagenes antiguas nunca debe bloquear el arranque.
    }
  }

  static Future<void> emptyCache() => instance.emptyCache();

  static Future<ArtworkCachePruneResult> enforceDiskBudget(
          {CacheManager? manager}) =>
      ((manager ?? instance) as _NexoCacheManager)._diskBudget.enforce();

  @visibleForTesting
  static CacheManager createForTesting(Config configuration,
          {int? maximumBytes}) =>
      _NexoCacheManager(
          configuration: configuration, maximumBytes: maximumBytes);
}

class _NexoCacheManager extends CacheManager with ImageCacheManager {
  final _knownSizes = <String, int>{};
  final _lastUsed = <String, DateTime>{};
  Timer? _budgetTimer;
  late final ArtworkDiskBudget _diskBudget;
  Future<void>? _budgetRepoReady;
  bool _initialMaintenanceScheduled = false;
  DateTime? _lastOrphanCleanup;

  _NexoCacheManager({Config? configuration, int? maximumBytes})
      : super(
          configuration ??
              Config(
                'nexoImageCache',
                // Retain reusable posters between sessions. This does not make
                // an uncached image instant: network/decode time still applies.
                // The object-count LRU bounds retained entries on disk.
                stalePeriod: const Duration(days: 45),
                // Count and byte limits are independent: a few original posters
                // must not grow the cache to gigabytes.
                maxNrOfCacheObjects: DeviceMode.resourceBudget.imageDiskEntries,
                // Un numero excesivo de descargas hacia que 16 JPEG grandes se
                // decodificaran/redimensionaran a la vez. Glide usa grupos de
                // trabajo pequenos; hacemos lo mismo y damos prioridad a la fila
                // visible para mantener estable RAM, CPU y GPU.
                fileService: BoundedArtworkFileService()
                  ..concurrentFetches =
                      DeviceMode.resourceBudget.concurrentImageRequests,
              ),
        ) {
    _diskBudget = ArtworkDiskBudget(
      maximumBytes: maximumBytes ?? DeviceMode.resourceBudget.imageDiskBytes,
      maximumEntries: DeviceMode.resourceBudget.imageDiskEntries,
      readEntries: _readDiskEntries,
      removeEntry: removeFile,
    );
  }

  void noteFileWrite(String key, int bytes) {
    _knownSizes[key] = bytes;
    _lastUsed[key] = DateTime.now();
    _scheduleBudgetCheck();
  }

  void _scheduleBudgetCheck(
      [Duration delay = const Duration(milliseconds: 350)]) {
    // Continuous scrolling must not postpone maintenance indefinitely.
    _budgetTimer ??= Timer(delay, () {
      _budgetTimer = null;
      unawaited(_maintainBudget());
    });
  }

  Future<void> _maintainBudget() async {
    try {
      final result = await _diskBudget.enforce();
      await _cleanupOrphanedFiles();
      if (result.failedEntries > 0) {
        Logger.warn(
            'Artwork cache maintenance: ${result.failedEntries} files unavailable');
      }
    } catch (error) {
      Logger.warn('Artwork cache maintenance deferred: ${error.runtimeType}');
    }
  }

  Future<void> _cleanupOrphanedFiles() async {
    final now = DateTime.now();
    if (_lastOrphanCleanup != null &&
        now.difference(_lastOrphanCleanup!) < const Duration(minutes: 5)) {
      return;
    }
    _lastOrphanCleanup = now;
    await (_budgetRepoReady ??= config.repo.open().then<void>((_) {}));
    final objects = await config.repo.getAllObjects();
    final directory =
        (await config.fileSystem.createFile('.budget-probe')).parent;
    final indexed = <String>{
      for (final object in objects)
        path.normalize(
            (await config.fileSystem.createFile(object.relativePath)).path)
    };
    // Upstream cleanup can remove metadata without resolving the file against
    // its cache directory. Reclaim those old files, including legacy partials.
    // Only direct regular files in this dedicated image folder are considered;
    // recent writes remain untouched while their index update is in flight.
    await for (final entity in directory.list(followLinks: false)) {
      if (entity is! io.File || indexed.contains(path.normalize(entity.path))) {
        continue;
      }
      final stat = await entity.stat();
      if (now.difference(stat.modified) >= const Duration(minutes: 5)) {
        await entity.delete();
      }
    }
  }

  @override
  Future<void> removeFile(String key) async {
    await (_budgetRepoReady ??= config.repo.open().then<void>((_) {}));
    final object = await config.repo.get(key);
    if (object != null) {
      final file = await config.fileSystem.createFile(object.relativePath);
      final root =
          (await config.fileSystem.createFile('.budget-probe')).parent.path;
      if (!path.isWithin(path.normalize(root), path.normalize(file.path))) {
        throw const io.FileSystemException('Artwork path outside image cache');
      }
      if (await file.exists()) await file.delete();
    }
    // The package removes its in-memory and repository entries. The actual
    // cache file above must be deleted first so byte quotas free real storage.
    await super.removeFile(key);
    _knownSizes.remove(key);
    _lastUsed.remove(key);
  }

  @override
  Future<void> emptyCache() async {
    await (_budgetRepoReady ??= config.repo.open().then<void>((_) {}));
    for (final object in await config.repo.getAllObjects()) {
      await removeFile(object.key);
    }
    await super.emptyCache();
    _knownSizes.clear();
    _lastUsed.clear();
    _lastOrphanCleanup = null;
    await _cleanupOrphanedFiles();
  }

  Future<List<ArtworkCacheEntry>> _readDiskEntries() async {
    await (_budgetRepoReady ??= config.repo.open().then<void>((_) {}));
    final objects = await config.repo.getAllObjects();
    final entries = <ArtworkCacheEntry>[];
    final existing = objects.map((entry) => entry.key).toSet();
    _knownSizes.removeWhere((key, _) => !existing.contains(key));
    _lastUsed.removeWhere((key, _) => !existing.contains(key));
    for (final object in objects) {
      var bytes = _knownSizes[object.key] ?? object.length;
      if (bytes == null) {
        try {
          final file = await config.fileSystem.createFile(object.relativePath);
          bytes = await file.length();
        } catch (_) {
          bytes = 0;
        }
        _knownSizes[object.key] = bytes;
      }
      entries.add(ArtworkCacheEntry(
          object.key,
          bytes,
          _lastUsed[object.key] ??
              object.touched ??
              DateTime.fromMillisecondsSinceEpoch(0)));
    }
    return entries;
  }

  @override
  Future<FileInfo?> getFileFromCache(String key,
      {bool ignoreMemCache = false}) async {
    final info =
        await super.getFileFromCache(key, ignoreMemCache: ignoreMemCache);
    if (info != null) _lastUsed[key] = DateTime.now();
    if (info != null && !_initialMaintenanceScheduled) {
      _initialMaintenanceScheduled = true;
      _scheduleBudgetCheck(const Duration(seconds: 2));
    }
    return info;
  }

  @override
  Future<FileInfo> downloadFile(String url,
      {String? key,
      Map<String, String>? authHeaders,
      bool force = false}) async {
    final info = await super
        .downloadFile(url, key: key, authHeaders: authHeaders, force: force);
    unawaited(_recordDownloadedFile(key ?? url, info));
    return info;
  }

  Future<void> _recordDownloadedFile(String key, FileInfo info) async {
    _knownSizes.remove(key);
    try {
      noteFileWrite(key, await info.file.length());
    } catch (_) {
      _scheduleBudgetCheck();
    }
  }

  @override
  Stream<FileResponse> getFileStream(String url,
      {String? key,
      Map<String, String>? headers,
      bool withProgress = false}) async* {
    await for (final response in super.getFileStream(url,
        key: key, headers: headers, withProgress: withProgress)) {
      if (response is FileInfo && response.source == FileSource.Online) {
        // Schedule before yielding: a consumer may cancel after this event.
        // Same-URL replacements must account for their new physical size.
        unawaited(_recordDownloadedFile(key ?? url, response));
      }
      yield response;
    }
  }

  @override
  Future<void> dispose() async {
    _budgetTimer?.cancel();
    if (_budgetRepoReady != null) {
      try {
        await _budgetRepoReady;
        await config.repo.close();
      } catch (_) {
        // Cache cleanup must not keep a window/application alive.
      }
    }
    await super.dispose();
  }
}
