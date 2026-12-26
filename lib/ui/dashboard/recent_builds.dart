import 'package:flutter/material.dart';

import '../../app.dart';
import '../../models/scheduled_job.dart';
import '../../util/format.dart';
import '../history/record_row.dart';
import '../scheduler/job_dialog.dart';
import '../shell_nav.dart';
import '../theme.dart';
import '../widgets/common.dart';

class _SmallCard extends StatelessWidget {
  const _SmallCard({required this.title, required this.action, required this.children});

  final String title;
  final Widget action;
  final List<Widget> children;

  @override
  Widget build(BuildContext context) {
    return SectionCard(
      padding: const EdgeInsets.fromLTRB(AppSpace.md, AppSpace.sm, AppSpace.md, AppSpace.md),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              const SizedBox(width: AppSpace.sm),
              Expanded(child: Text(title, style: Theme.of(context).textTheme.titleSmall)),
              action,
            ],
          ),
          ...children,
        ],
      ),
    );
  }
}

const TextStyle _muted = TextStyle(fontSize: AppText.small, color: Palette.textMuted, height: 1.4);

/// The last few runs of the project.
class RecentBuilds extends StatelessWidget {
  const RecentBuilds({super.key});

  @override
  Widget build(BuildContext context) {
    final controller = AppScope.of(context);
    final project = controller.activeProject;
    if (project == null) return const SizedBox.shrink();
    final records = controller.state.historyFor(project.id).take(3).toList();
    return _SmallCard(
      title: 'Recent builds',
      action: TextButton(
        onPressed: () => ShellNav.maybeOf(context)?.open(ShellPage.history),
        child: const Text('See all'),
      ),
      children: [
        if (records.isEmpty)
          const Padding(
            padding: EdgeInsets.all(AppSpace.sm),
            child: Text('Builds you run appear here with their logs and files.', style: _muted),
          ),
        for (final record in records)
          RecordRow(
            record: record,
            project: project,
            relative: true,
            status: Icon(
              runStatusIcon(record.status),
              size: 16,
              color: runStatusColor(record.status),
              semanticLabel: record.status,
            ),
          ),
      ],
    );
  }
}

/// AUT-4: the next scheduled build.
class ScheduledSummary extends StatelessWidget {
  const ScheduledSummary({super.key});

  @override
  Widget build(BuildContext context) {
    final controller = AppScope.of(context);
    final project = controller.activeProject;
    if (project == null) return const SizedBox.shrink();
    final now = DateTime.now();
    final upcoming = <(DateTime, ScheduledJob)>[
      for (final job in controller.state.jobsFor(project.id))
        if (job.enabled)
          if (job.nextRunAfter(now) case final next?) (next, job),
    ]..sort((a, b) => a.$1.compareTo(b.$1));
    return _SmallCard(
      title: 'Scheduled',
      action: TextButton(
        onPressed: () => ShellNav.maybeOf(context)?.open(ShellPage.scheduler),
        child: const Text('Manage'),
      ),
      children: [
        Padding(
          padding: const EdgeInsets.all(AppSpace.sm),
          child: upcoming.isEmpty
              ? const Text(
                  'Nothing scheduled. Scheduled builds run even when Flautima is closed.',
                  style: _muted,
                )
              : Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'Next build ${relativeTime(upcoming.first.$1)}',
                      style: const TextStyle(fontSize: AppText.title, fontWeight: FontWeight.w700),
                    ),
                    Text(
                      [
                        formatDateTime(upcoming.first.$1),
                        project.environmentById(upcoming.first.$2.environmentId)?.label ??
                            upcoming.first.$2.environmentId,
                        if (upcoming.length > 1) '${upcoming.length} active',
                      ].join(' · '),
                      style: _muted,
                    ),
                  ],
                ),
        ),
        const SizedBox(height: AppSpace.xs),
        Align(
          alignment: Alignment.centerLeft,
          child: Padding(
            padding: const EdgeInsets.only(left: AppSpace.sm),
            child: OutlinedButton.icon(
              onPressed: () => createJobWithDialog(context),
              icon: const Icon(Icons.add_alarm, size: 16),
              label: const Text('Schedule APK build'),
            ),
          ),
        ),
      ],
    );
  }
}
