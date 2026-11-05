import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

import '../services/play_update_service.dart';
import 'tv_controls.dart';

class PlayUpdateButton extends StatefulWidget {
  const PlayUpdateButton({super.key});
  @override
  State<PlayUpdateButton> createState() => _PlayUpdateButtonState();
}

class _PlayUpdateButtonState extends State<PlayUpdateButton> {
  bool _checking = false;
  Future<void> _check() async {
    if (_checking) return;
    setState(() => _checking = true);
    try {
      final status = await PlayUpdateService.check();
      if (!mounted) return;
      if (!status.installedFromPlay) {
        _message('Esta versión se instaló mediante APK.');
        return;
      }
      if (!status.supported) {
        // Play Core does not support TVs. Open the exact app listing so the
        // store can resolve account eligibility, rollout and device variants.
        if (!await PlayUpdateService.openPlayStore()) {
          _message('No se pudo abrir Google Play.');
        }
      } else if (status.available) {
        final started = await PlayUpdateService.startImmediateUpdate();
        if (!started && !await PlayUpdateService.openPlayStore()) {
          _message('No se pudo abrir Google Play.');
        }
      } else {
        if (!mounted) return;
        ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
          content: Text(
              'Google Play no reporta una actualización disponible para este dispositivo.'),
          action: SnackBarAction(
              label: 'Abrir Play', onPressed: PlayUpdateService.openPlayStore),
        ));
      }
    } on Exception {
      // A failed check must not be reported as "up to date".
      _message('No se pudo consultar Google Play. Intenta nuevamente.');
    } finally {
      if (mounted) setState(() => _checking = false);
    }
  }

  void _message(String text) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(text)));
  }

  @override
  Widget build(BuildContext context) =>
      kIsWeb || defaultTargetPlatform != TargetPlatform.android
          ? const SizedBox.shrink()
          : TvFocusButton(
              icon: Icons.system_update_rounded,
              label: _checking
                  ? 'Consultando Google Play…'
                  : 'Buscar actualización',
              onPressed: _check,
              height: 50,
            );
}
