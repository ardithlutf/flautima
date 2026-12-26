import 'package:flutter/material.dart';

import '../../app.dart';
import '../../core/app_controller.dart';
import '../../models/build_record.dart';
import '../../util/format.dart';
import '../theme.dart';
import '../widgets/common.dart';
import '../widgets/elapsed_text.dart';

/// What is building now, or how the last build of this project went.
class StatusStrip extends StatelessWidget {
  const StatusStrip({super.key});

  static const int _shown = 3;

  @override
  Widget build(BuildContext context) {
    final controller = AppScope.of(context);
    final project = controller.activeProject;
    if (project == null) return const SizedBox.shrink();
    final pending = controller.runs.where((run) => run.isPending).toList();
    if (pending.isNotEmpty) {
      return _frame(Palette.accent, [
        for (final run in pending.take(_shown)) _pending(controller, run, project.id),
        if (pending.length > _shown)
          Text(
            '+${pending.length - _shown} more in the log panel',
            style: const TextStyle(fontSize: AppText.small, color: Palette.textSecondary),
          ),
      ]);
    }
    final last = controller.state
        .historyFor(project.id)
        .where((record) => RunStatus.isTerminal(record.status))
        .firstOrNull;
    if (last == null) return const SizedBox.shrink();
    return _frame(runStatusColor(last.status), [_finished(controller, last)]);
  }

  Widget _frame(Color color, List<Widget> children) {
    return Semantics(
      container: true,
      liveRegion: true,
      child: Container(
        margin: const EdgeInsets.only(bottom: AppSpace.lg),
        padding: const EdgeInsets.symmetric(horizontal: AppSpace.lg, vertical: AppSpace.sm),
        decoration: BoxDecoration(
          color: color.withValues(alpha: 0.07),
          borderRadius: BorderRadius.circular(AppRadius.lg),
          border: Border.all(color: color.withValues(alpha: 0.35)),
        ),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: children),
      ),
    );
  }

  Widget _line(IconData icon, Color color, String title, Widget detail, List<Widget> actions) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: AppSpace.xs),
      child: Row(
        children: [
          Icon(icon, size: 20, color: color),
          const SizedBox(width: AppSpace.md),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  title,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(fontSize: AppText.body, fontWeight: FontWeight.w700),
                ),
                detail,
              ],
            ),
          ),
          for (final action in actions) ...[const SizedBox(width: AppSpace.sm), action],
        ],
      ),
    );
  }

  Widget _pending(AppController controller, ActiveRun run, String projectId) {
    const style = TextStyle(fontSize: AppText.small, color: Palette.textSecondary);
    final other = run.projectId != projectId && run.projectName.isNotEmpty;
    return _line(
      runStatusIcon(run.status),
      runStatusColor(run.status),
      other ? '${run.projectName} · ${run.title}' : run.title,
      run.isQueued
          ? const Text('Waiting for a free build slot', style: style)
          : ElapsedText(() => 'Running for ${formatDuration(run.duration)}', style: style),
      [
        OutlinedButton(
          onPressed: run.isCancelling ? null : () => controller.cancelRun(run),
          child: Text(run.isQueued ? 'Remove' : (run.isCancelling ? 'Cancelling…' : 'Cancel')),
        ),
        OutlinedButton(onPressed: () => controller.selectRun(run), child: const Text('View log')),
      ],
    );
  }

  Widget _finished(AppController controller, BuildRecord record) {
    final duration = record.duration;
    final error = record.meta['error'];
    final outcome = switch (record.status) {
      RunStatus.success => 'Succeeded',
      RunStatus.failed => 'Failed',
      RunStatus.cancelled => 'Cancelled',
      _ => record.status,
    };
    return _line(
      runStatusIcon(record.status),
      runStatusColor(record.status),
      record.title,
      Text(
        [
          '$outcome ${relativeTime(record.finishedAtLocal ?? record.startedAtLocal)}',
          if (duration != null) formatDuration(duration),
          if (record.status == RunStatus.failed && error != null) error,
        ].join(' · '),
        maxLines: 2,
        overflow: TextOverflow.ellipsis,
        style: const TextStyle(fontSize: AppText.small, color: Palette.textSecondary),
      ),
      [
        if (record.artifacts.isNotEmpty)
          OutlinedButton(
            onPressed: () => controller.revealPath(record.artifacts.first),
            child: const Text('Show in Finder'),
          ),
        OutlinedButton(
          onPressed: () => controller.openHistoryRecord(record),
          child: const Text('View log'),
        ),
      ],
    );
  }
}
