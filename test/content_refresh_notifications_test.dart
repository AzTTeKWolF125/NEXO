import 'package:nexo_player/models/models.dart';
import 'package:nexo_player/state/app_state.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _RefreshOnMount extends StatefulWidget {
  const _RefreshOnMount(this.onMount);
  final VoidCallback onMount;
  @override
  State<_RefreshOnMount> createState() => _RefreshOnMountState();
}

class _RefreshOnMountState extends State<_RefreshOnMount> {
  @override
  void initState() {
    super.initState();
    widget.onMount();
  }

  @override
  Widget build(BuildContext context) => const SizedBox();
}

void main() {
  testWidgets('refresh from child initState updates Provider after the frame',
      (tester) async {
    SharedPreferences.setMockInitialValues({});
    final state = AppState();
    const account = Account(
        name: 'Test',
        baseUrl: 'https://example.invalid',
        username: 'u',
        password: 'p');
    await tester.runAsync(() => state.addAccount(account));
    var notifications = 0;
    var synchronousDataWasVisible = false;
    state.addListener(() => ++notifications);
    await tester.pumpWidget(ChangeNotifierProvider.value(
      value: state,
      child: MaterialApp(
          home: Column(children: [
        Consumer<AppState>(
            builder: (_, state, __) =>
                Text(state.contentRefreshMessageFor('live') ?? 'idle')),
        _RefreshOnMount(() {
          state.beginContentRefresh(
              scope: 'live',
              accountKey: account.accountKey,
              manual: false,
              message: 'loading');
          state.updateContentRefresh(
              scope: 'live',
              accountKey: account.accountKey,
              message: 'catalog ready');
          synchronousDataWasVisible = state.isRefreshingContentScope('live') &&
              state.contentRefreshMessageFor('live') == 'catalog ready';
        }),
      ])),
    ));
    await tester.pump();
    expect(tester.takeException(), isNull);
    expect(synchronousDataWasVisible, isTrue);
    expect(notifications, 1,
        reason: 'Begin/update must coalesce within a frame');
    expect(find.text('catalog ready'), findsOneWidget);
    state.endContentRefresh(scope: 'live', accountKey: account.accountKey);
    expect(notifications, 2, reason: 'Idle-phase updates remain synchronous');
    await tester.pumpWidget(const SizedBox());
    state.dispose();
  });

  testWidgets('pending refresh notification is harmless after dispose',
      (tester) async {
    final state = AppState();
    var notifications = 0;
    state.addListener(() => ++notifications);
    await tester.pumpWidget(ChangeNotifierProvider.value(
      value: state,
      child: MaterialApp(
          home: Column(children: [
        Consumer<AppState>(
            builder: (_, __, ___) => const Text('provider alive')),
        _RefreshOnMount(() {
          state.beginContentRefresh(
              scope: 'live',
              accountKey: 'account',
              manual: false,
              message: 'loading');
          state.dispose();
        }),
      ])),
    ));
    await tester.pump();
    expect(notifications, 0);
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox());
  });
}
