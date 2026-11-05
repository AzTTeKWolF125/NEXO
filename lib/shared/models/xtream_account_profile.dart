import 'package:freezed_annotation/freezed_annotation.dart';

part 'xtream_account_profile.freezed.dart';
part 'xtream_account_profile.g.dart';

@freezed
class XtreamAccountProfile with _$XtreamAccountProfile {
  const factory XtreamAccountProfile({
    required String normalizedBaseUrl,
    required String username,
    required String displayName,
    @Default('Active') String status,
    DateTime? expiresAt,
    @Default(<String>[]) List<String> allowedOutputFormats,
    @Default(<String, dynamic>{}) Map<String, dynamic> rawUserInfo,
    @Default(<String, dynamic>{}) Map<String, dynamic> rawServerInfo,
  }) = _XtreamAccountProfile;

  factory XtreamAccountProfile.fromJson(Map<String, dynamic> json) =>
      _$XtreamAccountProfileFromJson(json);
}
