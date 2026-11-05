import 'package:flutter/services.dart';

class LocalMediaItem {
  final String uri;
  final String name;
  final String mimeType;
  final int sizeBytes;

  const LocalMediaItem({
    required this.uri,
    required this.name,
    required this.mimeType,
    required this.sizeBytes,
  });

  bool get isImage => mimeType.toLowerCase().startsWith('image/');
  bool get isVideo => mimeType.toLowerCase().startsWith('video/');
  bool get isAudio => mimeType.toLowerCase().startsWith('audio/');
  bool get canPlay => isVideo || isAudio;

  factory LocalMediaItem.fromMap(Map<dynamic, dynamic> map) {
    return LocalMediaItem(
      uri: '${map['uri'] ?? ''}',
      name: '${map['name'] ?? 'Archivo local'}',
      mimeType: '${map['mimeType'] ?? ''}',
      sizeBytes: (map['sizeBytes'] as num?)?.toInt() ?? 0,
    );
  }
}

class LocalMediaService {
  LocalMediaService._();

  static const _channel = MethodChannel('nexo/local_media');

  static Future<List<LocalMediaItem>> list() async {
    final raw = await _channel.invokeMethod<List<dynamic>>('list') ?? const [];
    return raw
        .whereType<Map>()
        .map(LocalMediaItem.fromMap)
        .where((item) => item.uri.isNotEmpty)
        .toList();
  }

  static Future<List<LocalMediaItem>> pick() async {
    final raw = await _channel.invokeMethod<List<dynamic>>('pick') ?? const [];
    return raw
        .whereType<Map>()
        .map(LocalMediaItem.fromMap)
        .where((item) => item.uri.isNotEmpty)
        .toList();
  }

  static Future<void> remove(String uri) async {
    await _channel.invokeMethod<void>('remove', {'uri': uri});
  }

  static Future<Uint8List?> thumbnail(String uri) async {
    final bytes = await _channel.invokeMethod<Uint8List>(
      'thumbnail',
      {'uri': uri},
    );
    return bytes;
  }
}
