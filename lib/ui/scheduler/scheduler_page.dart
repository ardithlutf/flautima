import 'dart:io';

import 'package:flutter/material.dart';

import '../../app.dart';
import '../../models/models.dart';
import '../../models/project_config.dart';
import '../../models/scheduled_job.dart';
import '../../util/format.dart';
import '../theme.dart';
import '../widgets/common.dart';
import '../widgets/dialogs.dart';
import '../widgets/notice.dart';
import '../widgets/page_scaffold.dart';
import '../widgets/pressable.dart';
import 'job_dialog.dart';

/// AUT-4: manage launchd-backed scheduled APK builds, soonest first.
class SchedulerPage extends StatelessWidget {
  const SchedulerPage({super.key});

  Future<void> _edit(BuildContext context, ScheduledJob job) async {
    final controller = AppScope.read(context);
    final result = await showJobDialog(context, existing: job);
    if (result == null) return;
    final error = await controller.updateJob(result.applyTo(job));
    if (!context.mounted) return;
    showNotice(
      context,
      error == null ? 'Scheduled job updated.' : 'Saved, but macOS could not schedule it: $error',
      error: error != null,
    );
  }

  Future<void> _delete(BuildContext context, ScheduledJob job) async {
    final controller = AppScope.read(context);
    final ok = await confirmAction(
      context,
      title: 'Delete scheduled job?',
      message: 'It stops running, and a run in progress is ended. Build history is kept.',
      confirmLabel: 'Delete job',
      danger: true,
    );
    if (!ok || !context.mounted) return;
    final messenger = ScaffoldMessenger.of(context);
    await controller.deleteJob(job);
    showNoticeOn(messenger, 'Scheduled job deleted.', onUndo: () async {
      final error = await controller.restoreJob(job);
      if (error != null) {
        showNoticeOn(messenger, 'Restored, but macOS could not schedule it: $error', error: true);
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    final controller = AppScope.of(context);
    final project = controller.activeProject;
    final now = DateTime.now();
    final jobs = <(ScheduledJob, DateTime?)>[
      if (project != null)
        for (final job in controller.state.jobsFor(project.id))
          (job, job.enabled ? job.nextRunAfter(now) : null),
    ]..sort((a, b) {
        if (a.$2 == null || b.$2 == null) return (a.$2 == null ? 1 : 0) - (b.$2 == null ? 1 : 0);
        return a.$2!.compareTo(b.$2!);
      });

    return PageScaffold(
      title: 'Scheduler',
      subtitle: 'APK builds that run on time, even when Flautima is closed',
      actions: [
        IconAction(
          icon: Icons.refresh,
          tooltip: 'Refresh status',
          onTap: controller.refreshLaunchdStatus,
        ),
        if (jobs.isNotEmpty)
          FilledButton.icon(
            onPressed: () => createJobWithDialog(context),
            icon: const Icon(Icons.add_alarm, size: 16),
            label: const Text('New job'),
          ),
      ],
      child: project == null
          ? const EmptyHint(
              icon: Icons.schedule,
              title: 'No project selected',
              message: 'Add a Flutter project first to schedule builds.',
            )
          : jobs.isEmpty
              ? EmptyHint(
                  icon: Icons.schedule,
                  title: 'No scheduled jobs yet',
                  message: 'Create a job to build an APK automatically — daily, weekly or as a one-off.',
                  action: FilledButton.icon(
                    onPressed: () => createJobWithDialog(context),
                    icon: const Icon(Icons.add_alarm, size: 16),
                    label: const Text('Schedule APK build'),
                  ),
                )
              : ListView.separated(
                  padding: const EdgeInsets.fromLTRB(AppSpace.xl, 0, AppSpace.xl, AppSpace.xl),
                  itemCount: jobs.length,
                  separatorBuilder: (_, _) => const SizedBox(height: AppSpace.md),
                  itemBuilder: (context, index) {
                    final (job, next) = jobs[index];
                    return _JobCard(
                      key: ValueKey(job.id),
                      job: job,
                      next: next,
                      project: project,
                      onEdit: () => _edit(context, job),
                      onDelete: () => _delete(context, job),
                    );
                  },
                ),
    );
  }
}

class _JobCard extends StatefulWidget {
  const _JobCard({
    super.key,
    required this.job,
    required this.next,
    required this.project,
    required this.onEdit,
    required this.onDelete,
  });

  final ScheduledJob job;
  final DateTime? next;
  final ProjectConfig project;
  final VoidCallback onEdit;
  final VoidCallback onDelete;

  @override
  State<_JobCard> createState() => _JobCardState();
}

class _JobCardState extends State<_JobCard> {
  bool _details = false;

  /// Whether macOS will really run the job.
  Widget _stateChip(bool? loaded, String? error) {
    if (error != null) {
      return StatusChip(
        label: 'Not scheduled',
        color: Palette.danger,
        icon: Icons.error_outline,
        tooltip: error,
      );
    }
    if (!widget.job.enabled) {
      return const StatusChip(label: 'Paused', color: Palette.textMuted, icon: Icons.pause_circle_outline);
    }
    return switch (loaded) {
      true => const StatusChip(label: 'Active', color: Palette.success, icon: Icons.check_circle_outline),
      false => const StatusChip(
          label: 'Not scheduled',
          color: Palette.warning,
          icon: Icons.report_problem_outlined,
          tooltip: 'macOS does not know this job. Switch it off and on to schedule it again.',
        ),
      null => const StatusChip(label: 'Checking…', color: Palette.textMuted, icon: Icons.hourglass_empty),
    };
  }

  (String, Color) _lastRun() {
    final job = widget.job;
    final when = relativeTime(parseIso(job.lastRunAt));
    return switch (job.lastStatus) {
      JobStatus.never => ('Never run', Palette.textMuted),
      JobStatus.success => ('Last run succeeded $when', Palette.success),
      JobStatus.failed => ('Last run failed $when', Palette.danger),
      JobStatus.cancelled => ('Last run cancelled $when', Palette.warning),
      JobStatus.missed => ('Missed its time', Palette.warning),
      JobStatus.running => ('Running now', Palette.accent),
      _ => (job.lastStatus, Palette.textSecondary),
    };
  }

  Widget _fact(String label, String value) => Padding(
        padding: const EdgeInsets.only(top: AppSpace.xs),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            SizedBox(
              width: 130,
              child: Text(label, style: const TextStyle(fontSize: AppText.small, color: Palette.textMuted)),
            ),
            Expanded(child: SelectableText(value, style: const TextStyle(fontSize: AppText.small))),
          ],
        ),
      );

  @override
  Widget build(BuildContext context) {
    final controller = AppScope.of(context);
    final job = widget.job;
    final next = widget.next;
    final envLabel = widget.project.environmentById(job.environmentId)?.label ?? job.environmentId;
    final error = controller.jobErrors[job.id];
    final pending = controller.isJobPending(job.id);
    final (lastRun, lastColor) = _lastRun();
    final durationMs = job.lastDurationMs;

    return SectionCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      next == null
                          ? (job.enabled ? 'No upcoming run' : job.describeSchedule())
                          : 'Next run ${relativeTime(next)}',
                      style: Theme.of(context).textTheme.titleMedium,
                    ),
                    Text(
                      [
                        if (next != null) formatDateTime(next),
                        if (next != null || job.enabled) job.describeSchedule(),
                        envLabel,
                      ].join(' · '),
                      style: const TextStyle(fontSize: AppText.body, color: Palette.textSecondary),
                    ),
                    Text(lastRun, style: TextStyle(fontSize: AppText.small, color: lastColor)),
                  ],
                ),
              ),
              _stateChip(controller.jobLoaded[job.id], error),
              const SizedBox(width: AppSpace.sm),
              Semantics(
                label: 'Run on schedule',
                child: Switch(
                  value: job.enabled,
                  onChanged: (value) async {
                    final message = await controller.setJobEnabled(job, value);
                    if (message != null && context.mounted) {
                      showNotice(context, 'macOS could not change the schedule: $message', error: true);
                    }
                  },
                ),
              ),
            ],
          ),
          if (error != null) ...[
            const SizedBox(height: AppSpace.sm),
            ErrorCard(headline: 'macOS could not schedule this job', suggestion: error),
          ],
          const SizedBox(height: AppSpace.md),
          Row(
            children: [
              OutlinedButton.icon(
                onPressed: pending ? null : () => controller.runJobNow(job),
                icon: const Icon(Icons.play_arrow_rounded, size: 16),
                label: Text(pending ? 'Running…' : 'Run now'),
              ),
              const SizedBox(width: AppSpace.sm),
              OutlinedButton.icon(
                onPressed: widget.onEdit,
                icon: const Icon(Icons.edit_outlined, size: 16),
                label: const Text('Edit'),
              ),
              // The log may have been deleted from History.
              if (job.lastLogPath != null && File(job.lastLogPath!).existsSync()) ...[
                const SizedBox(width: AppSpace.sm),
                OutlinedButton.icon(
                  onPressed: () => controller.openLogFile(
                    job.lastLogPath!,
                    title: 'Scheduled build log · $envLabel',
                  ),
                  icon: const Icon(Icons.article_outlined, size: 16),
                  label: const Text('Last log'),
                ),
              ],
              const Spacer(),
              TextButton(
                style: TextButton.styleFrom(foregroundColor: Palette.textSecondary),
                onPressed: () => setState(() => _details = !_details),
                child: Text(_details ? 'Hide details' : 'Details'),
              ),
              IconAction(
                icon: Icons.delete_outline,
                tooltip: 'Delete job',
                color: Palette.danger,
                onTap: pending ? null : widget.onDelete,
              ),
            ],
          ),
          if (_details) ...[
            const SizedBox(height: AppSpace.sm),
            const Divider(),
            const SizedBox(height: AppSpace.xs),
            _fact('Build', 'APK · ${job.buildOptions.summary}'),
            if (durationMs != null)
              _fact('Last duration', formatDuration(Duration(milliseconds: durationMs))),
            _fact('launchd agent', job.launchAgentLabel),
          ],
        ],
      ),
    );
  }
}
