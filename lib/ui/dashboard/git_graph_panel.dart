import 'package:flutter/material.dart';

import '../../app.dart';
import '../../models/app_state.dart';
import '../../services/git_service.dart';
import '../theme.dart';
import '../widgets/common.dart';

/// DSH-5: read-only `git log --graph` view with branch and dirty summary.
class GitGraphPanel extends StatelessWidget {
  const GitGraphPanel({super.key});

  Color _refColor(String ref) {
    if (ref.startsWith('HEAD')) return Palette.accent;
    if (ref.startsWith('tag:')) return Palette.warning;
    if (ref.contains('/')) return Palette.purple;
    return Palette.success;
  }

  Widget _row(GitCommitRow row) {
    if (!row.isCommit) {
      return Text(
        row.graph,
        style: const TextStyle(
          fontFamily: Palette.monoFamily,
          fontSize: 11.5,
          color: Palette.textMuted,
          height: 1.35,
        ),
      );
    }
    final refs = row.refLabels.take(3).toList();
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 2),
      child: Row(
        children: [
          Text(
            row.graph,
            style: const TextStyle(
              fontFamily: Palette.monoFamily,
              fontSize: 12,
              color: Palette.accent,
              height: 1.35,
              fontWeight: FontWeight.w700,
            ),
          ),
          if (row.graph.trim().isEmpty) const SizedBox(width: 8),
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
            decoration: BoxDecoration(
              color: Palette.surfaceHigh,
              borderRadius: BorderRadius.circular(5),
              border: Border.all(color: Palette.border),
            ),
            child: Text(
              row.shortHash ?? '',
              style: const TextStyle(
                fontFamily: Palette.monoFamily,
                fontSize: 11,
                color: Palette.purple,
              ),
            ),
          ),
          const SizedBox(width: 8),
          for (final ref in refs) ...[
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 1),
              decoration: BoxDecoration(
                color: _refColor(ref).withValues(alpha: 0.14),
                borderRadius: BorderRadius.circular(5),
              ),
              child: Text(
                ref,
                style: TextStyle(fontSize: 10.5, color: _refColor(ref), fontWeight: FontWeight.w600),
              ),
            ),
            const SizedBox(width: 5),
          ],
          Expanded(
            child: Text(
              row.subject ?? '',
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(fontSize: 12.5),
            ),
          ),
          const SizedBox(width: 12),
          Text(
            row.author ?? '',
            style: const TextStyle(fontSize: 11.5, color: Palette.textSecondary),
          ),
          const SizedBox(width: 10),
          SizedBox(
            width: 72,
            child: Text(
              row.relativeTime ?? '',
              textAlign: TextAlign.right,
              style: const TextStyle(fontSize: 11.5, color: Palette.textMuted),
            ),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final controller = AppScope.of(context);
    final inspection = controller.inspection;
    final rows = inspection?.graph ?? const <GitCommitRow>[];
    final git = inspection?.git;
    final commits = rows.where((row) => row.isCommit).length;

    return SectionCard(
      padding: const EdgeInsets.fromLTRB(18, 14, 18, 12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              const Icon(Icons.account_tree_outlined, size: 17, color: Palette.textSecondary),
              const SizedBox(width: 8),
              const Text('Git history', style: TextStyle(fontSize: 13, fontWeight: FontWeight.w700)),
              const SizedBox(width: 12),
              if (git == null || !git.isRepo)
                const StatusChip(label: 'Not a git repository', color: Palette.textMuted, icon: Icons.call_split)
              else ...[
                if ((git.branch ?? '').isNotEmpty)
                  StatusChip(label: git.branch!, color: Palette.purple, icon: Icons.call_split),
                const SizedBox(width: 8),
                if (git.dirtyCount > 0)
                  StatusChip(
                    label: '${git.dirtyCount} uncommitted',
                    color: Palette.warning,
                    icon: Icons.edit_outlined,
                    tooltip: git.dirtyFiles.take(12).join('\n'),
                  )
                else
                  const StatusChip(
                    label: 'Clean tree',
                    color: Palette.success,
                    icon: Icons.check_circle_outline,
                  ),
                const SizedBox(width: 8),
                if (git.hasRemote)
                  StatusChip(
                    label: 'origin',
                    color: Palette.textSecondary,
                    icon: Icons.cloud_outlined,
                    tooltip: git.remoteUrl,
                  )
                else
                  const StatusChip(
                    label: 'No origin remote',
                    color: Palette.warning,
                    icon: Icons.cloud_off_outlined,
                  ),
              ],
              const Spacer(),
              Text(
                '$commits commits · limit ${controller.state.settingInt(SettingKeys.gitGraphLimit, fallback: 40)}',
                style: const TextStyle(fontSize: 11.5, color: Palette.textMuted),
              ),
            ],
          ),
          const SizedBox(height: 10),
          const Divider(height: 1),
          SizedBox(
            height: 300,
            child: rows.isEmpty
                ? const EmptyHint(
                    icon: Icons.history_toggle_off,
                    title: 'No commits to show',
                    message:
                        'Either this folder is not a git repository yet or it has no commits. Use Refresh after committing.',
                  )
                : ListView.builder(
                    padding: const EdgeInsets.only(top: 8),
                    itemCount: rows.length,
                    itemBuilder: (context, index) => _row(rows[index]),
                  ),
          ),
        ],
      ),
    );
  }
}
