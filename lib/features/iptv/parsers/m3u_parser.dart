import '../models/iptv_models.dart';

/// Parser más robusto para playlists M3U.
class M3uParser {
  /// Parsea el contenido de una playlist M3U y devuelve una lista de streams.
  ///
  /// Soporta atributos comunes en `#EXTINF` como `tvg-id`, `tvg-logo`, `group-title`
  /// y `custom_sid` cuando están presentes.
  static List<IptvStream> parse(String content, {String? baseUrl}) {
    final lines = content.split(RegExp(r'\r?\n'));
    final List<IptvStream> result = [];
    String? extinfLine;

    for (var raw in lines) {
      final line = raw.trim();
      if (line.isEmpty) continue;

      if (line.startsWith('#EXTINF')) {
        extinfLine = line;
        continue;
      }

      // URL line following an #EXTINF
      if (!line.startsWith('#') && extinfLine != null) {
        final url = line;
        // Parse attributes and title
        String title = '';
        String? tvgId;
        String? tvgLogo;
        String? groupTitle;
        String? customSid;

        final commaIndex = extinfLine.indexOf(',');
        String attributesPart = '';
        if (commaIndex != -1) {
          attributesPart =
              extinfLine.substring(7, commaIndex).trim(); // after '#EXTINF:'
          title = extinfLine.substring(commaIndex + 1).trim();
        } else {
          attributesPart = extinfLine.substring(7).trim();
        }

        final attrRegex =
            RegExp(r'''(\w[\w-]*)\s*=\s*(?:"([^"]*)"|'([^']*)')''');
        for (final m in attrRegex.allMatches(attributesPart)) {
          final k = m.group(1)?.toLowerCase();
          final v = m.group(2) ?? m.group(3);
          if (k == null || v == null) continue;
          switch (k) {
            case 'tvg-id':
              tvgId = v;
              break;
            case 'tvg-logo':
              tvgLogo = v;
              break;
            case 'group-title':
              groupTitle = v;
              break;
            case 'custom_sid':
            case 'custom-sid':
              customSid = v;
              break;
          }
        }

        if (title.isEmpty) {
          final uri = Uri.tryParse(url);
          title = (uri != null && uri.pathSegments.isNotEmpty)
              ? uri.pathSegments.last
              : url;
        }

        final id = tvgId ?? customSid ?? Uri.encodeComponent('$title|$url');

        result.add(IptvStream(
          streamId: id,
          name: title,
          streamIcon: tvgLogo,
          streamType: null,
          categoryId: groupTitle,
          customSid: customSid,
          isAdult: null,
        ));

        extinfLine = null;
      }
    }

    return result;
  }
}
