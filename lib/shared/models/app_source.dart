import 'package:freezed_annotation/freezed_annotation.dart';

part 'app_source.freezed.dart';
part 'app_source.g.dart';

enum AppSourceType { xtream, m3u }

@freezed
class AppSource with _$AppSource {
  const AppSource._();

  const factory AppSource({
    required String id,
    required AppSourceType type,
    required String name,
    @Default('') String serverUrl,
    @Default('') String username,
    @Default('') String password,
    @Default('') String m3uUrl,
    @Default('') String epgUrl,
    @Default('') String status,
    DateTime? expiresAt,
    @Default(<String>[]) List<String> allowedOutputFormats,
    required DateTime createdAt,
    required DateTime updatedAt,
    @Default(false) bool isActive,
  }) = _AppSource;

  factory AppSource.fromJson(Map<String, dynamic> json) =>
      _$AppSourceFromJson(json);

  bool get isXtream => type == AppSourceType.xtream;

  bool get isM3u => type == AppSourceType.m3u;

  String get sourceLabel => switch (type) {
        AppSourceType.xtream => 'Xtream Codes',
        AppSourceType.m3u => 'M3U Playlist',
      };
}
