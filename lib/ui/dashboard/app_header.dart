import 'package:flutter/material.dart';

import '../../app.dart';
import '../../services/project_inspector.dart';
import '../theme.dart';
import '../widgets/common.dart';
import '../widgets/notice.dart';
import '../widgets/pressable.dart';
import '../widgets/project_avatar.dart';
import 'version_dialog.dart';

/// DSH-1/DSH-6: project identity line with pubspec version, FVM and git badges.
class AppHeader extends StatelessWidget {
  const AppHeader({super.key});

  Widget _fvmChip(FvmInfo? fvm) {
    if (fvm == null) {
      return const StatusChip(label: 'Inspecting…', color: Palette.textMuted, icon: Icons.memory);
    }
    if (!fvm.fvmInstalled) {
      return const StatusChip(
        label: 'FVM not installed',
        color: Palette.textMuted,
        icon: Icons.memory,
        tooltip: 'Flutter builds run with the system Flutter SDK.',
      );
    }
    if (fvm.drift) {
      return StatusChip(
        label: 'FVM drift · pinned ${fvm.pinnedVersion} → ${fvm.resolvedFlutterVersion}',
        color: Palette.warning,
        icon: Icons.warning_amber_rounded,
        tooltip: 'The resolved FVM Flutter SDK does not match the pinned version.',
      );
    }
    if (fvm.pinnedVersion != null) {
      return StatusChip(
        label: 'FVM ${fvm.resolvedFlutterVersion ?? fvm.pinnedVersion}',
        color: fvm.projectLinked ? Palette.success : Palette.textSecondary,
        icon: Icons.memory,
        tooltip: fvm.projectLinked
            ? 'Pinned via .fvmrc · project linked'
            : 'Pinned via .fvmrc · run `fvm use` to link the project',
      );
    }
    return StatusChip(
      label: fvm.fvmVersion != null ? 'FVM ${fvm.fvmVersion} · no pin' : 'FVM · no pin',
      color: Palette.textSecondary,
      icon: Icons.memory,
      tooltip: 'No Flutter version is pinned in .fvmrc for this project.',
    );
  }

  @override
  Widget build(BuildContext context) {
    final controller = AppScope.of(context);
    final project = controller.activeProject;
    if (project == null) return const SizedBox.shrink();
    final inspection = controller.inspection;
    final pubspec = inspection?.pubspec;
    final git = inspection?.git;

    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        ProjectAvatar(
          project: project,
          size: 46,
          radius: AppRadius.lg,
          fallback: Container(
            width: 46,
            height: 46,
            decoration: BoxDecoration(
              gradient: const LinearGradient(colors: [Palette.accent, Palette.accentDeep]),
              borderRadius: BorderRadius.circular(AppRadius.lg),
            ),
            child: const Icon(Icons.flutter_dash, size: 26, color: Palette.onAccent),
          ),
        ),
        const SizedBox(width: 14),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Flexible(
                    child: Text(
                      project.name,
                      overflow: TextOverflow.ellipsis,
                      style: Theme.of(context).textTheme.titleLarge,
                    ),
                  ),
                  if (pubspec != null) ...[
                    const SizedBox(width: 10),
                    Pressable(
                      radius: AppRadius.full,
                      tooltip: 'Edit app version',
                      onTap: controller.hasPendingRunFor(project.id)
                          ? null
                          : () => showVersionDialog(
                                context,
                                projectPath: project.path,
                                current: pubspec.rawVersion,
                              ),
                      child: StatusChip(
                        label: 'v${pubspec.displayVersion}',
                        color: Palette.accent,
                        icon: Icons.edit_outlined,
                      ),
                    ),
                  ],
                ],
              ),
              const SizedBox(height: 3),
              Text(
                project.path,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(fontSize: AppText.small, color: Palette.textMuted),
              ),
              const SizedBox(height: 10),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  if (git == null || !git.isRepo)
                    const StatusChip(label: 'Not a git repository', color: Palette.textMuted, icon: Icons.call_split)
                  else ...[
                    if ((git.branch ?? '').isNotEmpty)
                      StatusChip(label: git.branch!, color: Palette.purple, icon: Icons.call_split),
                    if (git.dirtyCount > 0)
                      StatusChip(
                        label: '${git.dirtyCount} uncommitted',
                        color: Palette.warning,
                        icon: Icons.edit_outlined,
                        tooltip: git.dirtyFiles.take(10).join('\n'),
                      )
                    else
                      const StatusChip(label: 'Clean tree', color: Palette.success, icon: Icons.check_circle_outline),
                    if (!git.hasRemote)
                      const StatusChip(
                          label: 'No origin remote', color: Palette.warning, icon: Icons.cloud_off_outlined),
                  ],
                  _fvmChip(inspection?.fvm),
                ],
              ),
            ],
          ),
        ),
        const SizedBox(width: 12),
        Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            IconAction(
              icon: controller.inspecting ? Icons.hourglass_empty : Icons.refresh,
              tooltip: controller.inspecting ? 'Refreshing…' : 'Refresh project  ⌘R',
              onTap: controller.inspecting ? null : () => controller.refreshInspection(force: true),
            ),
            IconAction(
              icon: Icons.folder_open_outlined,
              tooltip: 'Show project in Finder',
              onTap: () => controller.revealPath(project.path),
            ),
            const SizedBox(width: AppSpace.sm),
            OutlinedButton.icon(
              onPressed: () async {
                final error = await controller.openProjectInIde();
                if (error != null && context.mounted) {
                  showNotice(context, error, error: true);
                }
              },
              icon: const Icon(Icons.code, size: 15),
              label: Text('Open in ${controller.ideCommand}'),
            ),
          ],
        ),
      ],
    );
  }
}
