import 'package:nexo_player/shared/widgets/feature_placeholder.dart';
import 'package:flutter/material.dart';

class SeriesScreen extends StatelessWidget {
  const SeriesScreen({super.key});

  @override
  Widget build(BuildContext context) {
    return const Padding(
      padding: EdgeInsets.all(20),
      child: FeaturePlaceholder(
        title: 'Series',
        description: 'Browse series, seasons and episodes.',
        highlights: [
          'Series categories',
          'Season expansion',
          'Episode resume',
        ],
      ),
    );
  }
}
