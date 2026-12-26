import 'package:flutter/material.dart';

import '../../app.dart';
import '../../models/build_record.dart';
import '../../models/project_config.dart';
import '../../util/format.dart';
import '../theme.dart';
import '../widgets/common.dart';

/// AUT-5: persisted build history with log replay and artifact reveal.
class HistoryPage extends StatelessWidget {
  const HistoryPage({super.key});

  @override
  Widget build(BuildContext context) {
    final controller = AppScope.of(context);
    final project = controller.activeProject;
    final records = project == null ? const <BuildRecord>[] : controller.state.historyFor(project.id);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(24, 22, 24, 14),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text('Build history', style: Theme.of(context).textTheme.titleLarge),
              const SizedBox(height: 4),
              Text(
                'Every build and upload run for ${project?.name ?? 'this project'} — newest first. Logs stay on disk under ~/Library/Logs/Flautima.',
                style: const TextStyle(fontSize: 12.5, color: Palette.textSecondary, height: 1.45),
              ),
            ],
          ),
        ),
        Expanded(
          child: records.isEmpty
              ? const EmptyHint(
                  icon: Icons.history,
                  title: 'No runs yet',
                  message:
                      'Builds, uploads and scheduled jobs you run will be listed here with their logs and artifacts.',
                )
              : ListView.separated(
                  padding: const EdgeInsets.fromLTRB(24, 2, 24, 28),
                  itemCount: records.length,
                  separatorBuilder: (_, _) => const SizedBox(height: 8),
                  itemBuilder: (context, index) => _RecordRow(
                    record: records[index],
                    project: project!,
                  ),
                ),
        ),
      ],
    );
  }
}

class _RecordRow extends StatelessWidget {
  const _RecordRow({required this.record, required this.project});

  final BuildRecord record;
  final ProjectConfig project;

  IconData get _icon {
    switch (record.kind) {
      case RunKind.apk:
        return Icons.android;
      case RunKind.androidUpload:
        return Icons.cloud_upload_outlined;
      case RunKind.iosUpload:
        return Icons.flight_takeoff;
      case RunKind.firebaseUpload:
        return Icons.local_fire_department_outlined;
      case RunKind.scheduledJob:
        return Icons.schedule;
      default:
        return Icons.build_outlined;
    }
  }

  @override
  Widget build(BuildContext context) {
    final controller = AppScope.of(context);
    final env = project.environmentById(record.environmentId);
    final started = record.startedAtLocal;
    final duration = record.duration;
    final parts = <String>[
      RunKind.label(record.kind),
      if (env != null) env.label,
      formatDateTime(started),
      if (duration != null) formatDuration(duration),
      if (record.exitCode != null && record.status != RunStatus.success) 'exit ${record.exitCode}',
    ];

    return SectionCard(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
      child: Row(
        children: [
          Container(
            width: 32,
            height: 32,
            decoration: BoxDecoration(
              color: Palette.surfaceHigh,
              borderRadius: BorderRadius.circular(9),
              border: Border.all(color: Palette.border),
            ),
            child: Icon(_icon, size: 17, color: Palette.textSecondary),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  record.title,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w600),
                ),
                const SizedBox(height: 2),
                Text(
                  parts.join(' · '),
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(fontSize: 11.5, color: Palette.textMuted),
                ),
              ],
            ),
          ),
          if (record.artifacts.isNotEmpty) ...[
            const SizedBox(width: 10),
            StatusChip(
              label: '${record.artifacts.length} artifact${record.artifacts.length == 1 ? '' : 's'}',
              color: Palette.success,
              icon: Icons.inventory_2_outlined,
              tooltip: record.artifacts.join('\n'),
            ),
          ],
          const SizedBox(width: 10),
          RunStatusChip(status: record.status),
          const SizedBox(width: 12),
          if (record.artifacts.isNotEmpty)
            OutlinedButton.icon(
              onPressed: () => controller.revealPath(record.artifacts.first),
              icon: const Icon(Icons.folder_open_outlined, size: 15),
              label: const Text('Reveal'),
            ),
          const SizedBox(width: 8),
          OutlinedButton.icon(
            onPressed: controller.isRunning ? null : () => controller.openHistoryRecord(record),
            icon: const Icon(Icons.article_outlined, size: 15),
            label: const Text('View log'),
          ),
        ],
      ),
    );
  }
}
