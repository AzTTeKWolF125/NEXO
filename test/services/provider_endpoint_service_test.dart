import 'package:nexo_player/services/provider_endpoint_service.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  test('unconfigured private access never uses the last manual Xtream URL',
      () async {
    SharedPreferences.setMockInitialValues({
      'xtream_base_url_last_good': 'http://unrelated.example.invalid:8080',
    });

    expect(await ProviderEndpointService.resolve(), isEmpty);
    expect(
      await ProviderEndpointService.resolve(enteredUrl: '192.0.2.18:8080'),
      ['http://192.0.2.18:8080'],
    );
    expect(
      await ProviderEndpointService.resolve(enteredUrl: 'http://not a host'),
      isEmpty,
    );
  });
}
