import 'dart:async';
import 'dart:convert';
import 'dart:developer' as developer;
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:path_provider/path_provider.dart';

class StoredContentCacheValue {
  final String key;
  final String accountKey;
  final String scope;
  final DateTime savedAt;
  final dynamic value;

  const StoredContentCacheValue({
    required this.key,
    required this.accountKey,
    required this.scope,
    required this.savedAt,
    required this.value,
  });
}

/// Persistent catalog cache without native database dependencies.
///
/// Each catalog is kept in its own internal JSON file. This avoids loading or
/// rewriting unrelated catalogs, keeps large Xtream responses off shared
/// preferences, and remains compatible with Android TV 16 KB page devices.
class ContentCacheStore {
  ContentCacheStore._();

  static final ContentCacheStore instance = ContentCacheStore._();

  final Map<String, StoredContentCacheValue> _webValues = {};
  Future<Directory?>? _opening;
  Future<void> _writeQueue = Future<void>.value();

  Future<List<StoredContentCacheValue>> loadAll(
      {Set<String> skipKeys = const {}}) async {
    if (kIsWeb) {
      return _webValues.values
          .where((value) => !skipKeys.contains(value.key))
          .toList(growable: false);
    }
    final directory = await _open();
    if (directory == null || !await directory.exists()) return const [];

    final values = <StoredContentCacheValue>[];
    try {
      final files = <File>[];
      final skipFiles = skipKeys.map(_fileName).toSet();
      await for (final entity in directory.list(followLinks: false)) {
        if (entity is! File || !entity.path.endsWith('.json')) continue;
        if (skipFiles.contains(entity.uri.pathSegments.last)) continue;
        files.add(entity);
      }
      // Two files at a time keeps startup fast without duplicating every
      // large catalog in memory on 1-2 GB TV boxes.
      for (var start = 0; start < files.length; start += 2) {
        final end = (start + 2).clamp(0, files.length);
        final batch = await Future.wait(
          files.sublist(start, end).map(_readFile),
        );
        values.addAll(batch.whereType<StoredContentCacheValue>());
      }
    } catch (error) {
      developer.log(
        'content_cache_load_failed type=${error.runtimeType}',
        name: 'NexoCacheStore',
      );
    }
    return values;
  }

  Future<StoredContentCacheValue?> read(String key) async {
    if (kIsWeb) return _webValues[key];
    final directory = await _open();
    if (directory == null) return null;
    return _readFile(
        File('${directory.path}${Platform.pathSeparator}${_fileName(key)}'));
  }

  Future<void> put({
    required String key,
    required String accountKey,
    required String scope,
    required dynamic value,
    DateTime? savedAt,
  }) {
    return putMany([
      StoredContentCacheValue(
        key: key,
        accountKey: accountKey,
        scope: scope,
        savedAt: savedAt ?? DateTime.now(),
        value: value,
      ),
    ]);
  }

  Future<void> putMany(Iterable<StoredContentCacheValue> values) {
    final snapshot = values.toList(growable: false);
    if (snapshot.isEmpty) return Future<void>.value();
    return _queueWrite(() async {
      if (kIsWeb) {
        for (final value in snapshot) {
          _webValues[value.key] = value;
        }
        return;
      }

      final directory = await _open();
      if (directory == null) return;
      for (final value in snapshot) {
        try {
          final payload = _encode(value);
          final encoded = value.scope.startsWith('series_info_') ||
                  (value.value is List && (value.value as List).length >= 40)
              ? await compute(_encodeStoredContentCache, payload)
              : jsonEncode(payload);
          final target = File(
            '${directory.path}${Platform.pathSeparator}${_fileName(value.key)}',
          );
          final temporary = File('${target.path}.tmp');
          await temporary.writeAsString(
            encoded,
            flush: true,
          );
          if (await target.exists()) await target.delete();
          await temporary.rename(target.path);
        } catch (error) {
          developer.log(
            'content_cache_write_failed type=${error.runtimeType}',
            name: 'NexoCacheStore',
          );
        }
      }
    });
  }

  Future<void> deleteByPrefix(String prefix) {
    return _queueWrite(() async {
      if (kIsWeb) {
        _webValues.removeWhere((key, _) => key.startsWith(prefix));
        return;
      }
      final directory = await _open();
      if (directory == null || !await directory.exists()) return;
      await for (final entity in directory.list(followLinks: false)) {
        if (entity is! File || !entity.path.endsWith('.json')) continue;
        final value = await _readFile(entity);
        if (value != null && value.key.startsWith(prefix)) {
          await _deleteIfPresent(entity);
        }
      }
    });
  }

  Future<void> deleteKeys(Iterable<String> keys) {
    final list = keys.toSet();
    if (list.isEmpty) return Future<void>.value();
    return _queueWrite(() async {
      if (kIsWeb) {
        for (final key in list) {
          _webValues.remove(key);
        }
        return;
      }
      final directory = await _open();
      if (directory == null) return;
      for (final key in list) {
        await _deleteIfPresent(
          File('${directory.path}${Platform.pathSeparator}${_fileName(key)}'),
        );
      }
    });
  }

  Future<void> deleteAll() {
    return _queueWrite(() async {
      _webValues.clear();
      if (kIsWeb) return;
      final directory = await _open();
      if (directory == null || !await directory.exists()) return;
      await for (final entity in directory.list(followLinks: false)) {
        if (entity is File) await _deleteIfPresent(entity);
      }
    });
  }

  Future<StoredContentCacheValue?> _readFile(File file) async {
    try {
      if (!await file.exists()) return null;
      final bytes = await file.readAsBytes();
      final decoded = bytes.length >= 64 * 1024
          ? await compute(_decodeStoredContentCache, bytes)
          : jsonDecode(utf8.decode(bytes));
      if (decoded is! Map) return null;
      final map = Map<String, dynamic>.from(decoded);
      final key = '${map['key'] ?? ''}';
      if (key.isEmpty) return null;
      return StoredContentCacheValue(
        key: key,
        accountKey: '${map['accountKey'] ?? ''}',
        scope: '${map['scope'] ?? ''}',
        savedAt: DateTime.tryParse('${map['savedAt'] ?? ''}') ?? DateTime(2000),
        value: map['value'],
      );
    } catch (_) {
      return null;
    }
  }

  Map<String, dynamic> _encode(StoredContentCacheValue value) => {
        'key': value.key,
        'accountKey': value.accountKey,
        'scope': value.scope,
        'savedAt': value.savedAt.toIso8601String(),
        'value': value.value,
      };

  Future<Directory?> _open() {
    final opening = _opening;
    if (opening != null) return opening;
    _opening = _openInternal();
    return _opening!;
  }

  Future<Directory?> _openInternal() async {
    try {
      final root = await getApplicationSupportDirectory();
      final directory = Directory(
        '${root.path}${Platform.pathSeparator}nexo_content_cache_v2',
      );
      if (!await directory.exists()) await directory.create(recursive: true);
      return directory;
    } catch (error) {
      developer.log(
        'content_cache_open_failed type=${error.runtimeType}',
        name: 'NexoCacheStore',
      );
      _opening = null;
      return null;
    }
  }

  Future<void> _deleteIfPresent(File file) async {
    try {
      if (await file.exists()) await file.delete();
    } catch (_) {}
  }

  Future<void> _queueWrite(Future<void> Function() action) {
    final operation = _writeQueue.then((_) => action());
    _writeQueue = operation.catchError((_) {});
    return operation;
  }

  String _fileName(String key) {
    var hash = 0xcbf29ce484222325;
    for (final byte in utf8.encode(key)) {
      hash ^= byte;
      hash = (hash * 0x100000001b3) & 0xffffffffffffffff;
    }
    return '${hash.toRadixString(16).padLeft(16, '0')}.json';
  }
}

String _encodeStoredContentCache(Map<String, dynamic> payload) =>
    jsonEncode(payload);

dynamic _decodeStoredContentCache(Uint8List bytes) =>
    jsonDecode(utf8.decode(bytes));
