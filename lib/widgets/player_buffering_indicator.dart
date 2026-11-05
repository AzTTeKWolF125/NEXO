import 'package:flutter/material.dart';

/// Hybrid-composed Android video must not redraw a full-screen overlay at
/// 60 fps just to animate a spinner on a resource-constrained TV.
class PlayerBufferingIndicator extends StatelessWidget {
  final bool reducedMotion;

  const PlayerBufferingIndicator({super.key, required this.reducedMotion});

  @override
  Widget build(BuildContext context) {
    return Semantics(
      label: 'Cargando video',
      liveRegion: true,
      child: ExcludeSemantics(
        child: reducedMotion
            ? const Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(Icons.hourglass_empty_rounded,
                      color: Colors.white, size: 36),
                  SizedBox(height: 8),
                  Text('Cargando…', style: TextStyle(color: Colors.white)),
                ],
              )
            : const SizedBox(
                width: 48,
                height: 48,
                child: CircularProgressIndicator(
                  color: Colors.white,
                  strokeWidth: 3,
                ),
              ),
      ),
    );
  }
}
