import 'package:flutter/material.dart';

import '../config/device_mode.dart';
import '../models/models.dart';
import '../state/app_state.dart';
import 'dashboard_screen.dart';
import 'home_screen.dart';
import 'live_tab.dart';

class ChannelsOnlyScreen extends StatelessWidget {
  final Account account;
  final AppState state;

  const ChannelsOnlyScreen({
    super.key,
    required this.account,
    required this.state,
  });

  Future<void> _exitMode(BuildContext context) async {
    final index = state.accounts.indexWhere(
      (candidate) => candidate.continueAccountKey == account.continueAccountKey,
    );
    if (index >= 0) {
      await state.updateAccount(index, account.copyWith(channelsOnly: false));
    }
    if (!context.mounted) return;
    final target = DeviceMode.isTv(context)
        ? const HomeScreen()
        : DashboardScreen(
            account:
                state.activeAccount ?? account.copyWith(channelsOnly: false),
            state: state,
          );
    Navigator.of(context).pushAndRemoveUntil(
      MaterialPageRoute(builder: (_) => target),
      (_) => false,
    );
  }

  @override
  Widget build(BuildContext context) {
    return LiveTab(
      account: account,
      state: state,
      simplified: true,
      onExitChannelsOnly: () => _exitMode(context),
    );
  }
}
