import 'dart:async';
import 'dart:collection';
import 'dart:typed_data';

import 'package:flutter_cache_manager/flutter_cache_manager.dart';
import 'package:http/http.dart' as http;

/// A request belongs to its visible cards. Recycling the last card removes
/// queued work and aborts HTTP without closing the shared connection pool.
class VisibleArtworkLoader {
  VisibleArtworkLoader({
    required this.maxConcurrent,
    required this.readCache,
    required this.writeCache,
    http.Client? client,
    this.maxConcurrentCacheLookups = 2,
    this.networkDefer = Duration.zero,
    this.timeout = const Duration(seconds: 12),
    this.maxImageBytes = 8 * 1024 * 1024,
  })  : assert(maxConcurrent > 0),
        assert(maxConcurrentCacheLookups > 0),
        _client = client ?? http.Client();

  final int maxConcurrent;
  final int maxConcurrentCacheLookups;
  final Duration networkDefer;
  final Duration timeout;
  final int maxImageBytes;
  final Future<FileInfo?> Function(String url) readCache;
  final Future<FileInfo> Function(String url, Uint8List bytes, String extension)
      writeCache;
  final http.Client _client;
  final Map<String, _ArtworkJob> _jobs = {};
  final Queue<_ArtworkJob> _pendingCache = Queue();
  final Queue<_ArtworkJob> _pendingNetwork = Queue();
  int _readingCache = 0;
  int _downloading = 0;
  bool _disposed = false;

  ArtworkLease acquire(String url) {
    if (_disposed) throw StateError('Artwork loader is disposed');
    final job = _jobs.putIfAbsent(url, () {
      final created = _ArtworkJob(url);
      _pendingCache.add(created);
      return created;
    });
    job.references++;
    _pump();
    return ArtworkLease(job.result.future, () => _release(job));
  }

  void _release(_ArtworkJob job) {
    if (job.references == 0) return;
    if (--job.references > 0) return;
    if (identical(_jobs[job.url], job)) _jobs.remove(job.url);
    _pendingCache.remove(job);
    _pendingNetwork.remove(job);
    job.cancel();
  }

  void _pump() {
    if (_disposed) return;
    while (
        _readingCache < maxConcurrentCacheLookups && _pendingCache.isNotEmpty) {
      final job = _pendingCache.removeFirst();
      if (job.references == 0) continue;
      _readingCache++;
      unawaited(_lookupCache(job));
    }
    while (_downloading < maxConcurrent && _pendingNetwork.isNotEmpty) {
      final job = _pendingNetwork.removeFirst();
      if (job.references == 0) continue;
      _downloading++;
      unawaited(_download(job));
    }
  }

  Future<void> _lookupCache(_ArtworkJob job) async {
    try {
      // Separate, bounded disk capacity lets cached visible posters display
      // even when every HTTP slot is occupied by a slow/missing remote image.
      final cached = await readCache(job.url);
      if (job.references == 0) return;
      if (cached != null && await cached.file.exists()) {
        if (job.references > 0) job.complete(cached);
        return;
      }
    } catch (_) {
      // A stale/unreadable cache entry may still be fetched from the server.
    } finally {
      if (job.references > 0 && !job.result.isCompleted && !_disposed) {
        if (networkDefer == Duration.zero) {
          _pendingNetwork.add(job);
        } else {
          // Disk hits above display immediately. Only a real network miss is
          // deferred, so cards recycled during a fling never start HTTP.
          job.networkTimer = Timer(networkDefer, () {
            job.networkTimer = null;
            if (!_disposed && job.references > 0) {
              _pendingNetwork.add(job);
              _pump();
            }
          });
        }
      }
      _readingCache--;
      _pump();
    }
  }

  Future<void> _download(_ArtworkJob job) async {
    Timer? deadline;
    try {
      deadline = Timer(timeout, job.cancel);
      final request = http.AbortableRequest(
        'GET',
        Uri.parse(job.url),
        abortTrigger: job.aborted.future,
      );
      final response = await _client.send(request);
      if (response.statusCode != 200 ||
          (response.contentLength ?? 0) > maxImageBytes) {
        job.cancel();
        await response.stream.listen(null).cancel();
        return;
      }
      final bytes = BytesBuilder(copy: false);
      await for (final chunk in response.stream) {
        if (job.references == 0 ||
            bytes.length + chunk.length > maxImageBytes) {
          job.cancel();
          return;
        }
        bytes.add(chunk);
      }
      if (job.references == 0 || job.aborted.isCompleted) return;
      deadline.cancel();
      final mime = response.headers['content-type']?.split(';').first.trim();
      final extension = switch (mime) {
        'image/png' => 'png',
        'image/webp' => 'webp',
        'image/gif' => 'gif',
        _ => 'jpg',
      };
      final info = await writeCache(job.url, bytes.takeBytes(), extension);
      if (job.references > 0) job.complete(info);
    } catch (_) {
      // A missing poster must not interrupt navigation. No retry loop: the
      // next visit can request it again; cancellation never caches a partial.
    } finally {
      deadline?.cancel();
      job.complete(null);
      _downloading--;
      _pump();
    }
  }

  void dispose() {
    if (_disposed) return;
    _disposed = true;
    for (final job in _jobs.values) {
      job.references = 0;
      job.cancel();
    }
    _pendingCache.clear();
    _pendingNetwork.clear();
    _jobs.clear();
    _client.close();
  }
}

class ArtworkLease {
  ArtworkLease(this.result, this._release);
  final Future<FileInfo?> result;
  final void Function() _release;
  bool _released = false;

  void release() {
    if (_released) return;
    _released = true;
    _release();
  }
}

class _ArtworkJob {
  _ArtworkJob(this.url);
  final String url;
  final result = Completer<FileInfo?>();
  final aborted = Completer<void>();
  int references = 0;
  Timer? networkTimer;

  void complete(FileInfo? info) {
    if (!result.isCompleted) result.complete(info);
  }

  void cancel() {
    networkTimer?.cancel();
    networkTimer = null;
    if (!aborted.isCompleted) aborted.complete();
    complete(null);
  }
}
