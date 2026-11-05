import 'package:nexo_player/core/network/dio_factory.dart';
import 'package:nexo_player/core/storage/entities/stored_source.dart';
import 'package:nexo_player/features/auth/data/auth_repository.dart';
import 'package:nexo_player/features/auth/data/m3u_playlist_parser.dart';
import 'package:nexo_player/features/auth/data/source_repository.dart';
import 'package:nexo_player/features/auth/data/xtream_api_client.dart';
import 'package:nexo_player/features/player/data/native_player_bridge.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:isar/isar.dart';
import 'package:path_provider/path_provider.dart';

final appBootstrapProvider = Provider<AppBootstrap>(
  (ref) =>
      throw UnimplementedError('AppBootstrap must be overridden in main()'),
);

class AppBootstrap {
  const AppBootstrap({
    required this.isar,
    required this.sourceRepository,
    required this.authRepository,
    required this.nativePlayerBridge,
  });

  final Isar isar;
  final SourceRepository sourceRepository;
  final AuthRepository authRepository;
  final NativePlayerBridge nativePlayerBridge;
}

Future<AppBootstrap> bootstrapApp() async {
  final isar = await _openIsar();
  final dio = buildNexoDio();
  final sourceRepository = SourceRepository(isar);
  final nativePlayerBridge = NativePlayerBridge();

  await nativePlayerBridge.initialize();

  final authRepository = AuthRepository(
    sourceRepository: sourceRepository,
    xtreamApiClient: XtreamApiClient(dio),
    m3uPlaylistParser: M3uPlaylistParser(dio),
  );

  return AppBootstrap(
    isar: isar,
    sourceRepository: sourceRepository,
    authRepository: authRepository,
    nativePlayerBridge: nativePlayerBridge,
  );
}

Future<Isar> _openIsar() async {
  if (kIsWeb) {
    return Isar.open(
      [StoredSourceSchema],
      directory: '',
      name: 'nexo_clean_room',
      inspector: false,
    );
  }

  final directory = await getApplicationSupportDirectory();
  return Isar.open(
    [StoredSourceSchema],
    directory: directory.path,
    name: 'nexo_clean_room',
    inspector: false,
  );
}
