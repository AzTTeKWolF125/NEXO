class OfflineDownloadItem {
  final String key;
  final String contentId;
  final String type;
  final String title;
  final String imageUrl;
  final String sourceUrl;
  final String localPath;
  final String? parentId;
  final String? parentTitle;
  final String parentImageUrl;
  final String? seasonTitle;
  final String status;
  final int bytesReceived;
  final int totalBytes;
  final String? error;
  final DateTime createdAt;
  final DateTime updatedAt;
  final int queueOrder;
  final String accountKey;
  final int? seasonNumber;
  final int? episodeNumber;

  const OfflineDownloadItem({
    required this.key,
    required this.contentId,
    required this.type,
    required this.title,
    required this.imageUrl,
    required this.sourceUrl,
    required this.localPath,
    required this.status,
    required this.bytesReceived,
    required this.totalBytes,
    required this.createdAt,
    required this.updatedAt,
    this.parentId,
    this.parentTitle,
    this.parentImageUrl = '',
    this.seasonTitle,
    this.error,
    this.queueOrder = 0,
    this.accountKey = '',
    this.seasonNumber,
    this.episodeNumber,
  });

  bool get isDownloading => status == 'downloading';
  bool get isCompleted => status == 'completed';
  bool get isFailed => status == 'failed';
  bool get isQueued => status == 'queued';
  bool get isPending => isQueued || isDownloading;

  double get progress {
    if (totalBytes <= 0) return isCompleted ? 1 : 0;
    return (bytesReceived / totalBytes).clamp(0.0, 1.0);
  }

  String get progressLabel {
    if (isQueued) return 'En cola';
    if (isCompleted) return 'Listo';
    if (totalBytes <= 0) {
      if (bytesReceived <= 0) return 'Descargando...';
      return '${_formatBytes(bytesReceived)} descargados';
    }
    return '${(progress * 100).floor()}% (${_formatBytes(bytesReceived)} / ${_formatBytes(totalBytes)})';
  }

  String _formatBytes(int bytes) {
    if (bytes >= 1024 * 1024 * 1024) {
      return '${(bytes / (1024 * 1024 * 1024)).toStringAsFixed(1)} GB';
    }
    if (bytes >= 1024 * 1024) {
      return '${(bytes / (1024 * 1024)).toStringAsFixed(1)} MB';
    }
    if (bytes >= 1024) {
      return '${(bytes / 1024).toStringAsFixed(1)} KB';
    }
    return '$bytes B';
  }

  OfflineDownloadItem copyWith({
    String? key,
    String? contentId,
    String? type,
    String? title,
    String? imageUrl,
    String? sourceUrl,
    String? localPath,
    String? parentId,
    String? parentTitle,
    String? parentImageUrl,
    String? seasonTitle,
    String? status,
    int? bytesReceived,
    int? totalBytes,
    String? error,
    DateTime? createdAt,
    DateTime? updatedAt,
    int? queueOrder,
    String? accountKey,
    int? seasonNumber,
    int? episodeNumber,
    bool clearError = false,
  }) {
    return OfflineDownloadItem(
      key: key ?? this.key,
      contentId: contentId ?? this.contentId,
      type: type ?? this.type,
      title: title ?? this.title,
      imageUrl: imageUrl ?? this.imageUrl,
      sourceUrl: sourceUrl ?? this.sourceUrl,
      localPath: localPath ?? this.localPath,
      parentId: parentId ?? this.parentId,
      parentTitle: parentTitle ?? this.parentTitle,
      parentImageUrl: parentImageUrl ?? this.parentImageUrl,
      seasonTitle: seasonTitle ?? this.seasonTitle,
      status: status ?? this.status,
      bytesReceived: bytesReceived ?? this.bytesReceived,
      totalBytes: totalBytes ?? this.totalBytes,
      error: clearError ? null : error ?? this.error,
      createdAt: createdAt ?? this.createdAt,
      updatedAt: updatedAt ?? this.updatedAt,
      queueOrder: queueOrder ?? this.queueOrder,
      accountKey: accountKey ?? this.accountKey,
      seasonNumber: seasonNumber ?? this.seasonNumber,
      episodeNumber: episodeNumber ?? this.episodeNumber,
    );
  }

  Map<String, dynamic> toJson() => {
        'key': key,
        'contentId': contentId,
        'type': type,
        'title': title,
        'imageUrl': imageUrl,
        'sourceUrl': sourceUrl,
        'localPath': localPath,
        'parentId': parentId,
        'parentTitle': parentTitle,
        'parentImageUrl': parentImageUrl,
        'seasonTitle': seasonTitle,
        'status': status,
        'bytesReceived': bytesReceived,
        'totalBytes': totalBytes,
        'error': error,
        'createdAt': createdAt.toIso8601String(),
        'updatedAt': updatedAt.toIso8601String(),
        'queueOrder': queueOrder,
        'accountKey': accountKey,
        'seasonNumber': seasonNumber,
        'episodeNumber': episodeNumber,
      };

  factory OfflineDownloadItem.fromJson(Map<String, dynamic> json) {
    return OfflineDownloadItem(
      key: json['key']?.toString() ?? '',
      contentId: json['contentId']?.toString() ?? '',
      type: json['type']?.toString() ?? 'vod',
      title: json['title']?.toString() ?? 'Contenido offline',
      imageUrl: json['imageUrl']?.toString() ?? '',
      sourceUrl: json['sourceUrl']?.toString() ?? '',
      localPath: json['localPath']?.toString() ?? '',
      parentId: json['parentId']?.toString(),
      parentTitle: json['parentTitle']?.toString(),
      parentImageUrl: json['parentImageUrl']?.toString() ?? '',
      seasonTitle: json['seasonTitle']?.toString(),
      status: json['status']?.toString() ?? 'failed',
      bytesReceived: (json['bytesReceived'] as num?)?.toInt() ?? 0,
      totalBytes: (json['totalBytes'] as num?)?.toInt() ?? 0,
      error: json['error']?.toString(),
      createdAt: DateTime.tryParse(json['createdAt']?.toString() ?? '') ??
          DateTime.now(),
      updatedAt: DateTime.tryParse(json['updatedAt']?.toString() ?? '') ??
          DateTime.now(),
      queueOrder: (json['queueOrder'] as num?)?.toInt() ?? 0,
      accountKey: json['accountKey']?.toString() ?? '',
      seasonNumber: (json['seasonNumber'] as num?)?.toInt(),
      episodeNumber: (json['episodeNumber'] as num?)?.toInt(),
    );
  }
}

/// Arrival order is independent of progress, completion and retry timestamps.
int compareOfflineDownloadArrival(
    OfflineDownloadItem a, OfflineDownloadItem b) {
  // Keep legacy records in one partition: mixed date/sequence comparisons
  // would otherwise become cyclic during an incomplete metadata migration.
  final aSequenced = a.queueOrder > 0;
  final bSequenced = b.queueOrder > 0;
  if (aSequenced != bSequenced) return aSequenced ? 1 : -1;
  if (a.queueOrder > 0 && b.queueOrder > 0) {
    final order = a.queueOrder.compareTo(b.queueOrder);
    if (order != 0) return order;
  }
  final created = a.createdAt.compareTo(b.createdAt);
  return created != 0 ? created : a.key.compareTo(b.key);
}

class OfflineDownloadException implements Exception {
  final String message;
  final Object? cause;

  const OfflineDownloadException(this.message, [this.cause]);

  @override
  String toString() => message;
}
