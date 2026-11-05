import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../config/device_mode.dart';
import '../models/offline_download.dart';

/// A job owns one HTTP client and one output file until its cleanup completes.
class OfflineDownloadService extends ChangeNotifier {
  OfflineDownloadService._()
      : _clientFactory = http.Client.new,
        _concurrency = 2,
        _testDirectory = null,
        _readManifest = null,
        _writeManifest = null;

  @visibleForTesting
  OfflineDownloadService.forTesting({
    required Directory directory,
    http.Client Function()? clientFactory,
    int concurrency = 2,
    Future<String?> Function()? readManifest,
    Future<void> Function(String)? writeManifest,
  })  : _testDirectory = directory,
        _clientFactory = clientFactory ?? http.Client.new,
        _concurrency = concurrency.clamp(1, 2),
        _readManifest = readManifest,
        _writeManifest = writeManifest;

  static final OfflineDownloadService instance = OfflineDownloadService._();
  static const _prefsKey = 'offlineDownloadsV1';
  static const _headers = {'Accept': '*/*', 'User-Agent': 'NEXO'};
  static const _writeBufferBytes = 256 * 1024;
  static const _unsupported = OfflineDownloadException(
    'Las descargas offline están disponibles en celulares y computadoras.',
  );
  final Directory? _testDirectory;
  final http.Client Function() _clientFactory;
  final int _concurrency;
  final Future<String?> Function()? _readManifest;
  final Future<void> Function(String)? _writeManifest;
  final Map<String, OfflineDownloadItem> _items = {};
  final Map<String, _DownloadJob> _jobs = {};
  final Map<String, Future<void>> _deletions = {};
  final Map<String, DateTime> _hostCooldowns = {};
  Future<void>? _loadFuture;
  Future<void>? _clearFuture;
  Future<Directory>? _directoryFuture;
  Future<void> _persistTail = Future<void>.value();
  Timer? _cooldownTimer;
  int _nextQueueOrder = 1;
  int _arrival = 0;
  int _running = 0;
  bool _clearing = false;
  bool _disposed = false;

  bool get isSupported => DeviceMode.supportsOfflineDownloads;
  List<OfflineDownloadItem> get downloads => List.unmodifiable(
        _items.values.toList()..sort(compareOfflineDownloadArrival),
      );

  Future<void> load() =>
      isSupported ? (_loadFuture ??= _load()) : Future<void>.value();

  Future<void> _load() async {
    try {
      final raw = _readManifest != null
          ? await _readManifest()
          : (await SharedPreferences.getInstance()).getString(_prefsKey);
      if (raw == null || raw.isEmpty) return;
      final decoded = jsonDecode(raw);
      if (decoded is! List) return;
      var changed = false;
      final restored = <OfflineDownloadItem>[];
      for (final value in decoded.whereType<Map>()) {
        OfflineDownloadItem item;
        try {
          item = OfflineDownloadItem.fromJson(Map<String, dynamic>.from(value));
        } catch (_) {
          continue;
        }
        if (item.key.isEmpty || item.contentId.isEmpty) continue;
        final scope = _normalizeAccountKey(item.accountKey).isNotEmpty
            ? _normalizeAccountKey(item.accountKey)
            : _legacyAccountScope(item);
        final key = _keyFor(item.type, item.contentId, scope);
        changed |= scope != item.accountKey || key != item.key;
        item = item.copyWith(key: key, accountKey: scope);
        if (item.isPending) {
          // The final rename is performed only after validating the response.
          // Recover that small crash window without downloading the file again.
          final file = File(item.localPath);
          final validFinal = item.localPath.isNotEmpty &&
              await _ownsPath(item.localPath) &&
              await file.exists() &&
              await file.length() > 0;
          if (validFinal) {
            final length = await file.length();
            item = item.copyWith(
              status: 'completed',
              bytesReceived: length,
              totalBytes: length,
              clearError: true,
            );
          } else {
            item = item.copyWith(
              status: 'failed',
              bytesReceived: 0,
              totalBytes: 0,
              error: 'Descarga interrumpida. Puedes reintentar.',
            );
          }
          if (item.localPath.isNotEmpty) {
            await _deleteOwnedFile('${item.localPath}.part');
          }
          changed = true;
        }
        restored.add(item);
      }
      restored.sort(compareOfflineDownloadArrival);
      final orders = <int>{};
      final repairOrder =
          restored.any((e) => e.queueOrder <= 0 || !orders.add(e.queueOrder));
      if (repairOrder) {
        restored.sort((a, b) {
          final created = a.createdAt.compareTo(b.createdAt);
          return created != 0 ? created : a.key.compareTo(b.key);
        });
      }
      for (var index = 0; index < restored.length; index++) {
        var item = restored[index];
        if (repairOrder) item = item.copyWith(queueOrder: index + 1);
        final previous = _items[item.key];
        if (previous == null || (!previous.isCompleted && item.isCompleted)) {
          _items[item.key] = item;
        }
        if (item.queueOrder >= _nextQueueOrder) {
          _nextQueueOrder = item.queueOrder + 1;
        }
      }
      if (changed || repairOrder) await _save();
      _notify();
    } on FormatException {
      // A malformed manifest must not trigger network requests or block startup.
    } catch (_) {
      _loadFuture = null;
      rethrow;
    }
  }

  OfflineDownloadItem? find(String type, String contentId,
          {String accountKey = ''}) =>
      _items[_keyFor(type, contentId, _normalizeAccountKey(accountKey))];

  // Reserve the job before the first await: duplicate callers share its Future,
  // including while preferences and the download directory are being prepared.
  Future<OfflineDownloadItem> startDownload({
    required String type,
    required String contentId,
    required String title,
    required String imageUrl,
    required String sourceUrl,
    String? parentId,
    String? parentTitle,
    String parentImageUrl = '',
    String? seasonTitle,
    String accountKey = '',
    int? seasonNumber,
    int? episodeNumber,
  }) {
    if (!isSupported) return Future.error(_unsupported);
    final scope = _normalizeAccountKey(accountKey);
    final key = _keyFor(type, contentId, scope);
    final active = _jobs[key];
    if (active != null) return active.result.future;
    if (_disposed || _clearing || _deletions.containsKey(key)) {
      return Future.error(const OfflineDownloadException(
          'Espera a que termine la limpieza de descargas.'));
    }
    if (_isManifest(sourceUrl)) {
      return Future.error(const OfflineDownloadException(
          'Las descargas requieren un archivo de video directo.'));
    }
    final now = DateTime.now();
    final job = _DownloadJob(
        ++_arrival,
        OfflineDownloadItem(
          key: key,
          contentId: contentId,
          type: type,
          title: title,
          imageUrl: imageUrl,
          sourceUrl: sourceUrl,
          localPath: '',
          parentId: parentId,
          parentTitle: parentTitle,
          parentImageUrl: parentImageUrl,
          seasonTitle: seasonTitle,
          seasonNumber: seasonNumber,
          episodeNumber: episodeNumber,
          accountKey: scope,
          status: 'queued',
          bytesReceived: 0,
          totalBytes: 0,
          createdAt: now,
          updatedAt: now,
        ));
    _jobs[key] = job;
    // Callers can enqueue a batch before they begin awaiting its results.
    job.result.future.ignore();
    unawaited(_prepare(job));
    return job.result.future;
  }

  Future<void> _prepare(_DownloadJob job) async {
    try {
      await load();
      _check(job);
      final existing = _items[job.item.key];
      if (existing != null &&
          existing.isCompleted &&
          existing.localPath.isNotEmpty &&
          await File(existing.localPath).exists() &&
          await File(existing.localPath).length() > 0) {
        _check(job);
        _finish(job, value: existing);
        _pump();
        return;
      }
      job.item = job.item.copyWith(
        queueOrder: existing?.queueOrder ?? _nextQueueOrder++,
        createdAt: existing?.createdAt,
        localPath: existing?.localPath,
      );
      _items[job.item.key] = job.item;
      _notify();
      final directory = await _directory();
      _check(job);
      if (job.item.localPath.isEmpty || !await _ownsPath(job.item.localPath)) {
        job.item = job.item.copyWith(localPath: _filePath(directory, job.item));
      }
      await File(job.item.localPath).parent.create(recursive: true);
      _check(job);
      _items[job.item.key] = job.item;
      await _save();
      _check(job);
      job.ready = true;
      _pump();
    } catch (error) {
      await _recordFailure(job, error);
      _finish(job, error: _publicError(job, error));
      _pump();
    }
  }

  void _pump() {
    if (_clearing || _disposed) return;
    _cooldownTimer?.cancel();
    DateTime? nextDeadline;
    final waiting =
        _jobs.values.where((j) => !j.running && !j.canceled).toList();
    // Resolve persisted positions before sorting. Mixing unknown positions with
    // retries would otherwise produce a non-transitive sort comparator.
    if (waiting.any((job) => job.item.queueOrder <= 0)) return;
    waiting.sort((a, b) {
      final order = a.item.queueOrder.compareTo(b.item.queueOrder);
      return order != 0 ? order : a.arrival.compareTo(b.arrival);
    });
    for (final job in waiting) {
      if (_running >= _concurrency) break;
      if (!job.ready) break;
      final until = _hostCooldowns[_hostKey(job.item.sourceUrl)];
      if (until != null && until.isAfter(DateTime.now())) {
        if (nextDeadline == null || until.isBefore(nextDeadline)) {
          nextDeadline = until;
        }
        continue;
      }
      job.running = true;
      _running++;
      unawaited(_run(job));
    }
    if (nextDeadline != null) {
      _cooldownTimer = Timer(
          nextDeadline.difference(DateTime.now()).isNegative
              ? Duration.zero
              : nextDeadline.difference(DateTime.now()),
          _pump);
    }
  }

  Future<void> _run(_DownloadJob job) async {
    IOSink? sink;
    Object? failure;
    OfflineDownloadItem? completed;
    var renamed = false;
    final tempPath = '${job.item.localPath}.part';
    try {
      _check(job);
      if (!isSupported) throw _unsupported;
      job.client = _clientFactory();
      _update(job, status: 'downloading');
      await _save();
      _check(job);
      if (!isSupported) throw _unsupported;
      final request = http.Request('GET', Uri.parse(job.item.sourceUrl));
      request.headers.addAll(_headers);
      final response =
          await job.client!.send(request).timeout(const Duration(seconds: 25));
      _check(job);
      if (response.statusCode == 429 || response.statusCode == 503) {
        _pauseHost(job.item.sourceUrl, response.headers['retry-after']);
      }
      if (response.statusCode < 200 || response.statusCode >= 300) {
        throw OfflineDownloadException(_messageForStatus(response.statusCode));
      }
      final mime = response.headers['content-type']?.toLowerCase() ?? '';
      if (['mpegurl', 'm3u8', 'html', 'json', 'dash+xml'].any(mime.contains)) {
        throw const OfflineDownloadException(
            'El servidor no devolvió un archivo de video directo.');
      }
      await _deleteOwnedFile(tempPath);
      _check(job);
      sink = File(tempPath).openWrite();
      // IOSink exposes failures both on addStream/close and on done. Attach the
      // latter immediately, including when a cancellation closes HTTP while a
      // disk write is paused; the awaited operations still report the failure.
      sink.done.ignore();
      final total = response.contentLength ?? 0;
      var received = 0;
      final progressClock = Stopwatch()..start();
      var lastUpdateUs = -450000;
      // Bound small packet writes without buffering the video. addStream keeps
      // disk backpressure; a source packet is never split into more writes.
      await sink.addStream(_coalescedStream(
          _checkedStream(
              response.stream.timeout(const Duration(seconds: 60)), job,
              (bytes) {
            received += bytes;
            final nowUs = progressClock.elapsedMicroseconds;
            if (nowUs - lastUpdateUs >= 450000) {
              lastUpdateUs = nowUs;
              _update(job, bytesReceived: received, totalBytes: total);
            }
          }),
          job));
      await sink.flush();
      await sink.close();
      sink = null;
      _check(job);
      if (received == 0 || (total > 0 && received != total)) {
        throw const OfflineDownloadException(
            'El archivo llegó vacío o incompleto. Puedes reintentar.');
      }
      if (response.statusCode == 206 &&
          response.headers['content-range'] !=
              'bytes 0-${received - 1}/$received') {
        throw const OfflineDownloadException(
            'El servidor devolvió solo una parte del video.');
      }
      await _deleteOwnedFile(job.item.localPath);
      _check(job);
      await File(tempPath).rename(job.item.localPath);
      renamed = true;
      _check(job);
      _update(job,
          status: 'completed', bytesReceived: received, totalBytes: received);
      await _save();
      _check(job);
      completed = job.item;
    } catch (error) {
      failure = error;
      try {
        await sink?.close();
      } catch (_) {/* Preserve original failure. */}
      try {
        await _deleteOwnedFile(tempPath);
      } catch (_) {/* Still release the client. */}
      if (renamed && !job.canceled && !_disposed && job.item.isCompleted) {
        // The download is valid. Its earlier persisted 'downloading' row and
        // final path let load() recover if saving the final metadata failed.
        completed = job.item;
      } else {
        await _recordFailure(job, error);
      }
    } finally {
      job.client?.close();
      job.client = null;
      _running--;
      job.running = false;
      // Delete/clear and duplicate callers must wait until client and sink close.
      _finish(job,
          value: completed,
          error: completed == null ? _publicError(job, failure) : null);
      _pump();
    }
  }

  Stream<List<int>> _coalescedStream(
      Stream<List<int>> source, _DownloadJob job) async* {
    final pending = BytesBuilder(copy: false);
    final sinceWrite = Stopwatch()..start();
    await for (final chunk in source) {
      _check(job);
      if (pending.isEmpty && chunk.length >= _writeBufferBytes) {
        // Preserve large native chunks; copying them would add work and memory.
        yield chunk;
        sinceWrite.reset();
      } else {
        pending.add(chunk);
        if (pending.length >= _writeBufferBytes ||
            sinceWrite.elapsedMilliseconds >= 100) {
          yield pending.takeBytes();
          sinceWrite.reset();
        }
      }
    }
    _check(job);
    if (pending.isNotEmpty) yield pending.takeBytes();
  }

  Stream<List<int>> _checkedStream(Stream<List<int>> source, _DownloadJob job,
      void Function(int) progress) async* {
    final iterator = StreamIterator<List<int>>(source);
    job.cancelStream = iterator.cancel;
    final prefix = <int>[];
    var remainder = <int>[];
    try {
      while (prefix.length < 512 && await iterator.moveNext()) {
        _check(job);
        final chunk = iterator.current;
        final take = (512 - prefix.length).clamp(0, chunk.length);
        prefix.addAll(chunk.take(take));
        remainder = chunk.skip(take).toList();
        final text =
            utf8.decode(prefix, allowMalformed: true).trimLeft().toLowerCase();
        if (prefix.length >= 16 &&
            !text.startsWith('<') &&
            !text.startsWith('#') &&
            text.isNotEmpty) {
          break;
        }
      }
      final text = utf8
          .decode(prefix, allowMalformed: true)
          .replaceFirst('\uFEFF', '')
          .trimLeft()
          .toLowerCase();
      if (text.startsWith('#extm3u') ||
          text.startsWith('<!doctype html') ||
          text.startsWith('<html') ||
          text.startsWith('<?xml')) {
        throw const OfflineDownloadException(
            'El enlace devolvió una lista o página en vez del video.');
      }
      for (final chunk in [prefix, remainder]) {
        _check(job);
        if (chunk.isNotEmpty) {
          progress(chunk.length);
          yield chunk;
        }
      }
      while (await iterator.moveNext()) {
        _check(job);
        final chunk = iterator.current;
        progress(chunk.length);
        yield chunk;
      }
    } finally {
      job.cancelStream = null;
      await iterator.cancel();
    }
  }

  void _update(_DownloadJob job,
      {String? status, int? bytesReceived, int? totalBytes}) {
    _check(job);
    job.item = job.item.copyWith(
        status: status,
        bytesReceived: bytesReceived,
        totalBytes: totalBytes,
        updatedAt: DateTime.now(),
        clearError: true);
    _items[job.item.key] = job.item;
    _notify();
  }

  Future<void> _recordFailure(_DownloadJob job, Object error) async {
    if (job.canceled || _disposed || !identical(_jobs[job.item.key], job)) {
      return;
    }
    if (job.item.queueOrder <= 0) return;
    job.item = job.item.copyWith(
        status: 'failed',
        bytesReceived: 0,
        totalBytes: 0,
        error: _messageForError(error),
        updatedAt: DateTime.now());
    _items[job.item.key] = job.item;
    try {
      await _save();
    } catch (_) {/* Do not strand a job on storage failure. */}
    _notify();
  }

  Object _publicError(_DownloadJob job, Object? error) => job.canceled
      ? const OfflineDownloadException('Descarga cancelada.')
      : OfflineDownloadException(_messageForError(error));

  void _finish(_DownloadJob job, {OfflineDownloadItem? value, Object? error}) {
    if (identical(_jobs[job.item.key], job)) _jobs.remove(job.item.key);
    if (!job.result.isCompleted) {
      if (error != null) {
        job.result.completeError(error);
      } else if (value != null) {
        job.result.complete(value);
      } else {
        job.result.completeError(
            const OfflineDownloadException('Descarga cancelada.'));
      }
    }
    if (!job.settled.isCompleted) job.settled.complete();
  }

  void _check(_DownloadJob job) {
    if (job.canceled || _disposed || !identical(_jobs[job.item.key], job)) {
      throw const OfflineDownloadException('Descarga cancelada.');
    }
  }

  Future<void> _cancel(_DownloadJob job) async {
    job.canceled = true;
    final canceling = job.cancelStream?.call();
    job.client?.close();
    try {
      await canceling;
    } catch (_) {
      // The running job owns stream errors and waits for sink/file cleanup.
    }
    if (job.ready && !job.running) _finish(job, error: _publicError(job, null));
    await job.settled.future;
  }

  Future<void> retry(OfflineDownloadItem item) => startDownload(
        type: item.type,
        contentId: item.contentId,
        title: item.title,
        imageUrl: item.imageUrl,
        sourceUrl: item.sourceUrl,
        parentId: item.parentId,
        parentTitle: item.parentTitle,
        parentImageUrl: item.parentImageUrl,
        seasonTitle: item.seasonTitle,
        accountKey: item.accountKey,
        seasonNumber: item.seasonNumber,
        episodeNumber: item.episodeNumber,
      );

  Future<void> delete(OfflineDownloadItem item) {
    if (_clearFuture != null) return _clearFuture!;
    final current = _deletions[item.key];
    if (current != null) return current;
    final future = _delete(item.key).whenComplete(() {
      _deletions.remove(item.key);
    });
    _deletions[item.key] = future;
    return future;
  }

  Future<void> _delete(String key) async {
    await load();
    final job = _jobs[key];
    if (job != null) await _cancel(job);
    final item = _items[key] ?? job?.item;
    if (item?.localPath.isNotEmpty ?? false) {
      await _deleteOwnedFile(item!.localPath);
      await _deleteOwnedFile('${item.localPath}.part');
    }
    _items.remove(key);
    await _save();
    _notify();
    _pump();
  }

  Future<void> clearAll() {
    if (_clearFuture != null) return _clearFuture!;
    _clearing = true;
    final future = _clear().whenComplete(() {
      _clearing = false;
      _clearFuture = null;
    });
    _clearFuture = future;
    return future;
  }

  Future<void> _clear() async {
    // Explicit app-data reset must also remove downloads left by older builds.
    await (_loadFuture ??= _load());
    _cooldownTimer?.cancel();
    await Future.wait(_jobs.values.toList().map(_cancel));
    await Future.wait(_deletions.values.toList());
    for (final item in _items.values.toList()) {
      if (item.localPath.isNotEmpty) {
        await _deleteOwnedFile(item.localPath);
        await _deleteOwnedFile('${item.localPath}.part');
      }
    }
    _items.clear();
    _nextQueueOrder = 1;
    await _save();
    _notify();
  }

  String? playbackUrl(OfflineDownloadItem item) => isSupported &&
          item.isCompleted &&
          item.localPath.isNotEmpty &&
          File(item.localPath).existsSync()
      ? Uri.file(item.localPath).toString()
      : null;

  Future<Directory> _directory() => _directoryFuture ??= () async {
        try {
          final directory = _testDirectory ??
              Directory(p.join((await getApplicationSupportDirectory()).path,
                  'offline_downloads'));
          await directory.create(recursive: true);
          return directory;
        } catch (_) {
          // Storage may become available again without restarting the app.
          _directoryFuture = null;
          rethrow;
        }
      }();

  Future<bool> _ownsPath(String path) async {
    if (path.isEmpty) return false;
    return p.isWithin(p.normalize(p.absolute((await _directory()).path)),
        p.normalize(p.absolute(path)));
  }

  Future<void> _deleteOwnedFile(String path) async {
    if (!await _ownsPath(path)) return;
    final file = File(path);
    if (await file.exists()) await file.delete();
  }

  Future<void> _save() {
    final snapshot = jsonEncode(downloads.map((e) => e.toJson()).toList());
    final write = _persistTail.catchError((Object _) {}).then((_) async {
      if (_writeManifest != null) {
        await _writeManifest(snapshot);
      } else if (!await (await SharedPreferences.getInstance())
          .setString(_prefsKey, snapshot)) {
        throw const OfflineDownloadException(
            'No se pudo guardar el estado de las descargas.');
      }
    });
    _persistTail = write;
    return write;
  }

  String _filePath(Directory directory, OfflineDownloadItem item) {
    final account = item.accountKey.isEmpty
        ? 'legacy'
        : 'cuenta_${_hash(item.accountKey).substring(0, 24)}';
    final folders = <String>[directory.path, account];
    if (item.type == 'episode' ||
        item.type == 'series' ||
        item.parentId != null) {
      final parentId = item.parentId?.trim() ?? '';
      final parentTitle = item.parentTitle?.trim() ?? '';
      final seriesIdentity = parentId.isNotEmpty
          ? parentId
          : parentTitle.isNotEmpty
              ? parentTitle.toLowerCase()
              : item.contentId;
      folders.add('series');
      folders.add(
          '${_component(parentTitle.isEmpty ? 'Serie' : parentTitle, 28)}_${_hash(seriesIdentity).substring(0, 12)}');
      folders.add(
          'Temporada_${item.seasonNumber ?? _component(item.seasonTitle ?? 'sin_numero', 20)}');
    } else {
      folders.add('peliculas');
    }
    final episode = item.episodeNumber != null
        ? 'E${item.episodeNumber.toString().padLeft(2, '0')}_'
        : '';
    folders.add(
        '$episode${_component(item.title, 40)}_${_hash(item.key).substring(0, 20)}${_extension(item.sourceUrl)}');
    return p.joinAll(folders);
  }

  static String _component(String value, int limit) {
    var name = value
        .replaceAll(RegExp(r'[<>:"/\\|?*\x00-\x1f]'), '_')
        .replaceAll(RegExp(r'\s+'), ' ')
        .trim()
        .replaceAll(RegExp(r'[. ]+$'), '');
    name = String.fromCharCodes(name.runes.take(limit));
    if (name.isEmpty) name = 'contenido';
    if (RegExp(r'^(con|prn|aux|nul|com[1-9]|lpt[1-9])$', caseSensitive: false)
        .hasMatch(name)) {
      name = '_$name';
    }
    return name;
  }

  static String _hash(String value) =>
      sha256.convert(utf8.encode(value)).toString();
  static String _keyFor(String type, String id, String scope) =>
      scope.isEmpty ? '$type|$id' : 'account:${_hash(scope)}|$type|$id';
  static String _normalizeAccountKey(String key) {
    final match = RegExp(r'^xtream\|(.+)\|([^|]+)$').firstMatch(key.trim());
    if (match == null) return key.trim();
    return 'xtream|${match[1]!.toLowerCase().replaceAll(RegExp(r'/+$'), '')}|${match[2]!.trim().toLowerCase()}';
  }

  static String _legacyAccountScope(OfflineDownloadItem item) {
    final uri = Uri.tryParse(item.sourceUrl);
    if (uri == null ||
        !['http', 'https'].contains(uri.scheme) ||
        uri.userInfo.isNotEmpty) {
      return '';
    }
    final parts = uri.pathSegments;
    if (parts.length < 4) return '';
    final marker = parts.length - 4;
    if (parts[marker] != (item.type == 'vod' ? 'movie' : 'series') ||
        parts[marker + 1].isEmpty ||
        parts[marker + 2].isEmpty ||
        parts.last.split('.').first != item.contentId) {
      return '';
    }
    final basePath = parts.take(marker).join('/');
    final base = Uri(
            scheme: uri.scheme,
            host: uri.host,
            port: uri.hasPort ? uri.port : null,
            path: basePath.isEmpty ? '' : '/$basePath')
        .toString();
    return _normalizeAccountKey('xtream|$base|${parts[marker + 1]}');
  }

  static bool _isManifest(String source) =>
      RegExp(r'\.(m3u8?|mpd)$', caseSensitive: false)
          .hasMatch(Uri.tryParse(source)?.path ?? source);
  static String _extension(String source) {
    final extension =
        p.extension(Uri.tryParse(source)?.path ?? '').toLowerCase();
    return {'.mp4', '.mkv', '.avi', '.mov', '.ts', '.m4v', '.webm'}
            .contains(extension)
        ? extension
        : '.mp4';
  }

  static String _hostKey(String source) {
    final uri = Uri.tryParse(source);
    return uri == null ? '' : '${uri.scheme}://${uri.host}:${uri.port}';
  }

  void _pauseHost(String source, String? retryAfter) {
    final seconds = int.tryParse(retryAfter ?? '');
    DateTime until;
    if (seconds != null) {
      until = DateTime.now().add(Duration(seconds: seconds < 1 ? 1 : seconds));
    } else {
      DateTime? date;
      try {
        date = HttpDate.parse(retryAfter ?? '');
      } catch (_) {/* Use bounded default cooldown. */}
      until = date != null && date.isAfter(DateTime.now())
          ? date
          : DateTime.now().add(const Duration(seconds: 30));
    }
    final key = _hostKey(source);
    if (_hostCooldowns[key] == null || until.isAfter(_hostCooldowns[key]!)) {
      _hostCooldowns[key] = until;
    }
  }

  static String _messageForStatus(int code) => switch (code) {
        401 || 403 => 'El servidor rechazó el acceso a este archivo.',
        404 => 'El archivo ya no está disponible en el servidor.',
        429 ||
        503 =>
          'El servidor está ocupado. Las siguientes descargas esperarán antes de continuar.',
        _ => 'No se pudo descargar el archivo (HTTP $code).',
      };
  static String _messageForError(Object? error) => error
          is OfflineDownloadException
      ? error.message
      : error is TimeoutException
          ? 'El servidor tardó demasiado. Puedes reintentar.'
          : 'No se pudo completar la descarga. Comprueba la conexión y el espacio disponible.';
  void _notify() {
    if (!_disposed) notifyListeners();
  }

  @override
  void dispose() {
    _disposed = true;
    _cooldownTimer?.cancel();
    for (final job in _jobs.values.toList()) {
      job.canceled = true;
      final canceling = job.cancelStream?.call();
      job.client?.close();
      canceling?.ignore();
      if (job.ready && !job.running) {
        _finish(job, error: _publicError(job, null));
      }
    }
    super.dispose();
  }
}

class _DownloadJob {
  _DownloadJob(this.arrival, this.item);
  final int arrival;
  OfflineDownloadItem item;
  final result = Completer<OfflineDownloadItem>();
  final settled = Completer<void>();
  http.Client? client;
  Future<void> Function()? cancelStream;
  bool ready = false;
  bool running = false;
  bool canceled = false;
}
