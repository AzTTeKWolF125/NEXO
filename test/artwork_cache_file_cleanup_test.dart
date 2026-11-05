import 'dart:io' as io;
import 'dart:typed_data';

import 'package:nexo_player/services/image_cache_manager.dart';
import 'package:file/file.dart' show File;
import 'package:file/local.dart';
import 'package:flutter_cache_manager/flutter_cache_manager.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:path/path.dart' as path;

class _ImageFileSystem implements FileSystem {
  _ImageFileSystem(this.root);
  final String root;
  @override
  Future<File> createFile(String name) async =>
      const LocalFileSystem().file(path.join(root, name));
}

class _ChangingPosterService extends FileService {
  int bytes = 16;
  @override
  Future<FileServiceResponse> get(String url,
          {Map<String, String>? headers}) async =>
      HttpGetResponse(http.StreamedResponse(Stream.value(Uint8List(bytes)), 200,
          contentLength: bytes, headers: {'content-type': 'image/jpeg'}));
}

void main() {
  test('same-URL replacement updates the byte quota and evicts the larger file',
      () async {
    final root = await io.Directory.systemTemp.createTemp('nexo-cache-');
    final images = await io.Directory(path.join(root.path, 'images')).create();
    final service = _ChangingPosterService();
    final manager = NexoImageCacheManager.createForTesting(
        Config(
          'resize-test',
          repo:
              JsonCacheInfoRepository(path: path.join(root.path, 'index.json')),
          fileSystem: _ImageFileSystem(images.path),
          fileService: service,
        ),
        maximumBytes: 64);
    addTearDown(() async {
      await manager.dispose();
      await root.delete(recursive: true);
    });
    const url = 'https://example.invalid/same-poster.jpg';
    await manager.downloadFile(url);
    await Future<void>.delayed(Duration.zero);
    var result =
        await NexoImageCacheManager.enforceDiskBudget(manager: manager);
    expect(result.remainingBytes, 16);
    service.bytes = 96;
    final larger = await manager.downloadFile(url, force: true);
    await Future<void>.delayed(Duration.zero);
    result = await NexoImageCacheManager.enforceDiskBudget(manager: manager);
    expect(result.deletedEntries, 1);
    expect(result.remainingBytes, 0);
    expect(await larger.file.exists(), isFalse);
  });

  test('eviction removes the actual image as well as its database record',
      () async {
    final root = await io.Directory.systemTemp.createTemp('nexo-cache-');
    final images = await io.Directory(path.join(root.path, 'images')).create();
    final repo =
        JsonCacheInfoRepository(path: path.join(root.path, 'index.json'));
    final manager = NexoImageCacheManager.createForTesting(Config(
      'cleanup-test',
      repo: repo,
      fileSystem: _ImageFileSystem(images.path),
    ));
    addTearDown(() async {
      await manager.dispose();
      await root.delete(recursive: true);
    });
    final image = await manager.putFile(
        'https://example.invalid/poster.jpg', Uint8List(1024),
        fileExtension: 'jpg');
    // putFile schedules its repository insertion without awaiting it.
    await Future<void>.delayed(Duration.zero);
    expect(await image.exists(), isTrue);
    expect(await repo.getAllObjects(), hasLength(1));
    await manager.removeFile('https://example.invalid/poster.jpg');
    expect(await image.exists(), isFalse,
        reason: 'Deleting a relative database path alone leaves disk occupied');
    expect(await repo.getAllObjects(), isEmpty);
    expect(await manager.getFileFromCache('https://example.invalid/poster.jpg'),
        isNull);
  });

  test('cleanup reclaims old unindexed files and preserves a current download',
      () async {
    final root = await io.Directory.systemTemp.createTemp('nexo-cache-');
    final images = await io.Directory(path.join(root.path, 'images')).create();
    final old = await io.File(path.join(images.path, 'old-partial.jpg'))
        .writeAsBytes([1, 2]);
    await old.setLastModified(DateTime.now().subtract(const Duration(days: 1)));
    final current = await io.File(path.join(images.path, 'current-write.jpg'))
        .writeAsBytes([3, 4]);
    final unrelated = await io.File(path.join(root.path, 'keep.txt'))
        .writeAsString('outside the dedicated image folder');
    final manager = NexoImageCacheManager.createForTesting(Config(
      'cleanup-test',
      repo: JsonCacheInfoRepository(path: path.join(root.path, 'index.json')),
      fileSystem: _ImageFileSystem(images.path),
    ));
    addTearDown(() async {
      await manager.dispose();
      await root.delete(recursive: true);
    });
    await manager.emptyCache();
    expect(await old.exists(), isFalse);
    expect(await current.exists(), isTrue);
    expect(await unrelated.exists(), isTrue);
  });
}
