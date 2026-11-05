import 'dart:io';

import 'package:file_picker/file_picker.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

class AccountAvatarStorage {
  static const int maxBytes = 8 * 1024 * 1024;

  static Future<String?> pickFromGallery() async {
    final result = await FilePicker.pickFiles(
      type: FileType.custom,
      allowedExtensions: const ['jpg', 'jpeg', 'png', 'webp'],
      allowMultiple: false,
      withData: false,
    );
    if (result == null || result.files.isEmpty) return null;

    final selected = result.files.single;
    final sourcePath = selected.path;
    if (sourcePath == null || sourcePath.trim().isEmpty) {
      throw const FileSystemException('No se pudo abrir la imagen.');
    }

    final source = File(sourcePath);
    final length = await source.length();
    if (length <= 0 || length > maxBytes) {
      throw const FileSystemException('La imagen debe pesar menos de 8 MB.');
    }

    final support = await getApplicationSupportDirectory();
    final directory = Directory(p.join(support.path, 'profile_images'));
    if (!await directory.exists()) await directory.create(recursive: true);

    final rawExtension = p.extension(selected.name).toLowerCase();
    final extension =
        const {'.jpg', '.jpeg', '.png', '.webp'}.contains(rawExtension)
            ? rawExtension
            : '.jpg';
    final destination = File(
      p.join(
        directory.path,
        'profile_${DateTime.now().microsecondsSinceEpoch}$extension',
      ),
    );
    await source.copy(destination.path);
    return destination.path;
  }

  static Future<void> deleteIfManaged(String path) async {
    if (path.trim().isEmpty) return;
    try {
      final support = await getApplicationSupportDirectory();
      final managedRoot =
          p.normalize(p.join(support.path, 'profile_images')).toLowerCase();
      final candidate = p.normalize(File(path).absolute.path).toLowerCase();
      if (!p.isWithin(managedRoot, candidate)) return;
      final file = File(path);
      if (await file.exists()) await file.delete();
    } catch (_) {
      // Una imagen de perfil nunca debe bloquear el cambio o borrado de cuenta.
    }
  }
}
