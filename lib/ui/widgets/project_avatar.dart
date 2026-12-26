import 'package:flutter/material.dart';

import '../../app.dart';
import '../../models/project_config.dart';

/// The project's own launcher icon, or [fallback] while it has none.
class ProjectAvatar extends StatelessWidget {
  const ProjectAvatar({
    super.key,
    required this.project,
    required this.size,
    required this.radius,
    required this.fallback,
  });

  final ProjectConfig project;
  final double size;
  final double radius;
  final Widget fallback;

  @override
  Widget build(BuildContext context) {
    final bytes = AppScope.of(context).projectIcon(project);
    if (bytes == null) return fallback;
    return ClipRRect(
      borderRadius: BorderRadius.circular(radius),
      // Decorative: the project name is always written next to it.
      child: Image.memory(
        bytes,
        width: size,
        height: size,
        cacheWidth: (size * MediaQuery.devicePixelRatioOf(context)).round(),
        filterQuality: FilterQuality.medium,
        gaplessPlayback: true,
        excludeFromSemantics: true,
        errorBuilder: (_, _, _) => fallback,
      ),
    );
  }
}
