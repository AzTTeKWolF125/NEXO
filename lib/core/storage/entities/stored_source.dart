import 'package:isar/isar.dart';

part 'stored_source.g.dart';

@collection
class StoredSource {
  Id isarId = Isar.autoIncrement;

  @Index(unique: true, replace: true)
  late String sourceId;

  @Index()
  bool isActive = false;

  late String type;
  late String name;
  String serverUrl = '';
  String username = '';
  String password = '';
  String m3uUrl = '';
  String epgUrl = '';
  String status = '';
  List<String> allowedOutputFormats = <String>[];
  DateTime? expiresAt;
  late DateTime createdAt;
  late DateTime updatedAt;

}
