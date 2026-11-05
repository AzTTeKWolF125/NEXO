import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'package:nexo_player/models/models.dart';
import 'package:nexo_player/services/api_service.dart';
import 'package:nexo_player/state/app_state.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  // These tests deliberately exercise a loopback HttpServer. The widget-test
  // global override would otherwise replace all HTTP replies with status 400.
  HttpOverrides.global = null;
  setUp(() => SharedPreferences.setMockInitialValues({}));

  test('corrected credentials reconnect without deleting the account',
      () async {
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    var requests = 0;
    server.listen((request) async {
      requests++;
      final valid = request.uri.queryParameters['password'] == 'correct';
      request.response.statusCode = valid ? 200 : 403;
      request.response.write(jsonEncode({
        'user_info': {
          'auth': valid ? 1 : 0,
          'status': valid ? 'Active' : 'Disabled'
        }
      }));
      await request.response.close();
    });
    addTearDown(() => server.close(force: true));
    final state = AppState();
    addTearDown(state.dispose);
    final account = Account(
        name: 'Prueba',
        baseUrl: '127.0.0.1:${server.port}',
        username: 'user',
        password: 'wrong');
    await state.addAccount(account);
    expect(await ApiService(account).getUserInfo(), isNull);
    await state.updateAccount(0, account.copyWith(password: 'correct'));
    expect(await state.validateActiveAccount(force: true), isTrue);
    expect(state.activeAccount!.status, 'Active');
    expect(state.accounts, hasLength(1));
    expect(requests, 2);
  });

  test('late invalid response cannot revoke a corrected account', () async {
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    final oldRequest = Completer<HttpRequest>();
    var requests = 0;
    server.listen((request) async {
      requests++;
      if (request.uri.queryParameters['password'] == 'wrong') {
        oldRequest.complete(request);
        return;
      }
      request.response.write(jsonEncode({
        'user_info': {'auth': 1, 'status': 'Active'}
      }));
      await request.response.close();
    });
    addTearDown(() => server.close(force: true));
    final state = AppState();
    addTearDown(state.dispose);
    final account = Account(
        name: 'Prueba',
        baseUrl: 'http://127.0.0.1:${server.port}',
        username: 'user',
        password: 'wrong');
    await state.addAccount(account);
    final pending = state.validateActiveAccount(force: true);
    final request = await oldRequest.future;
    await state.updateAccount(0, account.copyWith(password: 'correct'));
    expect(await state.validateActiveAccount(force: true), isTrue);
    request.response.write(jsonEncode({
      'user_info': {'auth': 0, 'status': 'Disabled'}
    }));
    await request.response.close();
    await pending;
    expect(state.activeSessionAuthorized, isTrue);
    expect(state.activeSessionMessage, isNull);
    expect(state.activeAccount!.status, 'Active');
    expect(state.activeAccount!.password, 'correct');
    // A subsequent edit invalidates the previous successful validation TTL.
    await state.updateAccount(
        0, state.activeAccount!.copyWith(password: 'correct-again'));
    expect(await state.validateActiveAccount(), isTrue);
    expect(requests, 3);
  });
}
