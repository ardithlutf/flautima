import 'build_options.dart';
import 'models.dart';

/// Job lifecycle states persisted in `scheduledJobs[]`.
class JobStatus {
  static const String never = 'never';
  static const String running = 'running';
  static const String success = 'success';
  static const String failed = 'failed';
  static const String cancelled = 'cancelled';
  static const String missed = 'missed';
}

/// Schedule kinds.
class ScheduleType {
  /// Daily or weekly recurring schedule: `{weekday?, hour, minute}`.
  static const String calendar = 'calendar';

  /// One-shot schedule: `{year, month, day, hour, minute}`.
  static const String oneoff = 'oneoff';
}

/// A scheduled background APK build bound to a project + environment (AUT-4).
class ScheduledJob {
  final String id;
  final String projectId;
  final String environmentId;
  final bool enabled;
  final String scheduleType;
  final Map<String, int> cronOrCalendarSpec;
  final BuildOptions buildOptions;
  final String launchAgentLabel;
  final String? lastRunAt;
  final String lastStatus;
  final int? lastExitCode;
  final int? lastDurationMs;
  final String? lastLogPath;

  const ScheduledJob({
    required this.id,
    required this.projectId,
    required this.environmentId,
    this.enabled = true,
    this.scheduleType = ScheduleType.calendar,
    this.cronOrCalendarSpec = const {'hour': 9, 'minute': 0},
    this.buildOptions = const BuildOptions(),
    this.launchAgentLabel = '',
    this.lastRunAt,
    this.lastStatus = JobStatus.never,
    this.lastExitCode,
    this.lastDurationMs,
    this.lastLogPath,
  });

  factory ScheduledJob.create({
    required String projectId,
    required String environmentId,
    required String scheduleType,
    required Map<String, int> spec,
    BuildOptions buildOptions = const BuildOptions(),
  }) {
    final id = newId();
    return ScheduledJob(
      id: id,
      projectId: projectId,
      environmentId: environmentId,
      scheduleType: scheduleType,
      cronOrCalendarSpec: spec,
      buildOptions: buildOptions,
      launchAgentLabel: labelFor(id),
    );
  }

  static String labelFor(String jobId) => 'com.flautima.job.$jobId';

  factory ScheduledJob.fromJson(Map<String, dynamic> json) {
    final id = asString(json['id'], fallback: newId());
    return ScheduledJob(
      id: id,
      projectId: asString(json['projectId']),
      environmentId: asString(json['environmentId'], fallback: 'development'),
      enabled: json['enabled'] != false,
      scheduleType: asString(json['scheduleType'], fallback: ScheduleType.calendar),
      cronOrCalendarSpec: intMap(json['cronOrCalendarSpec']),
      buildOptions: BuildOptions.fromJson(
        json['buildOptions'] is Map
            ? Map<String, dynamic>.from(json['buildOptions'] as Map)
            : <String, dynamic>{},
      ),
      launchAgentLabel: asString(json['launchAgentLabel'], fallback: labelFor(id)),
      lastRunAt: json['lastRunAt'] as String?,
      lastStatus: asString(json['lastStatus'], fallback: JobStatus.never),
      lastExitCode: (json['lastExitCode'] as num?)?.toInt(),
      lastDurationMs: (json['lastDurationMs'] as num?)?.toInt(),
      lastLogPath: json['lastLogPath'] as String?,
    );
  }

  Map<String, dynamic> toJson() => {
        'id': id,
        'projectId': projectId,
        'environmentId': environmentId,
        'enabled': enabled,
        'scheduleType': scheduleType,
        'cronOrCalendarSpec': cronOrCalendarSpec,
        'buildOptions': buildOptions.toJson(),
        'launchAgentLabel': launchAgentLabel,
        'lastRunAt': lastRunAt,
        'lastStatus': lastStatus,
        'lastExitCode': lastExitCode,
        'lastDurationMs': lastDurationMs,
        'lastLogPath': lastLogPath,
      };

  ScheduledJob copyWith({
    bool? enabled,
    String? scheduleType,
    Map<String, int>? cronOrCalendarSpec,
    BuildOptions? buildOptions,
    String? lastRunAt,
    String? lastStatus,
    int? lastExitCode,
    int? lastDurationMs,
    String? lastLogPath,
  }) {
    return ScheduledJob(
      id: id,
      projectId: projectId,
      environmentId: environmentId,
      enabled: enabled ?? this.enabled,
      scheduleType: scheduleType ?? this.scheduleType,
      cronOrCalendarSpec: cronOrCalendarSpec ?? this.cronOrCalendarSpec,
      buildOptions: buildOptions ?? this.buildOptions,
      launchAgentLabel: launchAgentLabel.isEmpty ? labelFor(id) : launchAgentLabel,
      lastRunAt: lastRunAt ?? this.lastRunAt,
      lastStatus: lastStatus ?? this.lastStatus,
      lastExitCode: lastExitCode ?? this.lastExitCode,
      lastDurationMs: lastDurationMs ?? this.lastDurationMs,
      lastLogPath: lastLogPath ?? this.lastLogPath,
    );
  }

  int get hour => cronOrCalendarSpec['hour'] ?? 9;
  int get minute => cronOrCalendarSpec['minute'] ?? 0;
  int? get weekday => cronOrCalendarSpec['weekday'];

  /// Next fire time after [from], or null when a one-off is already past.
  DateTime? nextRunAfter(DateTime from) {
    if (scheduleType == ScheduleType.oneoff) {
      final at = DateTime(
        cronOrCalendarSpec['year'] ?? from.year,
        cronOrCalendarSpec['month'] ?? from.month,
        cronOrCalendarSpec['day'] ?? from.day,
        hour,
        minute,
      );
      return at.isAfter(from) ? at : null;
    }
    var candidate = DateTime(from.year, from.month, from.day, hour, minute);
    final targetWeekday = weekday;
    if (targetWeekday == null) {
      if (!candidate.isAfter(from)) candidate = candidate.add(const Duration(days: 1));
      return candidate;
    }
    final dartTarget = (targetWeekday == 0 || targetWeekday == 7) ? DateTime.sunday : targetWeekday;
    while (candidate.weekday != dartTarget || !candidate.isAfter(from)) {
      candidate = candidate.add(const Duration(days: 1));
    }
    return candidate;
  }

  String describeSchedule() {
    final hh = hour.toString().padLeft(2, '0');
    final mm = minute.toString().padLeft(2, '0');
    if (scheduleType == ScheduleType.oneoff) {
      final y = cronOrCalendarSpec['year'] ?? 0;
      final mo = (cronOrCalendarSpec['month'] ?? 0).toString().padLeft(2, '0');
      final d = (cronOrCalendarSpec['day'] ?? 0).toString().padLeft(2, '0');
      return 'Once on $y-$mo-$d at $hh:$mm';
    }
    const names = ['Sunday', 'Monday', 'Tuesday', 'Wednesday', 'Thursday', 'Friday', 'Saturday'];
    final wd = weekday;
    if (wd == null) return 'Daily at $hh:$mm';
    final normalized = wd == 7 ? 0 : wd;
    if (normalized < 0 || normalized > 6) return 'Weekly (weekday $wd) at $hh:$mm';
    return 'Every ${names[normalized]} at $hh:$mm';
  }
}
