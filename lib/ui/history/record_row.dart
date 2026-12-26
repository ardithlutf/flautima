import 'package:flutter/material.dart';

import '../../app.dart';
import '../../models/build_record.dart';
import '../../models/project_config.dart';
import '../../util/format.dart';
import '../theme.dart';
import '../widgets/pressable.dart';

IconData runKindIcon(String kind) => switch (kind) {
      RunKind.apk => Icons.android,
      RunKind.androidUpload => Icons.cloud_upload_outlined,
      RunKind.iosUpload => Icons.flight_takeoff,
      RunKind.firebaseUpload => Icons.local_fire_department_outlined,
      RunKind.scheduledJob => Icons.schedule,
      _ => Icons.build_outlined,
    };

/// One past run; clicking it opens its log.
class RecordRow extends StatelessWidget {
  const RecordRow({super.key, required this.record, required this.project, required this.status, this.relative = false, this.onDelete});

  final BuildRecord record;
  final ProjectConfig project;

  /// The status chip; the dashboard uses a smaller one.
  final Widget status;

  /// Says how long ago it ran, for lists without day headings.
  final bool relative;

  /// Adds a delete button.
  final VoidCallback? onDelete;

  @override
  Widget build(BuildContext context) {
    final controller = AppScope.of(context);
    final env = project.environmentById(record.environmentId);
    final started = record.startedAtLocal;
    final duration = record.duration;
    final error = record.meta['error'];
    return Row(
      children: [
        Expanded(
          child: Pressable(
            onTap: () => controller.openHistoryRecord(record),
            tooltip: 'Open the log',
            child: Padding(
              padding: const EdgeInsets.all(AppSpace.sm),
              child: Row(
                children: [
                  Icon(runKindIcon(record.kind), size: 18, color: Palette.textSecondary),
                  const SizedBox(width: AppSpace.md),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          record.title,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(fontSize: AppText.body, fontWeight: FontWeight.w600),
                        ),
                        Text(
                          [
                            if (env != null) env.label,
                            if (started != null)
                              relative ? relativeTime(started) : formatClock(started).substring(0, 5),
                            if (duration != null) formatDuration(duration),
                          ].join(' · '),
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(fontSize: AppText.small, color: Palette.textMuted),
                        ),
                        if (record.status == RunStatus.failed && error != null)
                          Text(
                            error,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(fontSize: AppText.small, color: Palette.danger),
                          ),
                      ],
                    ),
                  ),
                  const SizedBox(width: AppSpace.sm),
                  status,
                ],
              ),
            ),
          ),
        ),
        SizedBox(
          width: 40,
          child: record.artifacts.isEmpty
              ? null
              : IconAction(
                  icon: Icons.folder_open_outlined,
                  tooltip: 'Show ${record.artifacts.first.split('/').last} in Finder',
                  onTap: () => controller.revealPath(record.artifacts.first),
                ),
        ),
        if (onDelete != null)
          IconAction(icon: Icons.delete_outline, tooltip: 'Delete this log', onTap: onDelete),
      ],
    );
  }
}
