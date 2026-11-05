// coverage:ignore-file
// GENERATED CODE - DO NOT MODIFY BY HAND
// ignore_for_file: type=lint
// ignore_for_file: unused_element, deprecated_member_use, deprecated_member_use_from_same_package, use_function_type_syntax_for_parameters, unnecessary_const, avoid_init_to_null, invalid_override_different_default_values_named, prefer_expression_function_bodies, annotate_overrides, invalid_annotation_target, unnecessary_question_mark

part of 'session_controller.dart';

// **************************************************************************
// FreezedGenerator
// **************************************************************************

T _$identity<T>(T value) => value;

final _privateConstructorUsedError = UnsupportedError(
    'It seems like you constructed your class using `MyClass._()`. This constructor is only meant to be used by freezed and you are not supposed to need it nor use it.\nPlease check the documentation here for more information: https://github.com/rrousselGit/freezed#adding-getters-and-methods-to-our-models');

/// @nodoc
mixin _$SessionState {
  bool get isLoading => throw _privateConstructorUsedError;
  List<AppSource> get sources => throw _privateConstructorUsedError;
  AppSource? get activeSource => throw _privateConstructorUsedError;
  String? get errorMessage => throw _privateConstructorUsedError;

  @JsonKey(ignore: true)
  $SessionStateCopyWith<SessionState> get copyWith =>
      throw _privateConstructorUsedError;
}

/// @nodoc
abstract class $SessionStateCopyWith<$Res> {
  factory $SessionStateCopyWith(
          SessionState value, $Res Function(SessionState) then) =
      _$SessionStateCopyWithImpl<$Res, SessionState>;
  @useResult
  $Res call(
      {bool isLoading,
      List<AppSource> sources,
      AppSource? activeSource,
      String? errorMessage});

  $AppSourceCopyWith<$Res>? get activeSource;
}

/// @nodoc
class _$SessionStateCopyWithImpl<$Res, $Val extends SessionState>
    implements $SessionStateCopyWith<$Res> {
  _$SessionStateCopyWithImpl(this._value, this._then);

  // ignore: unused_field
  final $Val _value;
  // ignore: unused_field
  final $Res Function($Val) _then;

  @pragma('vm:prefer-inline')
  @override
  $Res call({
    Object? isLoading = null,
    Object? sources = null,
    Object? activeSource = freezed,
    Object? errorMessage = freezed,
  }) {
    return _then(_value.copyWith(
      isLoading: null == isLoading
          ? _value.isLoading
          : isLoading // ignore: cast_nullable_to_non_nullable
              as bool,
      sources: null == sources
          ? _value.sources
          : sources // ignore: cast_nullable_to_non_nullable
              as List<AppSource>,
      activeSource: freezed == activeSource
          ? _value.activeSource
          : activeSource // ignore: cast_nullable_to_non_nullable
              as AppSource?,
      errorMessage: freezed == errorMessage
          ? _value.errorMessage
          : errorMessage // ignore: cast_nullable_to_non_nullable
              as String?,
    ) as $Val);
  }

  @override
  @pragma('vm:prefer-inline')
  $AppSourceCopyWith<$Res>? get activeSource {
    if (_value.activeSource == null) {
      return null;
    }

    return $AppSourceCopyWith<$Res>(_value.activeSource!, (value) {
      return _then(_value.copyWith(activeSource: value) as $Val);
    });
  }
}

/// @nodoc
abstract class _$$SessionStateImplCopyWith<$Res>
    implements $SessionStateCopyWith<$Res> {
  factory _$$SessionStateImplCopyWith(
          _$SessionStateImpl value, $Res Function(_$SessionStateImpl) then) =
      __$$SessionStateImplCopyWithImpl<$Res>;
  @override
  @useResult
  $Res call(
      {bool isLoading,
      List<AppSource> sources,
      AppSource? activeSource,
      String? errorMessage});

  @override
  $AppSourceCopyWith<$Res>? get activeSource;
}

/// @nodoc
class __$$SessionStateImplCopyWithImpl<$Res>
    extends _$SessionStateCopyWithImpl<$Res, _$SessionStateImpl>
    implements _$$SessionStateImplCopyWith<$Res> {
  __$$SessionStateImplCopyWithImpl(
      _$SessionStateImpl _value, $Res Function(_$SessionStateImpl) _then)
      : super(_value, _then);

  @pragma('vm:prefer-inline')
  @override
  $Res call({
    Object? isLoading = null,
    Object? sources = null,
    Object? activeSource = freezed,
    Object? errorMessage = freezed,
  }) {
    return _then(_$SessionStateImpl(
      isLoading: null == isLoading
          ? _value.isLoading
          : isLoading // ignore: cast_nullable_to_non_nullable
              as bool,
      sources: null == sources
          ? _value._sources
          : sources // ignore: cast_nullable_to_non_nullable
              as List<AppSource>,
      activeSource: freezed == activeSource
          ? _value.activeSource
          : activeSource // ignore: cast_nullable_to_non_nullable
              as AppSource?,
      errorMessage: freezed == errorMessage
          ? _value.errorMessage
          : errorMessage // ignore: cast_nullable_to_non_nullable
              as String?,
    ));
  }
}

/// @nodoc

class _$SessionStateImpl extends _SessionState {
  const _$SessionStateImpl(
      {this.isLoading = true,
      final List<AppSource> sources = const <AppSource>[],
      this.activeSource,
      this.errorMessage})
      : _sources = sources,
        super._();

  @override
  @JsonKey()
  final bool isLoading;
  final List<AppSource> _sources;
  @override
  @JsonKey()
  List<AppSource> get sources {
    if (_sources is EqualUnmodifiableListView) return _sources;
    // ignore: implicit_dynamic_type
    return EqualUnmodifiableListView(_sources);
  }

  @override
  final AppSource? activeSource;
  @override
  final String? errorMessage;

  @override
  String toString() {
    return 'SessionState(isLoading: $isLoading, sources: $sources, activeSource: $activeSource, errorMessage: $errorMessage)';
  }

  @override
  bool operator ==(Object other) {
    return identical(this, other) ||
        (other.runtimeType == runtimeType &&
            other is _$SessionStateImpl &&
            (identical(other.isLoading, isLoading) ||
                other.isLoading == isLoading) &&
            const DeepCollectionEquality().equals(other._sources, _sources) &&
            (identical(other.activeSource, activeSource) ||
                other.activeSource == activeSource) &&
            (identical(other.errorMessage, errorMessage) ||
                other.errorMessage == errorMessage));
  }

  @override
  int get hashCode => Object.hash(
      runtimeType,
      isLoading,
      const DeepCollectionEquality().hash(_sources),
      activeSource,
      errorMessage);

  @JsonKey(ignore: true)
  @override
  @pragma('vm:prefer-inline')
  _$$SessionStateImplCopyWith<_$SessionStateImpl> get copyWith =>
      __$$SessionStateImplCopyWithImpl<_$SessionStateImpl>(this, _$identity);
}

abstract class _SessionState extends SessionState {
  const factory _SessionState(
      {final bool isLoading,
      final List<AppSource> sources,
      final AppSource? activeSource,
      final String? errorMessage}) = _$SessionStateImpl;
  const _SessionState._() : super._();

  @override
  bool get isLoading;
  @override
  List<AppSource> get sources;
  @override
  AppSource? get activeSource;
  @override
  String? get errorMessage;
  @override
  @JsonKey(ignore: true)
  _$$SessionStateImplCopyWith<_$SessionStateImpl> get copyWith =>
      throw _privateConstructorUsedError;
}
