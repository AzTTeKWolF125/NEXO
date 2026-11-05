import 'package:freezed_annotation/freezed_annotation.dart';

part 'm3u_playlist_preview.freezed.dart';
part 'm3u_playlist_preview.g.dart';

@freezed
class M3uPlaylistPreview with _$M3uPlaylistPreview {
  const factory M3uPlaylistPreview({
    required String resolvedPlaylistUrl,
    String? resolvedEpgUrl,
    @Default(0) int channelsCount,
    @Default(0) int categoriesCount,
    @Default(0) int catchupChannelsCount,
    @Default(<String>[]) List<String> sampleChannels,
  }) = _M3uPlaylistPreview;

  factory M3uPlaylistPreview.fromJson(Map<String, dynamic> json) =>
      _$M3uPlaylistPreviewFromJson(json);
}
