import 'package:flutter_test/flutter_test.dart';
import 'package:nexo_player/features/iptv/network/http_client.dart';
import 'package:nexo_player/features/iptv/network/xtream_api.dart';

void main() {
  test('XtreamApi instantiation', () {
    final http = HttpClient();
    final api = XtreamApi(httpClient: http);
    expect(api, isNotNull);
  });
}
