import 'package:nexo_player/state/app_state.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('refresh state notifications work without a scheduler binding', () {
    final state = AppState();
    var notifications = 0;
    state.addListener(() => ++notifications);
    state.beginContentRefresh(
        scope: 'live',
        accountKey: 'account',
        manual: false,
        message: 'loading');
    state.updateContentRefresh(
        scope: 'live', accountKey: 'account', message: 'loaded');
    state.endContentRefresh(scope: 'live', accountKey: 'account');
    expect(notifications, 3);
    state.dispose();
  });
}
