class Category {
  final String categoryId;
  final String categoryName;
  final String? parentId;

  Category({required this.categoryId, required this.categoryName, this.parentId});

  factory Category.fromJson(Map<String, dynamic> json) {
    return Category(
      categoryId: json['category_id']?.toString() ?? json['categoryid']?.toString() ?? '${json['id'] ?? ''}',
      categoryName: json['category_name']?.toString() ?? json['name']?.toString() ?? '',
      parentId: json['parent_id']?.toString(),
    );
  }
}

class IptvStream {
  final String streamId;
  final String name;
  final String? streamIcon;
  final String? streamType;
  final String? categoryId;
  final String? customSid;
  final String? isAdult;

  IptvStream({
    required this.streamId,
    required this.name,
    this.streamIcon,
    this.streamType,
    this.categoryId,
    this.customSid,
    this.isAdult,
  });

  factory IptvStream.fromJson(Map<String, dynamic> json) {
    return IptvStream(
      streamId: json['stream_id']?.toString() ?? json['id']?.toString() ?? '',
      name: json['name']?.toString() ?? json['title']?.toString() ?? '',
      streamIcon: json['stream_icon'] as String?,
      streamType: json['stream_type'] as String?,
      categoryId: json['category_id']?.toString(),
      customSid: json['custom_sid']?.toString(),
      isAdult: json['is_adult']?.toString(),
    );
  }
}

class EpgEntry {
  final String channelId;
  final String title;
  final DateTime start;
  final DateTime end;
  final String? description;

  EpgEntry({required this.channelId, required this.title, required this.start, required this.end, this.description});

  factory EpgEntry.fromJson(Map<String, dynamic> json) {
    return EpgEntry(
      channelId: json['channel_id']?.toString() ?? json['channel']?.toString() ?? '',
      title: json['title']?.toString() ?? '',
      start: DateTime.tryParse('${json['start']}') ?? DateTime.fromMillisecondsSinceEpoch((json['start'] is int) ? json['start'] as int : 0),
      end: DateTime.tryParse('${json['end']}') ?? DateTime.fromMillisecondsSinceEpoch((json['end'] is int) ? json['end'] as int : 0),
      description: json['description']?.toString(),
    );
  }
}
