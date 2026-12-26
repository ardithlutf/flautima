import 'package:flutter/material.dart';

import '../theme.dart';

/// Title + supporting copy shared by every onboarding step.
class StepHeading extends StatelessWidget {
  const StepHeading({super.key, required this.title, required this.subtitle});

  final String title;
  final String subtitle;

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          title,
          style: const TextStyle(fontSize: AppText.display, fontWeight: FontWeight.w800, letterSpacing: -0.3),
        ),
        const SizedBox(height: 8),
        Text(
          subtitle,
          style: const TextStyle(fontSize: AppText.strong, color: Palette.textSecondary, height: 1.5),
        ),
      ],
    );
  }
}
