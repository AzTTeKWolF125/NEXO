// GENERATED CODE - DO NOT MODIFY BY HAND

part of 'm3u_playlist_preview.dart';

// **************************************************************************
// JsonSerializableGenerator
// **************************************************************************

_$M3uPlaylistPreviewImpl _$$M3uPlaylistPreviewImplFromJson(
        Map<String, dynamic> json) =>
    _$M3uPlaylistPreviewImpl(
      resolvedPlaylistUrl: json['resolvedPlaylistUrl'] as String,
      resolvedEpgUrl: json['resolvedEpgUrl'] as String?,
      channelsCount: (json['channelsCount'] as num?)?.toInt() ?? 0,
      categoriesCount: (json['categoriesCount'] as num?)?.toInt() ?? 0,
      catchupChannelsCount:
          (json['catchupChannelsCount'] as num?)?.toInt() ?? 0,
      sampleChannels: (json['sampleChannels'] as List<dynamic>?)
              ?.map((e) => e as String)
              .toList() ??
          const <String>[],
    );

Map<String, dynamic> _$$M3uPlaylistPreviewImplToJson(
        _$M3uPlaylistPreviewImpl instance) =>
    <String, dynamic>{
      'resolvedPlaylistUrl': instance.resolvedPlaylistUrl,
      'resolvedEpgUrl': instance.resolvedEpgUrl,
      'channelsCount': instance.channelsCount,
      'categoriesCount': instance.categoriesCount,
      'catchupChannelsCount': instance.catchupChannelsCount,
      'sampleChannels': instance.sampleChannels,
    };
