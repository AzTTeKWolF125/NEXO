// coverage:ignore-file
// GENERATED CODE - DO NOT MODIFY BY HAND
// ignore_for_file: type=lint
// ignore_for_file: unused_element, deprecated_member_use, deprecated_member_use_from_same_package, use_function_type_syntax_for_parameters, unnecessary_const, avoid_init_to_null, invalid_override_different_default_values_named, prefer_expression_function_bodies, annotate_overrides, invalid_annotation_target, unnecessary_question_mark

part of 'm3u_playlist_preview.dart';

// **************************************************************************
// FreezedGenerator
// **************************************************************************

T _$identity<T>(T value) => value;

final _privateConstructorUsedError = UnsupportedError(
    'It seems like you constructed your class using `MyClass._()`. This constructor is only meant to be used by freezed and you are not supposed to need it nor use it.\nPlease check the documentation here for more information: https://github.com/rrousselGit/freezed#adding-getters-and-methods-to-our-models');

M3uPlaylistPreview _$M3uPlaylistPreviewFromJson(Map<String, dynamic> json) {
  return _M3uPlaylistPreview.fromJson(json);
}

/// @nodoc
mixin _$M3uPlaylistPreview {
  String get resolvedPlaylistUrl => throw _privateConstructorUsedError;
  String? get resolvedEpgUrl => throw _privateConstructorUsedError;
  int get channelsCount => throw _privateConstructorUsedError;
  int get categoriesCount => throw _privateConstructorUsedError;
  int get catchupChannelsCount => throw _privateConstructorUsedError;
  List<String> get sampleChannels => throw _privateConstructorUsedError;

  Map<String, dynamic> toJson() => throw _privateConstructorUsedError;
  @JsonKey(ignore: true)
  $M3uPlaylistPreviewCopyWith<M3uPlaylistPreview> get copyWith =>
      throw _privateConstructorUsedError;
}

/// @nodoc
abstract class $M3uPlaylistPreviewCopyWith<$Res> {
  factory $M3uPlaylistPreviewCopyWith(
          M3uPlaylistPreview value, $Res Function(M3uPlaylistPreview) then) =
      _$M3uPlaylistPreviewCopyWithImpl<$Res, M3uPlaylistPreview>;
  @useResult
  $Res call(
      {String resolvedPlaylistUrl,
      String? resolvedEpgUrl,
      int channelsCount,
      int categoriesCount,
      int catchupChannelsCount,
      List<String> sampleChannels});
}

/// @nodoc
class _$M3uPlaylistPreviewCopyWithImpl<$Res, $Val extends M3uPlaylistPreview>
    implements $M3uPlaylistPreviewCopyWith<$Res> {
  _$M3uPlaylistPreviewCopyWithImpl(this._value, this._then);

  // ignore: unused_field
  final $Val _value;
  // ignore: unused_field
  final $Res Function($Val) _then;

  @pragma('vm:prefer-inline')
  @override
  $Res call({
    Object? resolvedPlaylistUrl = null,
    Object? resolvedEpgUrl = freezed,
    Object? channelsCount = null,
    Object? categoriesCount = null,
    Object? catchupChannelsCount = null,
    Object? sampleChannels = null,
  }) {
    return _then(_value.copyWith(
      resolvedPlaylistUrl: null == resolvedPlaylistUrl
          ? _value.resolvedPlaylistUrl
          : resolvedPlaylistUrl // ignore: cast_nullable_to_non_nullable
              as String,
      resolvedEpgUrl: freezed == resolvedEpgUrl
          ? _value.resolvedEpgUrl
          : resolvedEpgUrl // ignore: cast_nullable_to_non_nullable
              as String?,
      channelsCount: null == channelsCount
          ? _value.channelsCount
          : channelsCount // ignore: cast_nullable_to_non_nullable
              as int,
      categoriesCount: null == categoriesCount
          ? _value.categoriesCount
          : categoriesCount // ignore: cast_nullable_to_non_nullable
              as int,
      catchupChannelsCount: null == catchupChannelsCount
          ? _value.catchupChannelsCount
          : catchupChannelsCount // ignore: cast_nullable_to_non_nullable
              as int,
      sampleChannels: null == sampleChannels
          ? _value.sampleChannels
          : sampleChannels // ignore: cast_nullable_to_non_nullable
              as List<String>,
    ) as $Val);
  }
}

/// @nodoc
abstract class _$$M3uPlaylistPreviewImplCopyWith<$Res>
    implements $M3uPlaylistPreviewCopyWith<$Res> {
  factory _$$M3uPlaylistPreviewImplCopyWith(_$M3uPlaylistPreviewImpl value,
          $Res Function(_$M3uPlaylistPreviewImpl) then) =
      __$$M3uPlaylistPreviewImplCopyWithImpl<$Res>;
  @override
  @useResult
  $Res call(
      {String resolvedPlaylistUrl,
      String? resolvedEpgUrl,
      int channelsCount,
      int categoriesCount,
      int catchupChannelsCount,
      List<String> sampleChannels});
}

/// @nodoc
class __$$M3uPlaylistPreviewImplCopyWithImpl<$Res>
    extends _$M3uPlaylistPreviewCopyWithImpl<$Res, _$M3uPlaylistPreviewImpl>
    implements _$$M3uPlaylistPreviewImplCopyWith<$Res> {
  __$$M3uPlaylistPreviewImplCopyWithImpl(_$M3uPlaylistPreviewImpl _value,
      $Res Function(_$M3uPlaylistPreviewImpl) _then)
      : super(_value, _then);

  @pragma('vm:prefer-inline')
  @override
  $Res call({
    Object? resolvedPlaylistUrl = null,
    Object? resolvedEpgUrl = freezed,
    Object? channelsCount = null,
    Object? categoriesCount = null,
    Object? catchupChannelsCount = null,
    Object? sampleChannels = null,
  }) {
    return _then(_$M3uPlaylistPreviewImpl(
      resolvedPlaylistUrl: null == resolvedPlaylistUrl
          ? _value.resolvedPlaylistUrl
          : resolvedPlaylistUrl // ignore: cast_nullable_to_non_nullable
              as String,
      resolvedEpgUrl: freezed == resolvedEpgUrl
          ? _value.resolvedEpgUrl
          : resolvedEpgUrl // ignore: cast_nullable_to_non_nullable
              as String?,
      channelsCount: null == channelsCount
          ? _value.channelsCount
          : channelsCount // ignore: cast_nullable_to_non_nullable
              as int,
      categoriesCount: null == categoriesCount
          ? _value.categoriesCount
          : categoriesCount // ignore: cast_nullable_to_non_nullable
              as int,
      catchupChannelsCount: null == catchupChannelsCount
          ? _value.catchupChannelsCount
          : catchupChannelsCount // ignore: cast_nullable_to_non_nullable
              as int,
      sampleChannels: null == sampleChannels
          ? _value._sampleChannels
          : sampleChannels // ignore: cast_nullable_to_non_nullable
              as List<String>,
    ));
  }
}

/// @nodoc
@JsonSerializable()
class _$M3uPlaylistPreviewImpl implements _M3uPlaylistPreview {
  const _$M3uPlaylistPreviewImpl(
      {required this.resolvedPlaylistUrl,
      this.resolvedEpgUrl,
      this.channelsCount = 0,
      this.categoriesCount = 0,
      this.catchupChannelsCount = 0,
      final List<String> sampleChannels = const <String>[]})
      : _sampleChannels = sampleChannels;

  factory _$M3uPlaylistPreviewImpl.fromJson(Map<String, dynamic> json) =>
      _$$M3uPlaylistPreviewImplFromJson(json);

  @override
  final String resolvedPlaylistUrl;
  @override
  final String? resolvedEpgUrl;
  @override
  @JsonKey()
  final int channelsCount;
  @override
  @JsonKey()
  final int categoriesCount;
  @override
  @JsonKey()
  final int catchupChannelsCount;
  final List<String> _sampleChannels;
  @override
  @JsonKey()
  List<String> get sampleChannels {
    if (_sampleChannels is EqualUnmodifiableListView) return _sampleChannels;
    // ignore: implicit_dynamic_type
    return EqualUnmodifiableListView(_sampleChannels);
  }

  @override
  String toString() {
    return 'M3uPlaylistPreview(resolvedPlaylistUrl: $resolvedPlaylistUrl, resolvedEpgUrl: $resolvedEpgUrl, channelsCount: $channelsCount, categoriesCount: $categoriesCount, catchupChannelsCount: $catchupChannelsCount, sampleChannels: $sampleChannels)';
  }

  @override
  bool operator ==(Object other) {
    return identical(this, other) ||
        (other.runtimeType == runtimeType &&
            other is _$M3uPlaylistPreviewImpl &&
            (identical(other.resolvedPlaylistUrl, resolvedPlaylistUrl) ||
                other.resolvedPlaylistUrl == resolvedPlaylistUrl) &&
            (identical(other.resolvedEpgUrl, resolvedEpgUrl) ||
                other.resolvedEpgUrl == resolvedEpgUrl) &&
            (identical(other.channelsCount, channelsCount) ||
                other.channelsCount == channelsCount) &&
            (identical(other.categoriesCount, categoriesCount) ||
                other.categoriesCount == categoriesCount) &&
            (identical(other.catchupChannelsCount, catchupChannelsCount) ||
                other.catchupChannelsCount == catchupChannelsCount) &&
            const DeepCollectionEquality()
                .equals(other._sampleChannels, _sampleChannels));
  }

  @JsonKey(ignore: true)
  @override
  int get hashCode => Object.hash(
      runtimeType,
      resolvedPlaylistUrl,
      resolvedEpgUrl,
      channelsCount,
      categoriesCount,
      catchupChannelsCount,
      const DeepCollectionEquality().hash(_sampleChannels));

  @JsonKey(ignore: true)
  @override
  @pragma('vm:prefer-inline')
  _$$M3uPlaylistPreviewImplCopyWith<_$M3uPlaylistPreviewImpl> get copyWith =>
      __$$M3uPlaylistPreviewImplCopyWithImpl<_$M3uPlaylistPreviewImpl>(
          this, _$identity);

  @override
  Map<String, dynamic> toJson() {
    return _$$M3uPlaylistPreviewImplToJson(
      this,
    );
  }
}

abstract class _M3uPlaylistPreview implements M3uPlaylistPreview {
  const factory _M3uPlaylistPreview(
      {required final String resolvedPlaylistUrl,
      final String? resolvedEpgUrl,
      final int channelsCount,
      final int categoriesCount,
      final int catchupChannelsCount,
      final List<String> sampleChannels}) = _$M3uPlaylistPreviewImpl;

  factory _M3uPlaylistPreview.fromJson(Map<String, dynamic> json) =
      _$M3uPlaylistPreviewImpl.fromJson;

  @override
  String get resolvedPlaylistUrl;
  @override
  String? get resolvedEpgUrl;
  @override
  int get channelsCount;
  @override
  int get categoriesCount;
  @override
  int get catchupChannelsCount;
  @override
  List<String> get sampleChannels;
  @override
  @JsonKey(ignore: true)
  _$$M3uPlaylistPreviewImplCopyWith<_$M3uPlaylistPreviewImpl> get copyWith =>
      throw _privateConstructorUsedError;
}
