// coverage:ignore-file
// GENERATED CODE - DO NOT MODIFY BY HAND
// ignore_for_file: type=lint
// ignore_for_file: unused_element, deprecated_member_use, deprecated_member_use_from_same_package, use_function_type_syntax_for_parameters, unnecessary_const, avoid_init_to_null, invalid_override_different_default_values_named, prefer_expression_function_bodies, annotate_overrides, invalid_annotation_target, unnecessary_question_mark

part of 'auth_controller.dart';

// **************************************************************************
// FreezedGenerator
// **************************************************************************

T _$identity<T>(T value) => value;

final _privateConstructorUsedError = UnsupportedError(
    'It seems like you constructed your class using `MyClass._()`. This constructor is only meant to be used by freezed and you are not supposed to need it nor use it.\nPlease check the documentation here for more information: https://github.com/rrousselGit/freezed#adding-getters-and-methods-to-our-models');

/// @nodoc
mixin _$AuthState {
  bool get isSubmitting => throw _privateConstructorUsedError;
  String? get errorMessage => throw _privateConstructorUsedError;
  XtreamAccountProfile? get xtreamPreview => throw _privateConstructorUsedError;
  M3uPlaylistPreview? get m3uPreview => throw _privateConstructorUsedError;

  @JsonKey(ignore: true)
  $AuthStateCopyWith<AuthState> get copyWith =>
      throw _privateConstructorUsedError;
}

/// @nodoc
abstract class $AuthStateCopyWith<$Res> {
  factory $AuthStateCopyWith(AuthState value, $Res Function(AuthState) then) =
      _$AuthStateCopyWithImpl<$Res, AuthState>;
  @useResult
  $Res call(
      {bool isSubmitting,
      String? errorMessage,
      XtreamAccountProfile? xtreamPreview,
      M3uPlaylistPreview? m3uPreview});

  $XtreamAccountProfileCopyWith<$Res>? get xtreamPreview;
  $M3uPlaylistPreviewCopyWith<$Res>? get m3uPreview;
}

/// @nodoc
class _$AuthStateCopyWithImpl<$Res, $Val extends AuthState>
    implements $AuthStateCopyWith<$Res> {
  _$AuthStateCopyWithImpl(this._value, this._then);

  // ignore: unused_field
  final $Val _value;
  // ignore: unused_field
  final $Res Function($Val) _then;

  @pragma('vm:prefer-inline')
  @override
  $Res call({
    Object? isSubmitting = null,
    Object? errorMessage = freezed,
    Object? xtreamPreview = freezed,
    Object? m3uPreview = freezed,
  }) {
    return _then(_value.copyWith(
      isSubmitting: null == isSubmitting
          ? _value.isSubmitting
          : isSubmitting // ignore: cast_nullable_to_non_nullable
              as bool,
      errorMessage: freezed == errorMessage
          ? _value.errorMessage
          : errorMessage // ignore: cast_nullable_to_non_nullable
              as String?,
      xtreamPreview: freezed == xtreamPreview
          ? _value.xtreamPreview
          : xtreamPreview // ignore: cast_nullable_to_non_nullable
              as XtreamAccountProfile?,
      m3uPreview: freezed == m3uPreview
          ? _value.m3uPreview
          : m3uPreview // ignore: cast_nullable_to_non_nullable
              as M3uPlaylistPreview?,
    ) as $Val);
  }

  @override
  @pragma('vm:prefer-inline')
  $XtreamAccountProfileCopyWith<$Res>? get xtreamPreview {
    if (_value.xtreamPreview == null) {
      return null;
    }

    return $XtreamAccountProfileCopyWith<$Res>(_value.xtreamPreview!, (value) {
      return _then(_value.copyWith(xtreamPreview: value) as $Val);
    });
  }

  @override
  @pragma('vm:prefer-inline')
  $M3uPlaylistPreviewCopyWith<$Res>? get m3uPreview {
    if (_value.m3uPreview == null) {
      return null;
    }

    return $M3uPlaylistPreviewCopyWith<$Res>(_value.m3uPreview!, (value) {
      return _then(_value.copyWith(m3uPreview: value) as $Val);
    });
  }
}

/// @nodoc
abstract class _$$AuthStateImplCopyWith<$Res>
    implements $AuthStateCopyWith<$Res> {
  factory _$$AuthStateImplCopyWith(
          _$AuthStateImpl value, $Res Function(_$AuthStateImpl) then) =
      __$$AuthStateImplCopyWithImpl<$Res>;
  @override
  @useResult
  $Res call(
      {bool isSubmitting,
      String? errorMessage,
      XtreamAccountProfile? xtreamPreview,
      M3uPlaylistPreview? m3uPreview});

  @override
  $XtreamAccountProfileCopyWith<$Res>? get xtreamPreview;
  @override
  $M3uPlaylistPreviewCopyWith<$Res>? get m3uPreview;
}

/// @nodoc
class __$$AuthStateImplCopyWithImpl<$Res>
    extends _$AuthStateCopyWithImpl<$Res, _$AuthStateImpl>
    implements _$$AuthStateImplCopyWith<$Res> {
  __$$AuthStateImplCopyWithImpl(
      _$AuthStateImpl _value, $Res Function(_$AuthStateImpl) _then)
      : super(_value, _then);

  @pragma('vm:prefer-inline')
  @override
  $Res call({
    Object? isSubmitting = null,
    Object? errorMessage = freezed,
    Object? xtreamPreview = freezed,
    Object? m3uPreview = freezed,
  }) {
    return _then(_$AuthStateImpl(
      isSubmitting: null == isSubmitting
          ? _value.isSubmitting
          : isSubmitting // ignore: cast_nullable_to_non_nullable
              as bool,
      errorMessage: freezed == errorMessage
          ? _value.errorMessage
          : errorMessage // ignore: cast_nullable_to_non_nullable
              as String?,
      xtreamPreview: freezed == xtreamPreview
          ? _value.xtreamPreview
          : xtreamPreview // ignore: cast_nullable_to_non_nullable
              as XtreamAccountProfile?,
      m3uPreview: freezed == m3uPreview
          ? _value.m3uPreview
          : m3uPreview // ignore: cast_nullable_to_non_nullable
              as M3uPlaylistPreview?,
    ));
  }
}

/// @nodoc

class _$AuthStateImpl implements _AuthState {
  const _$AuthStateImpl(
      {this.isSubmitting = false,
      this.errorMessage,
      this.xtreamPreview,
      this.m3uPreview});

  @override
  @JsonKey()
  final bool isSubmitting;
  @override
  final String? errorMessage;
  @override
  final XtreamAccountProfile? xtreamPreview;
  @override
  final M3uPlaylistPreview? m3uPreview;

  @override
  String toString() {
    return 'AuthState(isSubmitting: $isSubmitting, errorMessage: $errorMessage, xtreamPreview: $xtreamPreview, m3uPreview: $m3uPreview)';
  }

  @override
  bool operator ==(Object other) {
    return identical(this, other) ||
        (other.runtimeType == runtimeType &&
            other is _$AuthStateImpl &&
            (identical(other.isSubmitting, isSubmitting) ||
                other.isSubmitting == isSubmitting) &&
            (identical(other.errorMessage, errorMessage) ||
                other.errorMessage == errorMessage) &&
            (identical(other.xtreamPreview, xtreamPreview) ||
                other.xtreamPreview == xtreamPreview) &&
            (identical(other.m3uPreview, m3uPreview) ||
                other.m3uPreview == m3uPreview));
  }

  @override
  int get hashCode => Object.hash(
      runtimeType, isSubmitting, errorMessage, xtreamPreview, m3uPreview);

  @JsonKey(ignore: true)
  @override
  @pragma('vm:prefer-inline')
  _$$AuthStateImplCopyWith<_$AuthStateImpl> get copyWith =>
      __$$AuthStateImplCopyWithImpl<_$AuthStateImpl>(this, _$identity);
}

abstract class _AuthState implements AuthState {
  const factory _AuthState(
      {final bool isSubmitting,
      final String? errorMessage,
      final XtreamAccountProfile? xtreamPreview,
      final M3uPlaylistPreview? m3uPreview}) = _$AuthStateImpl;

  @override
  bool get isSubmitting;
  @override
  String? get errorMessage;
  @override
  XtreamAccountProfile? get xtreamPreview;
  @override
  M3uPlaylistPreview? get m3uPreview;
  @override
  @JsonKey(ignore: true)
  _$$AuthStateImplCopyWith<_$AuthStateImpl> get copyWith =>
      throw _privateConstructorUsedError;
}
