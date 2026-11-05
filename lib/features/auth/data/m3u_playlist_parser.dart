import 'dart:convert';

import 'package:nexo_player/shared/models/m3u_playlist_preview.dart';
import 'package:dio/dio.dart';

class M3uPlaylistParser {
  const M3uPlaylistParser(this._dio);

  final Dio _dio;

  Future<M3uPlaylistPreview> inspectPlaylist({
    required String playlistUrl,
    String? explicitEpgUrl,
  }) async {
    final normalizedUrl = playlistUrl.trim();
    if (normalizedUrl.isEmpty) {
      throw Exception('Playlist URL is required.');
    }

    final response = await _dio.get<List<int>>(
      normalizedUrl,
      options: Options(responseType: ResponseType.bytes),
    );

    if (response.statusCode != 200 || response.data == null) {
      throw Exception('Playlist could not be downloaded.');
    }

    final text = utf8.decode(response.data!, allowMalformed: true);
    final lines = const LineSplitter().convert(text);

    final categories = <String>{};
    final channelNames = <String>[];
    var catchupChannels = 0;

    var currentName = '';
    var currentGroup = 'General';
    var currentCatchup = false;

    String? resolvedEpgUrl = explicitEpgUrl?.trim().isNotEmpty == true
        ? explicitEpgUrl!.trim()
        : null;

    for (final rawLine in lines) {
      final line = rawLine.trim();
      if (line.isEmpty) {
        continue;
      }

      if (line.startsWith('#EXTM3U') && resolvedEpgUrl == null) {
        final headerAttributes = _parseAttributes(line);
        resolvedEpgUrl =
            headerAttributes['x-tvg-url']?.trim().isNotEmpty == true
                ? headerAttributes['x-tvg-url']!.trim()
                : headerAttributes['url-tvg']?.trim();
        continue;
      }

      if (line.startsWith('#EXTINF')) {
        final commaIndex = line.indexOf(',');
        currentName = commaIndex >= 0
            ? line.substring(commaIndex + 1).trim()
            : 'Channel ${channelNames.length + 1}';
        final attributes = _parseAttributes(line);
        currentGroup = attributes['group-title']?.trim().isNotEmpty == true
            ? attributes['group-title']!.trim()
            : 'General';
        currentCatchup = _hasCatchup(attributes);
        continue;
      }

      if (line.startsWith('#')) {
        continue;
      }

      categories.add(currentGroup);
      channelNames.add(currentName.isEmpty
          ? 'Channel ${channelNames.length + 1}'
          : currentName);
      if (currentCatchup) {
        catchupChannels++;
      }

      currentName = '';
      currentGroup = 'General';
      currentCatchup = false;
    }

    if (channelNames.isEmpty) {
      throw Exception('Playlist did not contain any playable channels.');
    }

    return M3uPlaylistPreview(
      resolvedPlaylistUrl: normalizedUrl,
      resolvedEpgUrl: resolvedEpgUrl,
      channelsCount: channelNames.length,
      categoriesCount: categories.length,
      catchupChannelsCount: catchupChannels,
      sampleChannels: channelNames.take(5).toList(growable: false),
    );
  }

  Map<String, String> _parseAttributes(String value) {
    final attributes = <String, String>{};
    final regex = RegExp(r'([\w-]+)="([^"]*)"');
    for (final match in regex.allMatches(value)) {
      final key = match.group(1)?.toLowerCase();
      final rawValue = match.group(2);
      if (key == null || rawValue == null) {
        continue;
      }
      attributes[key] = rawValue;
    }
    return attributes;
  }

  bool _hasCatchup(Map<String, String> attributes) {
    final catchup = attributes['catchup']?.trim().toLowerCase() ?? '';
    final days = int.tryParse(attributes['catchup-days']?.trim() ?? '') ?? 0;

    return catchup.isNotEmpty && catchup != '0' && catchup != 'no' || days > 0;
  }
}
