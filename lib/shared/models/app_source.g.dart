// GENERATED CODE - DO NOT MODIFY BY HAND

part of 'app_source.dart';

// **************************************************************************
// JsonSerializableGenerator
// **************************************************************************

_$AppSourceImpl _$$AppSourceImplFromJson(Map<String, dynamic> json) =>
    _$AppSourceImpl(
      id: json['id'] as String,
      type: $enumDecode(_$AppSourceTypeEnumMap, json['type']),
      name: json['name'] as String,
      serverUrl: json['serverUrl'] as String? ?? '',
      username: json['username'] as String? ?? '',
      password: json['password'] as String? ?? '',
      m3uUrl: json['m3uUrl'] as String? ?? '',
      epgUrl: json['epgUrl'] as String? ?? '',
      status: json['status'] as String? ?? '',
      expiresAt: json['expiresAt'] == null
          ? null
          : DateTime.parse(json['expiresAt'] as String),
      allowedOutputFormats: (json['allowedOutputFormats'] as List<dynamic>?)
              ?.map((e) => e as String)
              .toList() ??
          const <String>[],
      createdAt: DateTime.parse(json['createdAt'] as String),
      updatedAt: DateTime.parse(json['updatedAt'] as String),
      isActive: json['isActive'] as bool? ?? false,
    );

Map<String, dynamic> _$$AppSourceImplToJson(_$AppSourceImpl instance) =>
    <String, dynamic>{
      'id': instance.id,
      'type': _$AppSourceTypeEnumMap[instance.type]!,
      'name': instance.name,
      'serverUrl': instance.serverUrl,
      'username': instance.username,
      'password': instance.password,
      'm3uUrl': instance.m3uUrl,
      'epgUrl': instance.epgUrl,
      'status': instance.status,
      'expiresAt': instance.expiresAt?.toIso8601String(),
      'allowedOutputFormats': instance.allowedOutputFormats,
      'createdAt': instance.createdAt.toIso8601String(),
      'updatedAt': instance.updatedAt.toIso8601String(),
      'isActive': instance.isActive,
    };

const _$AppSourceTypeEnumMap = {
  AppSourceType.xtream: 'xtream',
  AppSourceType.m3u: 'm3u',
};
