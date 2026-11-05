import 'package:nexo_player/shared/widgets/feature_placeholder.dart';
import 'package:flutter/material.dart';

class VodScreen extends StatelessWidget {
  const VodScreen({super.key});

  @override
  Widget build(BuildContext context) {
    return const Padding(
      padding: EdgeInsets.all(20),
      child: FeaturePlaceholder(
        title: 'VOD',
        description: 'Poster-driven movie catalog and details.',
        highlights: [
          'Movie categories',
          'Details and artwork',
          'Resume state',
        ],
      ),
    );
  }
}
