import 'dart:convert';

import 'package:http/http.dart' as http;

import 'image_cache_manager.dart';

class M3uService {
  static final http.Client _client = http.Client();
  static final Map<String, Future<Map<String, List>>> _inFlight = {};
  static final Map<String, Map<String, List>> _cache = {};
  static final Map<String, DateTime> _cacheTime = {};
  static const _cacheTtl = Duration(hours: 12);

  static Future<bool> validatePlaylist(String url) async {
    final parsed = await parsePlaylist(url);
    final streams = parsed['streams'] ?? const [];
    return streams.isNotEmpty;
  }

  static Future<Map<String, List>> parsePlaylist(
    String url, {
    bool force = false,
  }) async {
    final normalized = url.trim();
    if (normalized.isEmpty) return _emptyResult;

    final savedAt = _cacheTime[normalized];
    if (!force &&
        savedAt != null &&
        DateTime.now().difference(savedAt) < _cacheTtl) {
      return _cache[normalized] ?? _emptyResult;
    }

    final running = _inFlight[normalized];
    if (running != null) return running;

    final request = _downloadAndParse(normalized);
    _inFlight[normalized] = request;
    try {
      final parsed = await request;
      if ((parsed['streams'] ?? const []).isNotEmpty) {
        _cache[normalized] = parsed;
        _cacheTime[normalized] = DateTime.now();
      }
      return parsed;
    } finally {
      _inFlight.remove(normalized);
    }
  }

  static Future<Map<String, List>> _downloadAndParse(String url) async {
    try {
      final resp = await _client.get(
        Uri.parse(url),
        headers: const {
          'Accept': 'application/x-mpegURL, audio/mpegurl, text/plain, */*',
          'User-Agent': 'NEXO',
        },
      ).timeout(const Duration(seconds: 25));
      if (resp.statusCode != 200) return _emptyResult;

      final body = utf8.decode(resp.bodyBytes, allowMalformed: true);
      final lines = const LineSplitter().convert(body);

      final categories = <Map<String, dynamic>>[];
      final categoryIdByName = <String, String>{};
      final streams = <Map<String, dynamic>>[];

      String pendingName = '';
      String pendingLogo = '';
      String pendingGroup = 'General';
      bool pendingArchive = false;
      int pendingArchiveDurationHours = 0;
      int row = 1;

      for (final raw in lines) {
        final line = raw.trim();
        if (line.isEmpty) continue;

        if (line.startsWith('#EXTINF')) {
          final commaIndex = line.indexOf(',');
          pendingName = commaIndex >= 0
              ? line.substring(commaIndex + 1).trim()
              : 'Canal $row';

          final attrs = _parseAttributes(line);
          pendingLogo = _resolvePlaylistUrl(attrs['tvg-logo'] ?? '', url);
          pendingGroup = attrs['group-title']?.trim().isNotEmpty == true
              ? attrs['group-title']!.trim()
              : 'General';

          final catchup = (attrs['catchup'] ?? '').toLowerCase();
          final catchupDays = int.tryParse(attrs['catchup-days'] ?? '') ?? 0;
          pendingArchive =
              catchup.isNotEmpty && catchup != '0' && catchup != 'no';
          pendingArchiveDurationHours =
              catchupDays > 0 ? (catchupDays * 24) : 0;
          continue;
        }

        if (line.startsWith('#')) continue;

        final streamUrl = line;
        final categoryId = categoryIdByName.putIfAbsent(
          pendingGroup,
          () {
            final id = 'm3u_cat_${categoryIdByName.length + 1}';
            categories.add({'category_id': id, 'category_name': pendingGroup});
            return id;
          },
        );

        streams.add({
          'stream_id': 'm3u_stream_$row',
          'name': pendingName.isEmpty ? 'Canal $row' : pendingName,
          'stream_icon': pendingLogo,
          'category_id': categoryId,
          'category_name': pendingGroup,
          'stream_url': streamUrl,
          'tv_archive': pendingArchive ? 1 : 0,
          'tv_archive_duration': pendingArchiveDurationHours,
        });

        row++;
        pendingName = '';
        pendingLogo = '';
        pendingGroup = 'General';
        pendingArchive = false;
        pendingArchiveDurationHours = 0;
      }

      return {'categories': categories, 'streams': streams};
    } catch (_) {
      return _cache[url] ?? _emptyResult;
    }
  }

  static Map<String, List> get _emptyResult =>
      {'categories': const [], 'streams': const []};

  static Map<String, String> _parseAttributes(String extInfLine) {
    final attrs = <String, String>{};
    final regex = RegExp(r'''([\w-]+)\s*=\s*(?:"([^"]*)"|'([^']*)')''');
    for (final m in regex.allMatches(extInfLine)) {
      attrs[m.group(1)!.toLowerCase()] = m.group(2) ?? m.group(3) ?? '';
    }
    return attrs;
  }

  static String _resolvePlaylistUrl(String raw, String playlistUrl) {
    final normalized = NexoImageCacheManager.normalizeUrl(raw);
    if (normalized.isEmpty) return '';
    final uri = Uri.tryParse(normalized);
    if (uri != null && uri.hasScheme) return normalized;

    final base = Uri.tryParse(playlistUrl);
    if (base == null || !base.hasScheme) return normalized;
    return base.resolve(normalized).toString();
  }
}
