import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../app.dart';
import '../core/app_controller.dart';
import '../models/build_record.dart';
import '../util/format.dart';
import 'theme.dart';
import 'widgets/common.dart';
import 'widgets/log_view.dart';

/// AUT-5: collapsible live log panel with search, copy, cancel and artifacts.
class LogDrawer extends StatefulWidget {
  const LogDrawer({super.key});

  @override
  State<LogDrawer> createState() => _LogDrawerState();
}

class _LogDrawerState extends State<LogDrawer> {
  final TextEditingController _search = TextEditingController();
  bool _expanded = true;
  String _query = '';

  @override
  void dispose() {
    _search.dispose();
    super.dispose();
  }

  Future<void> _copyLog(ActiveRun run) async {
    await Clipboard.setData(ClipboardData(text: run.lines.map((line) => line.text).join('\n')));
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
      content: Text('Log copied to clipboard'),
      behavior: SnackBarBehavior.floating,
      duration: Duration(seconds: 2),
    ));
  }

  Widget _iconButton(IconData icon, String tooltip, Color color, VoidCallback onTap) {
    return Tooltip(
      message: tooltip,
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(6),
        child: Padding(padding: const EdgeInsets.all(7), child: Icon(icon, size: 17, color: color)),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final controller = AppScope.of(context);
    final run = controller.activeRun;
    if (run == null || !controller.logDrawerOpen) return const SizedBox.shrink();
    final statusColor = run.status == RunStatus.success
        ? Palette.success
        : run.status == RunStatus.failed
            ? Palette.danger
            : run.status == RunStatus.cancelled
                ? Palette.warning
                : Palette.accent;

    return Container(
      decoration: const BoxDecoration(
        color: Palette.surface,
        border: Border(top: BorderSide(color: Palette.border)),
      ),
      child: Column(children: [
        Container(
          height: 42,
          padding: const EdgeInsets.symmetric(horizontal: 14),
          color: Palette.surfaceHigh,
          child: Row(children: [
            Container(
              width: 8,
              height: 8,
              decoration: BoxDecoration(color: statusColor, shape: BoxShape.circle),
            ),
            const SizedBox(width: 9),
            Expanded(
              child: Text(
                run.isRunning
                    ? '${run.title}  ·  running ${formatDuration(run.duration)}'
                    : '${run.title}  ·  ${run.status} · ${formatDuration(run.duration)}',
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(fontSize: 12.5, fontWeight: FontWeight.w600),
              ),
            ),
            if (run.isRunning)
              _iconButton(Icons.stop_circle_outlined, 'Cancel running process (SIGTERM → SIGKILL)',
                  Palette.danger, controller.cancelActiveRun),
            if (_expanded) ...[
              const SizedBox(width: 8),
              SizedBox(
                width: 190,
                child: TextField(
                  controller: _search,
                  onChanged: (value) => setState(() => _query = value),
                  style: const TextStyle(fontSize: 12),
                  decoration: const InputDecoration(
                    hintText: 'Search log…',
                    isDense: true,
                    contentPadding: EdgeInsets.symmetric(horizontal: 9, vertical: 8),
                  ),
                ),
              ),
              const SizedBox(width: 4),
              _iconButton(Icons.copy_all_outlined, 'Copy log to clipboard', Palette.textSecondary,
                  () => _copyLog(run)),
              if (run.logFile != null)
                _iconButton(Icons.folder_open_outlined, 'Reveal log file in Finder', Palette.textSecondary,
                    () => controller.revealPath(run.logFile!.path)),
            ],
            _iconButton(_expanded ? Icons.expand_more : Icons.expand_less,
                _expanded ? 'Collapse log' : 'Expand log', Palette.textSecondary,
                () => setState(() => _expanded = !_expanded)),
            if (!run.isRunning)
              _iconButton(Icons.close, 'Close log drawer', Palette.textSecondary, controller.closeLogDrawer),
          ]),
        ),
        if (_expanded)
          Expanded(
            child: Column(children: [
              if (run.errorHeadline != null)
                Padding(
                  padding: const EdgeInsets.fromLTRB(14, 12, 14, 0),
                  child: ErrorCard(headline: run.errorHeadline!, suggestion: run.errorSuggestion),
                ),
              if (run.artifacts.isNotEmpty)
                Padding(
                  padding: const EdgeInsets.fromLTRB(14, 10, 14, 0),
                  child: Align(
                    alignment: Alignment.centerLeft,
                    child: Wrap(
                      spacing: 8,
                      runSpacing: 8,
                      children: [
                        for (final artifact in run.artifacts)
                          ActionChip(
                            avatar: const Icon(Icons.inventory_2_outlined,
                                size: 14, color: Palette.success),
                            label: Text(artifact.split('/').last,
                                style: const TextStyle(fontSize: 11.5)),
                            backgroundColor: Palette.surfaceHigh,
                            side: const BorderSide(color: Palette.border),
                            onPressed: () => controller.revealPath(artifact),
                          ),
                      ],
                    ),
                  ),
                ),
              Expanded(
                child: LogView(
                  lines: run.lines,
                  search: _query,
                  autoScroll: run.isRunning,
                  emptyText: run.fromHistory ? 'This log file is empty.' : 'Waiting for output…',
                ),
              ),
            ]),
          ),
      ]),
    );
  }
}
