import 'package:flutter/material.dart';

import '../../app.dart';
import '../../core/app_controller.dart';
import '../../models/models.dart';
import '../theme.dart';
import '../widgets/common.dart';
import '../widgets/segment_bar.dart';

/// DSH-2: environment switcher with live mapping validation (DSH-4).
class EnvSelector extends StatelessWidget {
  const EnvSelector({super.key});

  Widget _kv(String key, String value) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 5),
      decoration: BoxDecoration(
        color: Palette.bg,
        borderRadius: BorderRadius.circular(7),
        border: Border.all(color: Palette.border),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Text('$key ', style: const TextStyle(fontSize: 11, color: Palette.textMuted)),
          Text(
            value,
            style: const TextStyle(fontFamily: Palette.monoFamily, fontSize: 11.5, color: Palette.text),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final controller = AppScope.of(context);
    final project = controller.activeProject;
    if (project == null) return const SizedBox.shrink();
    final active = controller.activeEnvironment;
    final issues =
        active == null ? const <EnvIssue>[] : controller.validateEnvironment(active, project);

    return SectionCard(
      padding: const EdgeInsets.fromLTRB(18, 14, 18, 14),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              const Icon(Icons.layers_outlined, size: 17, color: Palette.textSecondary),
              const SizedBox(width: 8),
              const Text('Environment', style: TextStyle(fontSize: 13, fontWeight: FontWeight.w700)),
              const SizedBox(width: 14),
              SegmentBar<String>(
                value: active?.id ?? '',
                onChanged: controller.selectEnvironment,
                options: [
                  for (final env in project.environments)
                    SegmentOption(value: env.id, label: env.label),
                ],
              ),
              const Spacer(),
              if (active != null && issues.isEmpty)
                const StatusChip(label: 'Mapping OK', color: Palette.success, icon: Icons.check)
              else if (issues.isNotEmpty)
                StatusChip(
                  label: '${issues.length} issue${issues.length == 1 ? '' : 's'}',
                  color: issues.any((issue) => issue.blocking) ? Palette.danger : Palette.warning,
                  icon: Icons.warning_amber_rounded,
                  tooltip: issues.map((issue) => issue.message).join('\n'),
                ),
            ],
          ),
          if (active != null) ...[
            const SizedBox(height: 12),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                _kv('flavor', active.flavor.isEmpty ? '—' : active.flavor),
                _kv('target', active.target.isEmpty ? '—' : active.target),
                _kv(
                  'defines',
                  [
                    if (active.dartDefineFile.isNotEmpty) active.dartDefineFile,
                    for (final entry in active.dartDefines.entries) '${entry.key}=${entry.value}',
                    if (active.dartDefineFile.isEmpty && active.dartDefines.isEmpty) '—',
                  ].join(' · '),
                ),
                _kv('track', PlayTrack.label(active.androidTrackDefault)),
                _kv('package', active.androidPackageName.isEmpty ? 'not detected' : active.androidPackageName),
                _kv('bundle', active.iosBundleId.isEmpty ? 'not detected' : active.iosBundleId),
              ],
            ),
            for (final issue in issues)
              Padding(
                padding: const EdgeInsets.only(top: 8),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Icon(
                      issue.blocking ? Icons.error_outline : Icons.info_outline,
                      size: 14,
                      color: issue.blocking ? Palette.danger : Palette.warning,
                    ),
                    const SizedBox(width: 6),
                    Expanded(
                      child: Text(
                        issue.message,
                        style: TextStyle(
                          fontSize: 12,
                          color: issue.blocking ? Palette.danger : Palette.warning,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
          ],
        ],
      ),
    );
  }
}
