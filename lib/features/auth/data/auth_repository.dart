import 'package:nexo_player/features/auth/data/m3u_playlist_parser.dart';
import 'package:nexo_player/features/auth/data/source_repository.dart';
import 'package:nexo_player/features/auth/data/xtream_api_client.dart';
import 'package:nexo_player/shared/models/app_source.dart';
import 'package:nexo_player/shared/models/m3u_playlist_preview.dart';
import 'package:nexo_player/shared/models/xtream_account_profile.dart';

class AuthRepository {
  const AuthRepository({
    required this.sourceRepository,
    required this.xtreamApiClient,
    required this.m3uPlaylistParser,
  });

  final SourceRepository sourceRepository;
  final XtreamApiClient xtreamApiClient;
  final M3uPlaylistParser m3uPlaylistParser;

  Future<XtreamAccountProfile> previewXtream({
    required String serverUrl,
    required String username,
    required String password,
  }) {
    return xtreamApiClient.validate(
      serverUrl: serverUrl,
      username: username,
      password: password,
    );
  }

  Future<M3uPlaylistPreview> previewM3u({
    required String playlistUrl,
    String? epgUrl,
  }) {
    return m3uPlaylistParser.inspectPlaylist(
      playlistUrl: playlistUrl,
      explicitEpgUrl: epgUrl,
    );
  }

  Future<AppSource> signInXtream({
    required String name,
    required String serverUrl,
    required String username,
    required String password,
  }) async {
    final profile = await previewXtream(
      serverUrl: serverUrl,
      username: username,
      password: password,
    );
    final now = DateTime.now();
    final normalizedName = name.trim().isNotEmpty
        ? name.trim()
        : '${profile.displayName} · Xtream';

    final source = AppSource(
      id: 'xtream:${profile.normalizedBaseUrl.toLowerCase()}|${username.trim().toLowerCase()}',
      type: AppSourceType.xtream,
      name: normalizedName,
      serverUrl: profile.normalizedBaseUrl,
      username: username.trim(),
      password: password,
      status: profile.status,
      expiresAt: profile.expiresAt,
      allowedOutputFormats: profile.allowedOutputFormats,
      createdAt: now,
      updatedAt: now,
      isActive: true,
    );

    await sourceRepository.saveAndActivate(source);
    return source;
  }

  Future<AppSource> importM3u({
    required String name,
    required String playlistUrl,
    String? epgUrl,
  }) async {
    final preview = await previewM3u(
      playlistUrl: playlistUrl,
      epgUrl: epgUrl,
    );
    final now = DateTime.now();
    final displayName = name.trim().isNotEmpty
        ? name.trim()
        : _derivePlaylistName(preview.resolvedPlaylistUrl);

    final source = AppSource(
      id: 'm3u:${preview.resolvedPlaylistUrl.toLowerCase()}',
      type: AppSourceType.m3u,
      name: displayName,
      m3uUrl: preview.resolvedPlaylistUrl,
      epgUrl: preview.resolvedEpgUrl ?? epgUrl?.trim() ?? '',
      status: '${preview.channelsCount} channels imported',
      createdAt: now,
      updatedAt: now,
      isActive: true,
    );

    await sourceRepository.saveAndActivate(source);
    return source;
  }

  String _derivePlaylistName(String playlistUrl) {
    final uri = Uri.tryParse(playlistUrl);
    if (uri == null || uri.host.trim().isEmpty) {
      return 'Playlist import';
    }
    return uri.host;
  }
}
