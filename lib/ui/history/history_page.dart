import 'package:flutter/material.dart';

import '../../app.dart';
import '../../models/build_record.dart';
import '../../models/project_config.dart';
import '../../util/format.dart';
import '../analyze/analyze_widgets.dart';
import '../theme.dart';
import '../widgets/common.dart';
import '../widgets/form_widgets.dart';
import '../widgets/page_scaffold.dart';
import '../widgets/segment_bar.dart';
import 'delete_run.dart';
import 'record_row.dart';

/// AUT-5: persisted build history with search, filters, logs and artifacts.
class HistoryPage extends StatefulWidget {
  const HistoryPage({super.key});

  @override
  State<HistoryPage> createState() => _HistoryPageState();
}

class _HistoryPageState extends State<HistoryPage> {
  static const String _any = '';

  final TextEditingController _search = TextEditingController();
  String _status = _any;
  String _kind = _any;

  @override
  void dispose() {
    _search.dispose();
    super.dispose();
  }

  bool _matches(BuildRecord record, ProjectConfig project) {
    if (_status != _any && record.status != _status) return false;
    if (_kind != _any && record.kind != _kind) return false;
    final query = _search.text.trim().toLowerCase();
    if (query.isEmpty) return true;
    return [
      record.title,
      RunKind.label(record.kind),
      project.environmentById(record.environmentId)?.label ?? '',
      record.meta['error'] ?? '',
      ...record.artifacts.map((path) => path.split('/').last),
    ].any((text) => text.toLowerCase().contains(query));
  }

  static String _day(DateTime? time) {
    if (time == null) return 'Unknown date';
    final now = DateTime.now();
    final days = DateTime.utc(now.year, now.month, now.day)
        .difference(DateTime.utc(time.year, time.month, time.day))
        .inDays;
    if (days == 0) return 'Today';
    if (days == 1) return 'Yesterday';
    return formatDateTime(time).split(' ').first;
  }

  void _clear() => setState(() {
        _search.clear();
        _status = _any;
        _kind = _any;
      });

  @override
  Widget build(BuildContext context) {
    final controller = AppScope.of(context);
    final project = controller.activeProject;
    final all = project == null ? const <BuildRecord>[] : controller.state.historyFor(project.id);
    final shown = [
      for (final record in all)
        if (_matches(record, project!)) record,
    ];
    return PageScaffold(
      title: 'Build history',
      subtitle: all.isEmpty
          ? 'Every build and upload, newest first'
          : shown.length == all.length
              ? '${all.length} run${all.length == 1 ? '' : 's'} of ${project!.name}, newest first'
              : '${shown.length} of ${all.length} runs of ${project!.name}',
      child: all.isEmpty
          ? const EmptyHint(
              icon: Icons.history,
              title: 'No runs yet',
              message: 'Builds, uploads and scheduled jobs you run will be listed here with their logs and artifacts.',
            )
          : Column(
              children: [
                _filters(all),
                Expanded(
                  child: shown.isEmpty
                      ? EmptyHint(
                          icon: Icons.filter_alt_off_outlined,
                          title: 'No runs match',
                          message: 'Try another search or filter.',
                          action: OutlinedButton(onPressed: _clear, child: const Text('Clear filters')),
                        )
                      : _list(shown, project!, {
                          for (final run in controller.runController.runs)
                            if (run.isPending) run.id,
                        }),
                ),
              ],
            ),
    );
  }

  Widget _filters(List<BuildRecord> all) {
    final kinds = {for (final record in all) record.kind, if (_kind != _any) _kind};
    return Padding(
      padding: const EdgeInsets.fromLTRB(AppSpace.xl, 0, AppSpace.xl, AppSpace.md),
      child: Row(
        children: [
          Expanded(
            child: SearchField(
              hint: 'Search title, environment, error or file',
              controller: _search,
              onChanged: (_) => setState(() {}),
            ),
          ),
          const SizedBox(width: AppSpace.md),
          SegmentBar<String>(
            value: _status,
            onChanged: (value) => setState(() => _status = value),
            options: const [
              SegmentOption(value: _any, label: 'All'),
              SegmentOption(value: RunStatus.success, label: 'Succeeded'),
              SegmentOption(value: RunStatus.failed, label: 'Failed'),
              SegmentOption(value: RunStatus.cancelled, label: 'Cancelled'),
            ],
          ),
          const SizedBox(width: AppSpace.md),
          SizedBox(
            width: 170,
            child: Semantics(
              label: 'Type',
              child: AppDropdown<String>(
                value: _kind,
                items: [
                  const DropdownMenuItem(value: _any, child: Text('All types')),
                  for (final kind in kinds)
                    DropdownMenuItem(
                      value: kind,
                      child: Text(RunKind.label(kind), overflow: TextOverflow.ellipsis),
                    ),
                ],
                onChanged: (value) => setState(() => _kind = value ?? _any),
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _list(List<BuildRecord> records, ProjectConfig project, Set<String> pending) {
    return ListView.builder(
      padding: const EdgeInsets.fromLTRB(AppSpace.xl, 0, AppSpace.xl, AppSpace.xl),
      itemCount: records.length,
      // The builder's own context goes away with its row; the dialog needs the page's.
      itemBuilder: (_, index) {
        final record = records[index];
        final day = _day(record.startedAtLocal);
        final first = index == 0 || _day(records[index - 1].startedAtLocal) != day;
        return Column(
          key: ValueKey(record.id),
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (first)
              Padding(
                padding: const EdgeInsets.fromLTRB(AppSpace.xs, AppSpace.md, 0, AppSpace.sm),
                child: Semantics(
                  header: true,
                  child: Text(day, style: Theme.of(context).textTheme.labelMedium),
                ),
              ),
            Padding(
              padding: const EdgeInsets.only(bottom: AppSpace.sm),
              child: SectionCard(
                padding: const EdgeInsets.all(AppSpace.xs),
                child: RecordRow(
                  record: record,
                  project: project,
                  status: RunStatusChip(status: record.status),
                  onDelete: pending.contains(record.id)
                      ? null
                      : () => confirmDeleteRun(context, runId: record.id, title: record.title),
                ),
              ),
            ),
          ],
        );
      },
    );
  }
}
