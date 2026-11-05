// Keep distinct streams even when their language matches: forced subtitles,
// SDH and full subtitles are different choices, not duplicate languages.
List<Map<dynamic, dynamic>> prepareTrackOptions(
  List<Map<dynamic, dynamic>> tracks, {
  required String fallbackPrefix,
}) {
  final byId = <String, Map<dynamic, dynamic>>{};
  for (var i = 0; i < tracks.length; i++) {
    final track = tracks[i];
    final rawId = '${track['id'] ?? ''}'.trim();
    // Missing IDs are not evidence that two distinct streams are duplicates.
    final id = rawId.isEmpty ? 'unknown-$i' : rawId;
    final previous = byId[id];
    byId[id] = {
      ...?previous,
      for (final entry in track.entries)
        if (entry.value != null &&
            !(entry.value is String && (entry.value as String).trim().isEmpty))
          entry.key: entry.value,
      'id': rawId.isEmpty ? id : track['id'],
      'selected': track['selected'] == true || previous?['selected'] == true
    };
  }
  final result = byId.values.toList();
  final bases = <String>[];
  for (var i = 0; i < result.length; i++) {
    final track = result[i];
    final language =
        '${track['language'] ?? ''}'.trim().toLowerCase().replaceAll('_', '-');
    final code = language.split('-').first;
    final name = _languages[code];
    final title = '${track['title'] ?? ''}'.trim();
    final raw = title.isNotEmpty ? title : '${track['label'] ?? ''}'.trim();
    final details = <String>[];
    final rawLower = raw.toLowerCase();
    if (track['forced'] == true ||
        RegExp(r'forced|forzados?|forzadas?').hasMatch(rawLower)) {
      details.add('Forzados');
    }
    if (track['hearingImpaired'] == true ||
        RegExp(r'\bsdh\b|hearing|sordos|\bcc\b').hasMatch(rawLower)) {
      details.add('SDH');
    }
    if (track['commentary'] == true || rawLower.contains('comment')) {
      details.add('Comentarios');
    }
    if (track['descriptive'] == true ||
        RegExp(r'audiodescri|audio.?description').hasMatch(rawLower)) {
      details.add('Audiodescripción');
    }
    if (rawLower.contains('latino') ||
        language == 'es-419' ||
        language == 'es-mx') {
      details.add('Latino');
    } else if (rawLower.contains('castellano') || language == 'es-es') {
      details.add('España');
    } else if (language.contains('-')) {
      details.add(language.substring(language.indexOf('-') + 1).toUpperCase());
    }
    final channelValue = track['channelCount'];
    final channels = channelValue is num
        ? channelValue.toInt()
        : int.tryParse('$channelValue') ?? 0;
    if (channels > 0) {
      details.add(channels == 1
          ? 'Mono'
          : channels == 2
              ? 'Estéreo'
              : channels == 6
                  ? '5.1'
                  : channels == 8
                      ? '7.1'
                      : '$channels canales');
    }
    final codec =
        _readableCodec('${track['mimeType'] ?? track['codec'] ?? ''}');
    if (codec != null) details.add(codec);
    // Preserve useful source titles; do not print FFmpeg's technical dump.
    if (raw.isNotEmpty &&
        raw.length <= 64 &&
        rawLower != code &&
        rawLower != name?.toLowerCase() &&
        !RegExp(r'codec|bitrate|\bhz\b|\baudio\b|\btimedtext\b|\bsubtitle\b')
            .hasMatch(rawLower) &&
        !details.any((detail) => detail.toLowerCase() == rawLower) &&
        !RegExp(r'^(espa[ñn]ol|spanish)( (latino|latam|castellano|espa[ñn]a))?$')
            .hasMatch(rawLower) &&
        !_languages.containsKey(rawLower)) {
      details.add(raw);
    }
    final base = name ??
        (language.isNotEmpty && language != 'und'
            ? language.toUpperCase()
            : raw.isNotEmpty
                ? raw
                : '$fallbackPrefix ${i + 1}');
    bases.add([
      base,
      ...details.where((d) => d.toLowerCase() != base.toLowerCase())
    ].join(' · '));
  }
  final totals = <String, int>{};
  for (final base in bases) {
    totals[base] = (totals[base] ?? 0) + 1;
  }
  final seen = <String, int>{};
  for (var i = 0; i < result.length; i++) {
    final base = bases[i];
    final ordinal = (seen[base] ?? 0) + 1;
    seen[base] = ordinal;
    result[i]['displayLabel'] =
        totals[base]! > 1 ? '$base · Pista $ordinal' : base;
  }
  return result;
}

String? _readableCodec(String value) {
  final codec = value.toLowerCase();
  if (codec.contains('eac3') || codec.contains('e-ac-3')) {
    return 'Dolby Digital Plus';
  }
  if (codec.contains('ac3') || codec.contains('ac-3')) return 'Dolby Digital';
  if (codec.contains('truehd')) return 'TrueHD';
  if (codec.contains('dts')) return 'DTS';
  if (codec.contains('aac') || codec.contains('mp4a')) return 'AAC';
  if (codec.contains('flac')) return 'FLAC';
  if (codec.contains('opus')) return 'Opus';
  if (codec.contains('pgs') || codec.contains('hdmv')) return 'PGS';
  if (codec.contains('dvb')) return 'DVB';
  if (codec.contains('subrip') || codec.contains('srt')) return 'SRT';
  if (codec.contains('ass') || codec.contains('ssa')) return 'ASS';
  if (codec.contains('vtt')) return 'WebVTT';
  return null;
}

const _languages = {
  'spa': 'Español',
  'esp': 'Español',
  'es': 'Español',
  'lat': 'Español (Latino)',
  'eng': 'Inglés',
  'en': 'Inglés',
  'jpn': 'Japonés',
  'ja': 'Japonés',
  'por': 'Portugués',
  'pt': 'Portugués',
  'pob': 'Portugués (Brasil)',
  'fra': 'Francés',
  'fre': 'Francés',
  'fr': 'Francés',
  'ita': 'Italiano',
  'it': 'Italiano',
  'deu': 'Alemán',
  'ger': 'Alemán',
  'de': 'Alemán',
  'kor': 'Coreano',
  'ko': 'Coreano',
  'chi': 'Chino',
  'zho': 'Chino',
  'zh': 'Chino',
  'rus': 'Ruso',
  'ru': 'Ruso',
  'ara': 'Árabe',
  'ar': 'Árabe',
};

/// Desktop/fallback counterpart of the native subtitle preference. Explicit
/// Off and manual tracks survive decoder recovery, but reset for a new item.
class SubtitlePreference {
  bool _manual = false;
  Map<dynamic, dynamic>? _choice;

  void reset() {
    _manual = false;
    _choice = null;
  }

  void select(String? id, List<Map<dynamic, dynamic>> tracks) {
    final available =
        tracks.where((t) => '${t['id']}' == id && t['supported'] != false);
    if (id != null && available.isEmpty) {
      throw StateError('Subtitle track is unavailable');
    }
    _manual = true;
    _choice = id == null ? null : Map<dynamic, dynamic>.of(available.first);
  }

  String? resolve(List<Map<dynamic, dynamic>> tracks) {
    final usable = tracks.where((t) => t['supported'] != false).toList();
    if (_manual) {
      final previous = _choice;
      if (previous == null) return null;
      bool same(Map<dynamic, dynamic> track) =>
          _plain('${track['language'] ?? ''}') ==
              _plain('${previous['language'] ?? ''}') &&
          _plain('${track['label'] ?? ''}') ==
              _plain('${previous['label'] ?? ''}') &&
          (track['forced'] == true) == (previous['forced'] == true) &&
          (track['hearingImpaired'] == true) ==
              (previous['hearingImpaired'] == true);
      final exact =
          usable.where((t) => '${t['id']}' == '${previous['id']}' && same(t));
      final remapped = exact.isNotEmpty ? exact : usable.where(same);
      return remapped.isEmpty ? null : '${remapped.first['id']}';
    }
    Map<dynamic, dynamic>? best;
    var bestScore = -1;
    for (final track in usable) {
      final language =
          _plain('${track['language'] ?? ''}').replaceAll('_', '-');
      final label = _plain('${track['label'] ?? ''}');
      final spanish = {'es', 'spa', 'esp', 'lat'}
              .contains(language.split('-').first) ||
          RegExp(r'\b(es|spa|esp|spanish|espanol|castellano|latino|latam)\b')
              .hasMatch(label);
      if (!spanish) continue;
      final text = '$language $label';
      final forced = track['forced'] == true ||
          RegExp(r'\b(forced|forzad[oa]s?)\b').hasMatch(text);
      final sdh = track['hearingImpaired'] == true ||
          RegExp(r'\b(sdh|cc|hearing|sordos)\b').hasMatch(text);
      final score = 100 +
          (RegExp(r'latino|latam|es[-_](419|mx)').hasMatch(text) ? 5 : 0) -
          (forced ? 30 : 0) -
          (sdh ? 15 : 0);
      if (score > bestScore) {
        bestScore = score;
        best = track;
      }
    }
    return best == null ? null : '${best['id']}';
  }

  String _plain(String value) => value
      .toLowerCase()
      .trim()
      .replaceAll('ñ', 'n')
      .replaceAll('á', 'a')
      .replaceAll('é', 'e')
      .replaceAll('í', 'i')
      .replaceAll('ó', 'o')
      .replaceAll('ú', 'u');
}
