// coverage:ignore-file
// GENERATED CODE - DO NOT MODIFY BY HAND
// ignore_for_file: type=lint
// ignore_for_file: unused_element, deprecated_member_use, deprecated_member_use_from_same_package, use_function_type_syntax_for_parameters, unnecessary_const, avoid_init_to_null, invalid_override_different_default_values_named, prefer_expression_function_bodies, annotate_overrides, invalid_annotation_target, unnecessary_question_mark

part of 'app_source.dart';

// **************************************************************************
// FreezedGenerator
// **************************************************************************

T _$identity<T>(T value) => value;

final _privateConstructorUsedError = UnsupportedError(
    'It seems like you constructed your class using `MyClass._()`. This constructor is only meant to be used by freezed and you are not supposed to need it nor use it.\nPlease check the documentation here for more information: https://github.com/rrousselGit/freezed#adding-getters-and-methods-to-our-models');

AppSource _$AppSourceFromJson(Map<String, dynamic> json) {
  return _AppSource.fromJson(json);
}

/// @nodoc
mixin _$AppSource {
  String get id => throw _privateConstructorUsedError;
  AppSourceType get type => throw _privateConstructorUsedError;
  String get name => throw _privateConstructorUsedError;
  String get serverUrl => throw _privateConstructorUsedError;
  String get username => throw _privateConstructorUsedError;
  String get password => throw _privateConstructorUsedError;
  String get m3uUrl => throw _privateConstructorUsedError;
  String get epgUrl => throw _privateConstructorUsedError;
  String get status => throw _privateConstructorUsedError;
  DateTime? get expiresAt => throw _privateConstructorUsedError;
  List<String> get allowedOutputFormats => throw _privateConstructorUsedError;
  DateTime get createdAt => throw _privateConstructorUsedError;
  DateTime get updatedAt => throw _privateConstructorUsedError;
  bool get isActive => throw _privateConstructorUsedError;

  Map<String, dynamic> toJson() => throw _privateConstructorUsedError;
  @JsonKey(ignore: true)
  $AppSourceCopyWith<AppSource> get copyWith =>
      throw _privateConstructorUsedError;
}

/// @nodoc
abstract class $AppSourceCopyWith<$Res> {
  factory $AppSourceCopyWith(AppSource value, $Res Function(AppSource) then) =
      _$AppSourceCopyWithImpl<$Res, AppSource>;
  @useResult
  $Res call(
      {String id,
      AppSourceType type,
      String name,
      String serverUrl,
      String username,
      String password,
      String m3uUrl,
      String epgUrl,
      String status,
      DateTime? expiresAt,
      List<String> allowedOutputFormats,
      DateTime createdAt,
      DateTime updatedAt,
      bool isActive});
}

/// @nodoc
class _$AppSourceCopyWithImpl<$Res, $Val extends AppSource>
    implements $AppSourceCopyWith<$Res> {
  _$AppSourceCopyWithImpl(this._value, this._then);

  // ignore: unused_field
  final $Val _value;
  // ignore: unused_field
  final $Res Function($Val) _then;

  @pragma('vm:prefer-inline')
  @override
  $Res call({
    Object? id = null,
    Object? type = null,
    Object? name = null,
    Object? serverUrl = null,
    Object? username = null,
    Object? password = null,
    Object? m3uUrl = null,
    Object? epgUrl = null,
    Object? status = null,
    Object? expiresAt = freezed,
    Object? allowedOutputFormats = null,
    Object? createdAt = null,
    Object? updatedAt = null,
    Object? isActive = null,
  }) {
    return _then(_value.copyWith(
      id: null == id
          ? _value.id
          : id // ignore: cast_nullable_to_non_nullable
              as String,
      type: null == type
          ? _value.type
          : type // ignore: cast_nullable_to_non_nullable
              as AppSourceType,
      name: null == name
          ? _value.name
          : name // ignore: cast_nullable_to_non_nullable
              as String,
      serverUrl: null == serverUrl
          ? _value.serverUrl
          : serverUrl // ignore: cast_nullable_to_non_nullable
              as String,
      username: null == username
          ? _value.username
          : username // ignore: cast_nullable_to_non_nullable
              as String,
      password: null == password
          ? _value.password
          : password // ignore: cast_nullable_to_non_nullable
              as String,
      m3uUrl: null == m3uUrl
          ? _value.m3uUrl
          : m3uUrl // ignore: cast_nullable_to_non_nullable
              as String,
      epgUrl: null == epgUrl
          ? _value.epgUrl
          : epgUrl // ignore: cast_nullable_to_non_nullable
              as String,
      status: null == status
          ? _value.status
          : status // ignore: cast_nullable_to_non_nullable
              as String,
      expiresAt: freezed == expiresAt
          ? _value.expiresAt
          : expiresAt // ignore: cast_nullable_to_non_nullable
              as DateTime?,
      allowedOutputFormats: null == allowedOutputFormats
          ? _value.allowedOutputFormats
          : allowedOutputFormats // ignore: cast_nullable_to_non_nullable
              as List<String>,
      createdAt: null == createdAt
          ? _value.createdAt
          : createdAt // ignore: cast_nullable_to_non_nullable
              as DateTime,
      updatedAt: null == updatedAt
          ? _value.updatedAt
          : updatedAt // ignore: cast_nullable_to_non_nullable
              as DateTime,
      isActive: null == isActive
          ? _value.isActive
          : isActive // ignore: cast_nullable_to_non_nullable
              as bool,
    ) as $Val);
  }
}

/// @nodoc
abstract class _$$AppSourceImplCopyWith<$Res>
    implements $AppSourceCopyWith<$Res> {
  factory _$$AppSourceImplCopyWith(
          _$AppSourceImpl value, $Res Function(_$AppSourceImpl) then) =
      __$$AppSourceImplCopyWithImpl<$Res>;
  @override
  @useResult
  $Res call(
      {String id,
      AppSourceType type,
      String name,
      String serverUrl,
      String username,
      String password,
      String m3uUrl,
      String epgUrl,
      String status,
      DateTime? expiresAt,
      List<String> allowedOutputFormats,
      DateTime createdAt,
      DateTime updatedAt,
      bool isActive});
}

/// @nodoc
class __$$AppSourceImplCopyWithImpl<$Res>
    extends _$AppSourceCopyWithImpl<$Res, _$AppSourceImpl>
    implements _$$AppSourceImplCopyWith<$Res> {
  __$$AppSourceImplCopyWithImpl(
      _$AppSourceImpl _value, $Res Function(_$AppSourceImpl) _then)
      : super(_value, _then);

  @pragma('vm:prefer-inline')
  @override
  $Res call({
    Object? id = null,
    Object? type = null,
    Object? name = null,
    Object? serverUrl = null,
    Object? username = null,
    Object? password = null,
    Object? m3uUrl = null,
    Object? epgUrl = null,
    Object? status = null,
    Object? expiresAt = freezed,
    Object? allowedOutputFormats = null,
    Object? createdAt = null,
    Object? updatedAt = null,
    Object? isActive = null,
  }) {
    return _then(_$AppSourceImpl(
      id: null == id
          ? _value.id
          : id // ignore: cast_nullable_to_non_nullable
              as String,
      type: null == type
          ? _value.type
          : type // ignore: cast_nullable_to_non_nullable
              as AppSourceType,
      name: null == name
          ? _value.name
          : name // ignore: cast_nullable_to_non_nullable
              as String,
      serverUrl: null == serverUrl
          ? _value.serverUrl
          : serverUrl // ignore: cast_nullable_to_non_nullable
              as String,
      username: null == username
          ? _value.username
          : username // ignore: cast_nullable_to_non_nullable
              as String,
      password: null == password
          ? _value.password
          : password // ignore: cast_nullable_to_non_nullable
              as String,
      m3uUrl: null == m3uUrl
          ? _value.m3uUrl
          : m3uUrl // ignore: cast_nullable_to_non_nullable
              as String,
      epgUrl: null == epgUrl
          ? _value.epgUrl
          : epgUrl // ignore: cast_nullable_to_non_nullable
              as String,
      status: null == status
          ? _value.status
          : status // ignore: cast_nullable_to_non_nullable
              as String,
      expiresAt: freezed == expiresAt
          ? _value.expiresAt
          : expiresAt // ignore: cast_nullable_to_non_nullable
              as DateTime?,
      allowedOutputFormats: null == allowedOutputFormats
          ? _value._allowedOutputFormats
          : allowedOutputFormats // ignore: cast_nullable_to_non_nullable
              as List<String>,
      createdAt: null == createdAt
          ? _value.createdAt
          : createdAt // ignore: cast_nullable_to_non_nullable
              as DateTime,
      updatedAt: null == updatedAt
          ? _value.updatedAt
          : updatedAt // ignore: cast_nullable_to_non_nullable
              as DateTime,
      isActive: null == isActive
          ? _value.isActive
          : isActive // ignore: cast_nullable_to_non_nullable
              as bool,
    ));
  }
}

/// @nodoc
@JsonSerializable()
class _$AppSourceImpl extends _AppSource {
  const _$AppSourceImpl(
      {required this.id,
      required this.type,
      required this.name,
      this.serverUrl = '',
      this.username = '',
      this.password = '',
      this.m3uUrl = '',
      this.epgUrl = '',
      this.status = '',
      this.expiresAt,
      final List<String> allowedOutputFormats = const <String>[],
      required this.createdAt,
      required this.updatedAt,
      this.isActive = false})
      : _allowedOutputFormats = allowedOutputFormats,
        super._();

  factory _$AppSourceImpl.fromJson(Map<String, dynamic> json) =>
      _$$AppSourceImplFromJson(json);

  @override
  final String id;
  @override
  final AppSourceType type;
  @override
  final String name;
  @override
  @JsonKey()
  final String serverUrl;
  @override
  @JsonKey()
  final String username;
  @override
  @JsonKey()
  final String password;
  @override
  @JsonKey()
  final String m3uUrl;
  @override
  @JsonKey()
  final String epgUrl;
  @override
  @JsonKey()
  final String status;
  @override
  final DateTime? expiresAt;
  final List<String> _allowedOutputFormats;
  @override
  @JsonKey()
  List<String> get allowedOutputFormats {
    if (_allowedOutputFormats is EqualUnmodifiableListView)
      return _allowedOutputFormats;
    // ignore: implicit_dynamic_type
    return EqualUnmodifiableListView(_allowedOutputFormats);
  }

  @override
  final DateTime createdAt;
  @override
  final DateTime updatedAt;
  @override
  @JsonKey()
  final bool isActive;

  @override
  String toString() {
    return 'AppSource(id: $id, type: $type, name: $name, serverUrl: $serverUrl, username: $username, password: $password, m3uUrl: $m3uUrl, epgUrl: $epgUrl, status: $status, expiresAt: $expiresAt, allowedOutputFormats: $allowedOutputFormats, createdAt: $createdAt, updatedAt: $updatedAt, isActive: $isActive)';
  }

  @override
  bool operator ==(Object other) {
    return identical(this, other) ||
        (other.runtimeType == runtimeType &&
            other is _$AppSourceImpl &&
            (identical(other.id, id) || other.id == id) &&
            (identical(other.type, type) || other.type == type) &&
            (identical(other.name, name) || other.name == name) &&
            (identical(other.serverUrl, serverUrl) ||
                other.serverUrl == serverUrl) &&
            (identical(other.username, username) ||
                other.username == username) &&
            (identical(other.password, password) ||
                other.password == password) &&
            (identical(other.m3uUrl, m3uUrl) || other.m3uUrl == m3uUrl) &&
            (identical(other.epgUrl, epgUrl) || other.epgUrl == epgUrl) &&
            (identical(other.status, status) || other.status == status) &&
            (identical(other.expiresAt, expiresAt) ||
                other.expiresAt == expiresAt) &&
            const DeepCollectionEquality()
                .equals(other._allowedOutputFormats, _allowedOutputFormats) &&
            (identical(other.createdAt, createdAt) ||
                other.createdAt == createdAt) &&
            (identical(other.updatedAt, updatedAt) ||
                other.updatedAt == updatedAt) &&
            (identical(other.isActive, isActive) ||
                other.isActive == isActive));
  }

  @JsonKey(ignore: true)
  @override
  int get hashCode => Object.hash(
      runtimeType,
      id,
      type,
      name,
      serverUrl,
      username,
      password,
      m3uUrl,
      epgUrl,
      status,
      expiresAt,
      const DeepCollectionEquality().hash(_allowedOutputFormats),
      createdAt,
      updatedAt,
      isActive);

  @JsonKey(ignore: true)
  @override
  @pragma('vm:prefer-inline')
  _$$AppSourceImplCopyWith<_$AppSourceImpl> get copyWith =>
      __$$AppSourceImplCopyWithImpl<_$AppSourceImpl>(this, _$identity);

  @override
  Map<String, dynamic> toJson() {
    return _$$AppSourceImplToJson(
      this,
    );
  }
}

abstract class _AppSource extends AppSource {
  const factory _AppSource(
      {required final String id,
      required final AppSourceType type,
      required final String name,
      final String serverUrl,
      final String username,
      final String password,
      final String m3uUrl,
      final String epgUrl,
      final String status,
      final DateTime? expiresAt,
      final List<String> allowedOutputFormats,
      required final DateTime createdAt,
      required final DateTime updatedAt,
      final bool isActive}) = _$AppSourceImpl;
  const _AppSource._() : super._();

  factory _AppSource.fromJson(Map<String, dynamic> json) =
      _$AppSourceImpl.fromJson;

  @override
  String get id;
  @override
  AppSourceType get type;
  @override
  String get name;
  @override
  String get serverUrl;
  @override
  String get username;
  @override
  String get password;
  @override
  String get m3uUrl;
  @override
  String get epgUrl;
  @override
  String get status;
  @override
  DateTime? get expiresAt;
  @override
  List<String> get allowedOutputFormats;
  @override
  DateTime get createdAt;
  @override
  DateTime get updatedAt;
  @override
  bool get isActive;
  @override
  @JsonKey(ignore: true)
  _$$AppSourceImplCopyWith<_$AppSourceImpl> get copyWith =>
      throw _privateConstructorUsedError;
}
