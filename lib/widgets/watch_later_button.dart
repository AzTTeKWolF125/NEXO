import 'package:flutter/material.dart';

import '../models/models.dart';
import '../state/app_state.dart';
import '../theme/app_theme.dart';
import 'common.dart';
import 'mobile_chrome.dart';

/// Only the membership control listens, not the poster/detail/player tree.
class WatchLaterButton extends StatefulWidget {
  const WatchLaterButton({
    super.key,
    required this.state,
    required this.account,
    required this.type,
    required this.id,
    required this.onPressed,
  });

  final AppState state;
  final Account account;
  final String type;
  final String id;
  final VoidCallback onPressed;

  @override
  State<WatchLaterButton> createState() => _WatchLaterButtonState();
}

class _WatchLaterButtonState extends State<WatchLaterButton> {
  final _focusNode = FocusNode(debugLabel: 'watch-later-membership');

  @override
  void dispose() {
    _focusNode.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
        listenable: widget.state,
        builder: (context, _) {
          final saved = widget.state
              .isInWatchLater(widget.account, widget.type, widget.id);
          return OutlinedButton.icon(
            focusNode: _focusNode,
            style: topNavigationButtonStyle(
                    foreground:
                        saved ? AppColors.accent : AppColors.textPrimary)
                .copyWith(
              animationDuration: MobileUi.isActive(context)
                  ? MobileUi.duration(context, 110)
                  : null,
              minimumSize: MobileUi.isActive(context)
                  ? const WidgetStatePropertyAll(Size(double.infinity, 54))
                  : null,
              side: MobileUi.isActive(context)
                  ? WidgetStateProperty.resolveWith((states) => BorderSide(
                        color: states.contains(WidgetState.focused)
                            ? Colors.white
                            : saved
                                ? AppColors.accent
                                : const Color(0xFF345066),
                        width: states.contains(WidgetState.focused) ? 2.5 : 1,
                      ))
                  : null,
              shape: MobileUi.isActive(context)
                  ? WidgetStatePropertyAll(RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(16)))
                  : null,
            ),
            onPressed: widget.onPressed,
            icon: Icon(saved
                ? Icons.bookmark_added_rounded
                : Icons.bookmark_add_outlined),
            label: Text(saved ? 'Quitar de Mi lista' : 'Agregar a Mi lista',
                maxLines: MobileUi.isActive(context) ? 2 : 1,
                overflow: TextOverflow.ellipsis),
          );
        },
      );
}
