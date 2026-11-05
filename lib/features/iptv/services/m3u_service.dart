import 'package:dio/dio.dart';

import '../network/http_client.dart';
import '../parsers/m3u_parser.dart';
import '../models/iptv_models.dart';

class M3uService {
  final HttpClient _http;

  M3uService({HttpClient? http}) : _http = http ?? HttpClient();

  /// Parsea una playlist M3U desde contenido ya disponible.
  List<IptvStream> parseFromContent(String content, {String? baseUrl}) => M3uParser.parse(content, baseUrl: baseUrl);

  /// Descarga la playlist desde una URL y la parsea.
  Future<List<IptvStream>> fetchAndParse(String url) async {
    final resp = await _http.dio.get<String>(url, options: Options(responseType: ResponseType.plain));
    final content = resp.data ?? '';
    return parseFromContent(content, baseUrl: url);
  }
}
