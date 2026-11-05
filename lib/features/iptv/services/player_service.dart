import '../models/iptv_models.dart';
import 'stream_builder.dart';

class PlayerService {
  final StreamBuilderService streamBuilder;

  PlayerService({StreamBuilderService? streamBuilder})
      : streamBuilder = streamBuilder ?? StreamBuilderService();

  /// Prepara los metadatos necesarios para el reproductor integrado (URL + headers).
  Map<String, dynamic> preparePlayback(
      {required String baseUrl,
      required IptvStream stream,
      String format = 'ts',
      String? username,
      String? password,
      String? authToken}) {
    return streamBuilder.preparePlaybackInfo(
        baseUrl: baseUrl,
        stream: stream,
        format: format,
        username: username,
        password: password,
        authToken: authToken);
  }
}
