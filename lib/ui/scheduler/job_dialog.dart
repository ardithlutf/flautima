import 'package:flutter/material.dart';

import '../../app.dart';
import '../../models/build_options.dart';
import '../../models/scheduled_job.dart';
import '../theme.dart';
import '../widgets/dialogs.dart';
import '../widgets/form_widgets.dart';
import '../widgets/notice.dart';
import '../widgets/pressable.dart';
import '../widgets/segment_bar.dart';

/// Values collected by the job editor dialog.
class JobFormResult {
  const JobFormResult({
    required this.environmentId,
    required this.scheduleType,
    required this.spec,
    required this.buildOptions,
    required this.enabled,
  });

  final String environmentId;
  final String scheduleType;
  final Map<String, int> spec;
  final BuildOptions buildOptions;
  final bool enabled;

  /// Rebuilds [base] with the edited fields, keeping run history intact.
  ScheduledJob applyTo(ScheduledJob base) => ScheduledJob(
    id: base.id,
    projectId: base.projectId,
    environmentId: environmentId,
    enabled: enabled,
    scheduleType: scheduleType,
    cronOrCalendarSpec: spec,
    buildOptions: buildOptions,
    launchAgentLabel: base.launchAgentLabel,
    lastRunAt: base.lastRunAt,
    lastStatus: base.lastStatus,
    lastExitCode: base.lastExitCode,
    lastDurationMs: base.lastDurationMs,
    lastLogPath: base.lastLogPath,
  );
}

Future<JobFormResult?> showJobDialog(BuildContext context, {ScheduledJob? existing}) {
  return showAppDialog<JobFormResult>(context, width: 560, child: _JobDialog(existing: existing));
}

/// Asks for a new job, saves it and reports the result.
Future<void> createJobWithDialog(BuildContext context) async {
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
  showNotice(
    context,
    error == null ? 'Scheduled job created.' : 'Saved, but macOS could not schedule it: $error',
    error: error != null,
  );
}

const List<String> weekdayNames = [
  'Sunday',
  'Monday',
  'Tuesday',
  'Wednesday',
  'Thursday',
  'Friday',
  'Saturday',
];

class _JobDialog extends StatefulWidget {
  const _JobDialog({this.existing});

  final ScheduledJob? existing;

  @override
  State<_JobDialog> createState() => _JobDialogState();
}

class _JobDialogState extends State<_JobDialog> {
  late String _environmentId;
  late String _kind;
  late int _weekday;
  late int _hour;
  late int _minute;
  late DateTime _date;
  late BuildOptions _options;
  late bool _enabled;
  String? _error;

  @override
  void initState() {
    super.initState();
    final existing = widget.existing;
    _environmentId = existing?.environmentId ?? '';
    _hour = existing?.hour ?? 9;
    _minute = existing?.minute ?? 0;
    final weekday = existing?.weekday ?? DateTime.monday;
    _weekday = weekday == 7 ? 0 : weekday;
    _kind = existing == null
        ? 'daily'
        : existing.scheduleType == ScheduleType.oneoff
        ? 'oneoff'
        : existing.weekday != null
        ? 'weekly'
        : 'daily';
    final spec = existing?.cronOrCalendarSpec ?? const <String, int>{};
    final tomorrow = DateTime.now().add(const Duration(days: 1));
    _date = DateTime(
      spec['year'] ?? tomorrow.year,
      spec['month'] ?? tomorrow.month,
      spec['day'] ?? tomorrow.day,
    );
    _options = existing?.buildOptions ?? const BuildOptions();
    _enabled = existing?.enabled ?? true;
  }

  void _save(String envId) {
    Map<String, int> spec;
    String scheduleType;
    if (_kind == 'oneoff') {
      final at = DateTime(_date.year, _date.month, _date.day, _hour, _minute);
      if (!at.isAfter(DateTime.now())) {
        setState(() => _error = 'Pick a date and time in the future.');
        return;
      }
      scheduleType = ScheduleType.oneoff;
      spec = {'year': _date.year, 'month': _date.month, 'day': _date.day, 'hour': _hour, 'minute': _minute};
    } else if (_kind == 'weekly') {
      scheduleType = ScheduleType.calendar;
      spec = {'weekday': _weekday, 'hour': _hour, 'minute': _minute};
    } else {
      scheduleType = ScheduleType.calendar;
      spec = {'hour': _hour, 'minute': _minute};
    }
    Navigator.of(context).pop(
      JobFormResult(
        environmentId: envId,
        scheduleType: scheduleType,
        spec: spec,
        buildOptions: _options,
        enabled: _enabled,
      ),
    );
  }

  static String _two(int value) => value.toString().padLeft(2, '0');

  Future<void> _pickDate() async {
    final picked = await showDatePicker(
      context: context,
      initialDate: _date,
      firstDate: DateTime.now(),
      lastDate: DateTime.now().add(const Duration(days: 365)),
      builder: (context, child) => Theme(
        data: Theme.of(context).copyWith(
          colorScheme: const ColorScheme.dark(
            primary: Palette.accent,
            onPrimary: Palette.onAccent,
            surface: Palette.surfaceHigh,
            onSurface: Palette.text,
          ),
        ),
        child: child ?? const SizedBox.shrink(),
      ),
    );
    if (picked != null) setState(() => _date = picked);
  }

  Future<void> _editOptions() async {
    final result = await showAppDialog<BuildOptions>(
      context,
      child: ApkOptionsDialog(initial: _options, title: 'Scheduled build options'),
    );
    if (result != null) setState(() => _options = result);
  }

  @override
  Widget build(BuildContext context) {
    final controller = AppScope.of(context);
    final project = controller.activeProject;
    if (project == null) return const SizedBox.shrink();
    final envs = project.environments;
    final envId = envs.any((env) => env.id == _environmentId)
        ? _environmentId
        : (controller.activeEnvironment?.id ?? (envs.isEmpty ? '' : envs.first.id));

    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          widget.existing == null ? 'Schedule APK build' : 'Edit scheduled job',
          style: Theme.of(context).textTheme.titleMedium,
        ),
        const SizedBox(height: 4),
        const Text(
          'Runs headless via launchd — even when Flautima is closed.',
          style: TextStyle(fontSize: AppText.small, color: Palette.textMuted),
        ),
        const SizedBox(height: 18),
        Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const FieldLabel('Environment'),
                  AppDropdown<String>(
                    value: envId,
                    items: [for (final env in envs) DropdownMenuItem(value: env.id, child: Text(env.label))],
                    onChanged: (value) {
                      if (value != null) setState(() => _environmentId = value);
                    },
                  ),
                ],
              ),
            ),
            const SizedBox(width: 14),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const FieldLabel('Repeat'),
                  SegmentBar<String>(
                    value: _kind,
                    onChanged: (value) => setState(() {
                      _kind = value;
                      _error = null;
                    }),
                    options: const [
                      SegmentOption(value: 'daily', label: 'Daily'),
                      SegmentOption(value: 'weekly', label: 'Weekly'),
                      SegmentOption(value: 'oneoff', label: 'One-off'),
                    ],
                  ),
                ],
              ),
            ),
          ],
        ),
        const SizedBox(height: 14),
        if (_kind == 'weekly') ...[
          const FieldLabel('Weekday'),
          AppDropdown<int>(
            value: _weekday,
            items: [
              for (var i = 0; i < weekdayNames.length; i++)
                DropdownMenuItem(value: i, child: Text(weekdayNames[i])),
            ],
            onChanged: (value) {
              if (value != null) setState(() => _weekday = value);
            },
          ),
          const SizedBox(height: 14),
        ],
        if (_kind == 'oneoff') ...[
          const FieldLabel('Date'),
          Pressable(
            onTap: _pickDate,
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 11),
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(AppRadius.md),
                border: Border.all(color: Palette.controlBorder),
              ),
              child: Row(
                children: [
                  const Icon(Icons.calendar_today_outlined, size: 15, color: Palette.textSecondary),
                  const SizedBox(width: 9),
                  Text(
                    '${_date.year}-${_two(_date.month)}-${_two(_date.day)}',
                    style: const TextStyle(fontSize: AppText.body),
                  ),
                  const Spacer(),
                  const Icon(Icons.edit_calendar_outlined, size: 15, color: Palette.textMuted),
                ],
              ),
            ),
          ),
          const SizedBox(height: 14),
        ],
        Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const FieldLabel('Hour (24h)'),
                  AppDropdown<int>(
                    value: _hour,
                    items: [for (var h = 0; h < 24; h++) DropdownMenuItem(value: h, child: Text(_two(h)))],
                    onChanged: (value) {
                      if (value != null) setState(() => _hour = value);
                    },
                  ),
                ],
              ),
            ),
            const SizedBox(width: 14),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const FieldLabel('Minute'),
                  AppDropdown<int>(
                    value: _minute,
                    items: [for (var m = 0; m < 60; m++) DropdownMenuItem(value: m, child: Text(_two(m)))],
                    onChanged: (value) {
                      if (value != null) setState(() => _minute = value);
                    },
                  ),
                ],
              ),
            ),
          ],
        ),
        const SizedBox(height: 16),
        Row(
          crossAxisAlignment: CrossAxisAlignment.end,
          children: [
            Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const FieldLabel('Build mode'),
                SegmentBar<String>(
                  value: _options.mode,
                  onChanged: (value) => setState(() => _options = _options.copyWith(mode: value)),
                  options: [
                    for (final mode in BuildOptions.modes)
                      SegmentOption(value: mode, label: mode[0].toUpperCase() + mode.substring(1)),
                  ],
                ),
              ],
            ),
            const Spacer(),
            TextButton.icon(
              onPressed: _editOptions,
              icon: const Icon(Icons.tune, size: 15),
              label: const Text('Split, obfuscation & defines…'),
            ),
          ],
        ),
        const SizedBox(height: 6),
        ToggleRow(
          title: 'Split per ABI',
          value: _options.splitPerAbi,
          onChanged: (value) => setState(() => _options = _options.copyWith(splitPerAbi: value)),
        ),
        ToggleRow(
          title: 'Obfuscate Dart code',
          value: _options.obfuscate,
          onChanged: (value) => setState(() => _options = _options.copyWith(obfuscate: value)),
        ),
        const Divider(height: 26),
        ToggleRow(
          title: 'Enabled',
          subtitle: 'Install the launchd agent immediately after saving',
          value: _enabled,
          onChanged: (value) => setState(() => _enabled = value),
        ),
        if (_error != null) ...[
          const SizedBox(height: 8),
          Text(
            _error!,
            style: const TextStyle(color: Palette.danger, fontSize: AppText.small),
          ),
        ],
        const SizedBox(height: 18),
        Row(
          mainAxisAlignment: MainAxisAlignment.end,
          children: [
            OutlinedButton(onPressed: () => Navigator.of(context).pop(), child: const Text('Cancel')),
            const SizedBox(width: 10),
            FilledButton(
              onPressed: () => _save(envId),
              child: Text(widget.existing == null ? 'Create job' : 'Save changes'),
            ),
          ],
        ),
      ],
    );
  }
}
