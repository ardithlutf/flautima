import 'package:flutter/material.dart';

import '../../app.dart';
import '../../models/models.dart';
import '../../models/project_config.dart';
import '../../models/scheduled_job.dart';
import '../../util/format.dart';
import '../theme.dart';
import '../widgets/common.dart';
import '../widgets/dialogs.dart';
import 'job_dialog.dart';

/// AUT-4: manage launchd-backed scheduled APK builds.
class SchedulerPage extends StatelessWidget {
  const SchedulerPage({super.key});

  void _snack(BuildContext context, String message) {
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(message)));
  }

  Future<void> _create(BuildContext context) async {
    final controller = AppScope.read(context);
    final result = await showJobDialog(context);
    if (result == null) return;
    final error = await controller.createJob(
      environmentId: result.environmentId,
      scheduleType: result.scheduleType,
      spec: result.spec,
      buildOptions: result.buildOptions,
      enabled: result.enabled,
    );
    if (!context.mounted) return;
    _snack(context, error == null ? 'Scheduled job created.' : 'launchd error: $error');
  }

  Future<void> _edit(BuildContext context, ScheduledJob job) async {
    final controller = AppScope.read(context);
    final result = await showJobDialog(context, existing: job);
    if (result == null) return;
    final error = await controller.updateJob(result.applyTo(job));
    if (!context.mounted) return;
    _snack(context, error == null ? 'Scheduled job updated.' : 'launchd error: $error');
  }

  Future<void> _delete(BuildContext context, ScheduledJob job) async {
    final controller = AppScope.read(context);
    final ok = await confirmAction(
      context,
      title: 'Delete scheduled job?',
      message:
          'The launchd agent ${job.launchAgentLabel} is unloaded and its plist removed. Build history is kept.',
      confirmLabel: 'Delete job',
      danger: true,
    );
    if (!ok) return;
    await controller.deleteJob(job);
  }

  @override
  Widget build(BuildContext context) {
    final controller = AppScope.of(context);
    final project = controller.activeProject;
    final jobs = project == null ? const <ScheduledJob>[] : controller.state.jobsFor(project.id);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(24, 22, 24, 14),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text('Scheduler', style: Theme.of(context).textTheme.titleLarge),
                    const SizedBox(height: 4),
                    const Text(
                      'Scheduled APK builds are backed by per-job launchd agents, so they run headless even when Flautima is closed. Each run appends to the job log and posts a macOS notification.',
                      style: TextStyle(fontSize: 12.5, color: Palette.textSecondary, height: 1.45),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 16),
              OutlinedButton.icon(
                onPressed: controller.refreshLaunchdStatus,
                icon: const Icon(Icons.sync, size: 15),
                label: const Text('Refresh status'),
              ),
              const SizedBox(width: 8),
              FilledButton.icon(
                onPressed: project == null ? null : () => _create(context),
                icon: const Icon(Icons.add_alarm, size: 16),
                label: const Text('New job'),
              ),
            ],
          ),
        ),
        Expanded(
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
                      message:
                          'Create a job to build an APK automatically — daily, weekly or as a one-off.',
                      action: FilledButton.icon(
                        onPressed: () => _create(context),
                        icon: const Icon(Icons.add_alarm, size: 16),
                        label: const Text('Schedule APK build'),
                      ),
                    )
                  : ListView.separated(
                      padding: const EdgeInsets.fromLTRB(24, 2, 24, 28),
                      itemCount: jobs.length,
                      separatorBuilder: (_, _) => const SizedBox(height: 12),
                      itemBuilder: (context, index) => _JobCard(
                        job: jobs[index],
                        project: project,
                        onEdit: () => _edit(context, jobs[index]),
                        onDelete: () => _delete(context, jobs[index]),
                      ),
                    ),
        ),
      ],
    );
  }
}

class _JobCard extends StatelessWidget {
  const _JobCard({
    required this.job,
    required this.project,
    required this.onEdit,
    required this.onDelete,
  });

  final ScheduledJob job;
  final ProjectConfig project;
  final VoidCallback onEdit;
  final VoidCallback onDelete;

  Widget _jobStatusChip(String status) {
    switch (status) {
      case JobStatus.success:
        return const StatusChip(label: 'Last run OK', color: Palette.success, icon: Icons.check_circle_outline);
      case JobStatus.failed:
        return const StatusChip(label: 'Last run failed', color: Palette.danger, icon: Icons.error_outline);
      case JobStatus.cancelled:
        return const StatusChip(label: 'Cancelled', color: Palette.warning, icon: Icons.block);
      case JobStatus.missed:
        return const StatusChip(label: 'Missed', color: Palette.warning, icon: Icons.schedule);
      case JobStatus.never:
        return const StatusChip(label: 'Never run', color: Palette.textMuted, icon: Icons.hourglass_empty);
      default:
        return StatusChip(label: status, color: Palette.textSecondary);
    }
  }

  Widget _launchdChip(bool? loaded, String? error) {
    if (error != null) {
      return StatusChip(label: 'launchd error', color: Palette.danger, icon: Icons.error_outline, tooltip: error);
    }
    if (loaded == true) {
      return const StatusChip(label: 'launchd loaded', color: Palette.success, icon: Icons.verified_outlined);
    }
    if (loaded == false) {
      return const StatusChip(
        label: 'launchd not loaded',
        color: Palette.warning,
        icon: Icons.report_problem_outlined,
        tooltip: 'The agent is not registered with launchd — toggle the switch or edit the job to reload it.',
      );
    }
    return const StatusChip(label: 'launchd ?', color: Palette.textMuted, icon: Icons.help_outline);
  }

  Widget _meta(IconData icon, String text, {Color color = Palette.textSecondary}) {
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Icon(icon, size: 14, color: color),
        const SizedBox(width: 6),
        Text(text, style: TextStyle(fontSize: 12, color: color)),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final controller = AppScope.of(context);
    final env = project.environmentById(job.environmentId);
    final next = job.nextRunAfter(DateTime.now());
    final loaded = controller.jobLoaded[job.id];
    final error = controller.jobErrors[job.id];
    final lastRun = parseIso(job.lastRunAt);
    final durationMs = job.lastDurationMs;

    return SectionCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Container(
                width: 34,
                height: 34,
                decoration: BoxDecoration(
                  color: Palette.accent.withValues(alpha: 0.12),
                  borderRadius: BorderRadius.circular(9),
                ),
                child: const Icon(Icons.android, size: 18, color: Palette.accent),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'APK build · ${env?.label ?? job.environmentId}',
                      style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w700),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      '${job.describeSchedule()} · ${job.buildOptions.summary}',
                      style: const TextStyle(fontSize: 12, color: Palette.textSecondary),
                    ),
                  ],
                ),
              ),
              _jobStatusChip(job.lastStatus),
              const SizedBox(width: 8),
              _launchdChip(loaded, error),
              const SizedBox(width: 4),
              Switch(
                value: job.enabled,
                onChanged: (value) async {
                  final message = await controller.setJobEnabled(job, value);
                  if (message != null && context.mounted) {
                    ScaffoldMessenger.of(context).showSnackBar(
                      SnackBar(content: Text('launchd error: $message')),
                    );
                  }
                },
              ),
            ],
          ),
          const SizedBox(height: 12),
          Wrap(
            spacing: 18,
            runSpacing: 8,
            children: [
              _meta(
                Icons.event_available_outlined,
                next != null ? 'Next run ${formatDateTime(next)}' : 'No upcoming run',
              ),
              _meta(
                Icons.history,
                lastRun == null
                    ? 'Never executed'
                    : 'Last run ${relativeTime(lastRun)} · ${job.lastStatus}'
                        '${durationMs != null ? ' · ${formatDuration(Duration(milliseconds: durationMs))}' : ''}',
              ),
              if (error != null)
                _meta(Icons.error_outline, 'launchd: $error', color: Palette.danger),
            ],
          ),
          const SizedBox(height: 12),
          Row(
            children: [
              FilledButton.icon(
                onPressed: controller.isJobPending(job.id) ? null : () => controller.runJobNow(job),
                icon: const Icon(Icons.play_arrow_rounded, size: 16),
                label: const Text('Run now'),
              ),
              const SizedBox(width: 8),
              OutlinedButton.icon(
                onPressed: onEdit,
                icon: const Icon(Icons.edit_outlined, size: 15),
                label: const Text('Edit'),
              ),
              if (job.lastLogPath != null) ...[
                const SizedBox(width: 8),
                OutlinedButton.icon(
                  onPressed: () => controller.openLogFile(
                    job.lastLogPath!,
                    title: 'Scheduled build log · ${env?.label ?? job.environmentId}',
                  ),
                  icon: const Icon(Icons.article_outlined, size: 15),
                  label: const Text('View last log'),
                ),
              ],
              const Spacer(),
              Flexible(
                child: Text(
                  job.launchAgentLabel,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    fontSize: 11,
                    color: Palette.textMuted,
                    fontFamily: Palette.monoFamily,
                  ),
                ),
              ),
              const SizedBox(width: 10),
              OutlinedButton.icon(
                onPressed: onDelete,
                icon: const Icon(Icons.delete_outline, size: 15),
                label: const Text('Delete'),
              ),
            ],
          ),
        ],
      ),
    );
  }
}
