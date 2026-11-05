import 'package:xml/xml.dart';
import '../models/iptv_models.dart';

class EpgXmlParser {
  /// Parsea un string XMLTV y devuelve entradas EPG.
  static List<EpgEntry> parse(String xml) {
    final doc = XmlDocument.parse(xml);
    final programs = <EpgEntry>[];

    for (final prog in doc.findAllElements('programme')) {
      final channel = prog.getAttribute('channel') ?? '';
      final startAttr = prog.getAttribute('start') ?? '';
      final stopAttr = prog.getAttribute('stop') ?? '';
      final titleElem = prog.getElement('title');
      final descElem = prog.getElement('desc');

      DateTime parseTvTime(String s) {
        if (s.isEmpty) return DateTime.now();

        // Detect timezone offset at end like +0000 or -0200
        final tzMatch = RegExp(r'([+-]\d{4})\s*\$').firstMatch(s);
        String tz = '';
        String core = s;
        if (tzMatch != null) {
          tz = tzMatch.group(1) ?? '';
          core = s.replaceAll(tz, '').trim();
        }

        // common XMLTV format: YYYYMMDDHHMMSS
        final digitsOnly = RegExp(r'^\d{14}\$');
        if (digitsOnly.hasMatch(core)) {
          try {
            final year = int.parse(core.substring(0, 4));
            final month = int.parse(core.substring(4, 6));
            final day = int.parse(core.substring(6, 8));
            final hour = int.parse(core.substring(8, 10));
            final minute = int.parse(core.substring(10, 12));
            final second = int.parse(core.substring(12, 14));
            var dt = DateTime.utc(year, month, day, hour, minute, second);
            if (tz.isNotEmpty) {
              final sign = tz[0];
              final h = int.parse(tz.substring(1, 3));
              final m = int.parse(tz.substring(3, 5));
              final off = Duration(hours: h, minutes: m);
              if (sign == '+') {
                dt = dt.subtract(off);
              } else {
                dt = dt.add(off);
              }
            }
            return dt.toLocal();
          } catch (_) {
            return DateTime.now();
          }
        }

        // Fallback to ISO parse
        try {
          return DateTime.parse(s);
        } catch (_) {
          return DateTime.now();
        }
      }

      final start = startAttr.isNotEmpty ? parseTvTime(startAttr) : DateTime.now();
      final end = stopAttr.isNotEmpty ? parseTvTime(stopAttr) : start.add(const Duration(hours: 1));

      programs.add(EpgEntry(
        channelId: channel,
        title: titleElem?.innerText ?? '',
        start: start,
        end: end,
        description: descElem?.innerText,
      ));
    }

    return programs;
  }
}
