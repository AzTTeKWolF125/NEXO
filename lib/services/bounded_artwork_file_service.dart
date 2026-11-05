import 'dart:async';
import 'dart:io';

import 'package:flutter_cache_manager/flutter_cache_manager.dart';
import 'package:http/http.dart' as http;

/// Original detail/backdrop images use the same transfer limits as cards.
/// Finish the bounded transfer before handing it to CacheManager: interrupted
/// HTTP must not leave an unindexed, partial image on disk.
class BoundedArtworkFileService extends FileService {
  BoundedArtworkFileService({
    http.Client? client,
    this.maximumBytes = 8 * 1024 * 1024,
    this.timeout = const Duration(seconds: 12),
  }) : _client = client ?? http.Client();

  final http.Client _client;
  final int maximumBytes;
  final Duration timeout;

  @override
  Future<FileServiceResponse> get(String url,
      {Map<String, String>? headers}) async {
    final aborted = Completer<void>();
    void abort() {
      if (!aborted.isCompleted) aborted.complete();
    }

    final deadline = Timer(timeout, abort);
    try {
      final request = http.AbortableRequest('GET', Uri.parse(url),
          abortTrigger: aborted.future);
      if (headers != null) request.headers.addAll(headers);
      final response = await _client.send(request);
      final metadata = HttpGetResponse(response);
      if (response.statusCode != HttpStatus.ok &&
          response.statusCode != HttpStatus.accepted) {
        // CacheManager handles 304/status errors; do not download error pages.
        abort();
        await response.stream.listen(null).cancel();
        return _BufferedArtworkResponse(metadata, const []);
      }
      if ((response.contentLength ?? 0) > maximumBytes) {
        abort();
        await response.stream.listen(null).cancel();
        throw const HttpException('Artwork exceeds transfer limit');
      }
      final chunks = <List<int>>[];
      var bytes = 0;
      await for (final chunk in response.stream) {
        bytes += chunk.length;
        if (bytes > maximumBytes) {
          abort();
          throw const HttpException('Artwork exceeds transfer limit');
        }
        chunks.add(chunk);
      }
      return _BufferedArtworkResponse(metadata, chunks);
    } finally {
      deadline.cancel();
    }
  }
}

class _BufferedArtworkResponse implements FileServiceResponse {
  _BufferedArtworkResponse(this.metadata, this.chunks);
  final FileServiceResponse metadata;
  final List<List<int>> chunks;

  @override
  Stream<List<int>> get content => Stream.fromIterable(chunks);
  @override
  int? get contentLength => metadata.contentLength;
  @override
  int get statusCode => metadata.statusCode;
  @override
  DateTime get validTill => metadata.validTill;
  @override
  String? get eTag => metadata.eTag;
  @override
  String get fileExtension => metadata.fileExtension;
}
