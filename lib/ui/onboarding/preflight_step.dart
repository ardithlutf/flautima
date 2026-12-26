import 'package:flutter/material.dart';

import '../../app.dart';
import '../../models/preflight.dart';
import '../theme.dart';
import '../widgets/common.dart';
import 'step_heading.dart';

/// ONB-6: non-destructive connection test checklist.
class PreflightStep extends StatefulWidget {
  const PreflightStep({super.key, this.onDone});

  final VoidCallback? onDone;

  @override
  State<PreflightStep> createState() => _PreflightStepState();
}

class _PreflightStepState extends State<PreflightStep> {
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      final controller = AppScope.read(context);
      final project = controller.activeProject;
      if (project != null) controller.runPreflight(project);
    });
  }

  Widget _statusIcon(String status) {
    switch (status) {
      case PreflightStatus.pass:
        return const Icon(Icons.check_circle, size: 18, color: Palette.success);
      case PreflightStatus.warn:
        return const Icon(Icons.warning_amber_rounded, size: 18, color: Palette.warning);
      case PreflightStatus.fail:
        return const Icon(Icons.cancel, size: 18, color: Palette.danger);
      case PreflightStatus.running:
        return const SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2));
      default:
        return const Icon(Icons.radio_button_unchecked, size: 18, color: Palette.textMuted);
    }
  }

  Color _statusColor(String status) {
    switch (status) {
      case PreflightStatus.pass:
        return Palette.success;
      case PreflightStatus.warn:
        return Palette.warning;
      case PreflightStatus.fail:
        return Palette.danger;
      default:
        return Palette.textMuted;
    }
  }

  String _statusLabel(String status) {
    switch (status) {
      case PreflightStatus.pass:
        return 'PASS';
      case PreflightStatus.warn:
        return 'WARN';
      case PreflightStatus.fail:
        return 'FAIL';
      case PreflightStatus.running:
        return 'RUNNING';
      default:
        return 'PENDING';
    }
  }

  @override
  Widget build(BuildContext context) {
    final controller = AppScope.of(context);
    final project = controller.activeProject;
    final checks = controller.preflightChecks;
    final running = checks.any((check) => check.status == PreflightStatus.running);
    final passCount = checks.where((check) => check.status == PreflightStatus.pass).length;
    final warnCount = checks.where((check) => check.status == PreflightStatus.warn).length;
    final failCount = checks.where((check) => check.status == PreflightStatus.fail).length;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const StepHeading(
          title: 'Connection test',
          subtitle:
              'Flautima checks your local toolchain, git remote and stored credentials. Nothing is modified and nothing is uploaded.',
        ),
        const SizedBox(height: 16),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            StatusChip(label: '$passCount passed', color: Palette.success, icon: Icons.check_circle_outline),
            if (warnCount > 0)
              StatusChip(
                label: '$warnCount warning${warnCount == 1 ? '' : 's'}',
                color: Palette.warning,
                icon: Icons.warning_amber_rounded,
              ),
            if (failCount > 0)
              StatusChip(label: '$failCount failed', color: Palette.danger, icon: Icons.error_outline),
            if (checks.isEmpty) const StatusChip(label: 'Waiting to start', color: Palette.textMuted),
          ],
        ),
        const SizedBox(height: 14),
        SectionCard(
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 6),
          child: Column(
            children: [
              for (var i = 0; i < checks.length; i++) ...[
                if (i > 0) const Divider(height: 1),
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: 12),
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Padding(
                        padding: const EdgeInsets.only(top: 1),
                        child: _statusIcon(checks[i].status),
                      ),
                      const SizedBox(width: 11),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Row(
                              children: [
                                Expanded(
                                  child: Text(
                                    checks[i].title,
                                    style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w700),
                                  ),
                                ),
                                Text(
                                  _statusLabel(checks[i].status),
                                  style: TextStyle(
                                    fontSize: 10.5,
                                    fontWeight: FontWeight.w700,
                                    letterSpacing: 0.6,
                                    color: _statusColor(checks[i].status),
                                  ),
                                ),
                              ],
                            ),
                            if (checks[i].detail.isNotEmpty) ...[
                              const SizedBox(height: 3),
                              Text(
                                checks[i].detail,
                                style: const TextStyle(fontSize: 12, color: Palette.textSecondary),
                              ),
                            ],
                            if (checks[i].hint != null && checks[i].hint!.isNotEmpty) ...[
                              const SizedBox(height: 3),
                              Text(
                                checks[i].hint!,
                                style: const TextStyle(
                                  fontSize: 11.5,
                                  color: Palette.textMuted,
                                  height: 1.4,
                                ),
                              ),
                            ],
                          ],
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ],
          ),
        ),
        const SizedBox(height: 18),
        Row(
          children: [
            FilledButton.icon(
              onPressed: project == null
                  ? null
                  : () async {
                      await controller.completeOnboarding();
                      widget.onDone?.call();
                    },
              icon: const Icon(Icons.rocket_launch_outlined, size: 16),
              label: Text(failCount > 0 ? 'Finish anyway' : 'Finish setup'),
            ),
            const SizedBox(width: 10),
            OutlinedButton.icon(
              onPressed: running || project == null ? null : () => controller.runPreflight(project),
              icon: const Icon(Icons.refresh, size: 16),
              label: const Text('Run test again'),
            ),
          ],
        ),
        const SizedBox(height: 12),
        const Text(
          'Warnings are non-blocking: credential checks are optional for local APK builds and can be completed later in Settings → Credentials.',
          style: TextStyle(fontSize: 11.5, color: Palette.textMuted, height: 1.45),
        ),
      ],
    );
  }
}