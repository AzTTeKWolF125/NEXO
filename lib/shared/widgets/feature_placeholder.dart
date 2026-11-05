import 'package:flutter/material.dart';

class FeaturePlaceholder extends StatelessWidget {
  const FeaturePlaceholder({
    super.key,
    required this.title,
    required this.description,
    required this.highlights,
    this.trailing,
  });

  final String title;
  final String description;
  final List<String> highlights;
  final Widget? trailing;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    // In production builds we avoid showing development/placeholder
    // descriptions and implementation notes. Keep the visual structure
    // (card + title + optional trailing) but hide developer messages.
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(24),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        title,
                        style: theme.textTheme.headlineSmall?.copyWith(
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                      const SizedBox(height: 6),
                      // Intentionally omit description/highlights to remove
                      // development notes from the visible UI.
                    ],
                  ),
                ),
                if (trailing != null) ...[
                  const SizedBox(width: 20),
                  trailing!,
                ],
              ],
            ),
            const SizedBox(height: 8),
          ],
        ),
      ),
    );
  }
}
