import 'package:nexo_player/core/storage/entities/stored_source.dart';
import 'package:nexo_player/shared/models/app_source.dart';
import 'package:isar/isar.dart';

class SourceRepository {
  const SourceRepository(this._isar);

  final Isar _isar;

  Future<List<AppSource>> getAllSources() async {
    final sources = await _isar.storedSources.where().findAll();
    final mapped = sources.map(_toModel).toList(growable: false);
    mapped.sort((a, b) {
      if (a.isActive != b.isActive) {
        return a.isActive ? -1 : 1;
      }
      return b.updatedAt.compareTo(a.updatedAt);
    });
    return mapped;
  }

  Future<AppSource?> getActiveSource() async {
    final source =
        await _isar.storedSources.filter().isActiveEqualTo(true).findFirst();
    return source == null ? null : _toModel(source);
  }

  Future<void> saveAndActivate(AppSource source) async {
    await _isar.writeTxn(() async {
      final allSources = await _isar.storedSources.where().findAll();
      for (final record in allSources) {
        if (record.isActive) {
          record.isActive = false;
        }
      }
      if (allSources.isNotEmpty) {
        await _isar.storedSources.putAll(allSources);
      }

      final existing = await _isar.storedSources
          .filter()
          .sourceIdEqualTo(source.id)
          .findFirst();
      final record = existing ?? StoredSource();
      _applyModel(record, source.copyWith(isActive: true));
      await _isar.storedSources.put(record);
    });
  }

  Future<void> setActiveSource(String sourceId) async {
    await _isar.writeTxn(() async {
      final allSources = await _isar.storedSources.where().findAll();
      for (final record in allSources) {
        record.isActive = record.sourceId == sourceId;
      }
      if (allSources.isNotEmpty) {
        await _isar.storedSources.putAll(allSources);
      }
    });
  }

  Future<void> clearActiveSource() async {
    await _isar.writeTxn(() async {
      final allSources = await _isar.storedSources.where().findAll();
      for (final record in allSources) {
        record.isActive = false;
      }
      if (allSources.isNotEmpty) {
        await _isar.storedSources.putAll(allSources);
      }
    });
  }

  AppSource _toModel(StoredSource record) {
    return AppSource(
      id: record.sourceId,
      type: record.type == 'm3u' ? AppSourceType.m3u : AppSourceType.xtream,
      name: record.name,
      serverUrl: record.serverUrl,
      username: record.username,
      password: record.password,
      m3uUrl: record.m3uUrl,
      epgUrl: record.epgUrl,
      status: record.status,
      expiresAt: record.expiresAt,
      allowedOutputFormats: record.allowedOutputFormats,
      createdAt: record.createdAt,
      updatedAt: record.updatedAt,
      isActive: record.isActive,
    );
  }

  void _applyModel(StoredSource record, AppSource source) {
    record.sourceId = source.id;
    record.type = source.type.name;
    record.name = source.name;
    record.serverUrl = source.serverUrl;
    record.username = source.username;
    record.password = source.password;
    record.m3uUrl = source.m3uUrl;
    record.epgUrl = source.epgUrl;
    record.status = source.status;
    record.allowedOutputFormats =
        source.allowedOutputFormats.toList(growable: false);
    record.expiresAt = source.expiresAt;
    record.createdAt = source.createdAt;
    record.updatedAt = source.updatedAt;
    record.isActive = source.isActive;
  }
}
