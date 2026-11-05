// GENERATED CODE - DO NOT MODIFY BY HAND

part of 'xtream_account_profile.dart';

// **************************************************************************
// JsonSerializableGenerator
// **************************************************************************

_$XtreamAccountProfileImpl _$$XtreamAccountProfileImplFromJson(
        Map<String, dynamic> json) =>
    _$XtreamAccountProfileImpl(
      normalizedBaseUrl: json['normalizedBaseUrl'] as String,
      username: json['username'] as String,
      displayName: json['displayName'] as String,
      status: json['status'] as String? ?? 'Active',
      expiresAt: json['expiresAt'] == null
          ? null
          : DateTime.parse(json['expiresAt'] as String),
      allowedOutputFormats: (json['allowedOutputFormats'] as List<dynamic>?)
              ?.map((e) => e as String)
              .toList() ??
          const <String>[],
      rawUserInfo: json['rawUserInfo'] as Map<String, dynamic>? ??
          const <String, dynamic>{},
      rawServerInfo: json['rawServerInfo'] as Map<String, dynamic>? ??
          const <String, dynamic>{},
    );

Map<String, dynamic> _$$XtreamAccountProfileImplToJson(
        _$XtreamAccountProfileImpl instance) =>
    <String, dynamic>{
      'normalizedBaseUrl': instance.normalizedBaseUrl,
      'username': instance.username,
      'displayName': instance.displayName,
      'status': instance.status,
      'expiresAt': instance.expiresAt?.toIso8601String(),
      'allowedOutputFormats': instance.allowedOutputFormats,
      'rawUserInfo': instance.rawUserInfo,
      'rawServerInfo': instance.rawServerInfo,
    };
