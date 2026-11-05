import 'package:isar/isar.dart';

part 'content_cache_entry.g.dart';

@collection
class ContentCacheEntry {
  Id isarId = Isar.autoIncrement;

  @Index(unique: true, replace: true)
  late String cacheKey;

  @Index()
  late String accountKey;

  @Index()
  late String scope;

  late String payloadJson;
  late DateTime savedAt;
  late DateTime updatedAt;
}
