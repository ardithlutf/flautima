import 'dart:io';

import 'package:flutter/foundation.dart';

import '../models/app_state.dart';
import '../models/build_options.dart';
import '../models/build_record.dart';
import '../models/environment_profile.dart';
import '../models/models.dart';
import '../models/project_config.dart';
import '../models/scheduled_job.dart';
import '../services/build_scheduler.dart';
import '../services/build_service.dart';
import '../services/job_runner.dart';
import '../services/keep_awake.dart';
import '../services/log_service.dart';
import '../services/process_runner.dart';
import '../services/state_store.dart';
import '../util/format.dart';
import '../util/mutex.dart';
import 'log_buffer.dart';

/// A run shown in the log drawer: queued, running, finished or read from disk.
class ActiveRun {
  ActiveRun({
    required this.id,
    required this.title,
    required this.kind,
    required this.status,
    required this.startedAt,
    this.environmentLabel = '',
    this.projectId = '',
    this.projectName = '',
    this.environmentId = '',
    this.variant = '',
    this.jobId,
  });

  final String id;
  final String title;
  final String kind;
  String status;

  /// When it started; while queued, when it was asked for.
  DateTime startedAt;
  DateTime? finishedAt;
  String environmentLabel;
  final String projectId;
  final String projectName;
  final String environmentId;

  /// Tells apart runs of one kind, such as the Firebase platform.
  final String variant;

  /// The scheduled job behind a "run now".
  final String? jobId;

  final LogBuffer log = LogBuffer();
  List<LogLine> get lines => log.lines;
  final List<String> artifacts = [];
  String? errorHeadline;
  String? errorSuggestion;
  int? exitCode;
  File? logFile;
  RunControl? control;
  bool fromHistory = false;

  bool get isQueued => status == RunStatus.queued;
  bool get isRunning => status == RunStatus.running;

  /// Queued or running.
  bool get isPending => isQueued || isRunning;

  /// Asked to stop, with its processes still shutting down.
  bool get isCancelling => isRunning && (control?.cancelled ?? false);

  Duration get duration => (finishedAt ?? DateTime.now()).difference(startedAt);
}

/// The build runs of this session and the log drawer that shows them.
///
/// It owns a run from queueing to its history record. Which project and
/// environment to build is the caller's business.
class RunController extends ChangeNotifier {
  RunController({
    required this.scheduler,
    required this.keepAwake,
    required this.buildService,
    required this.store,
    required AppState Function() state,
    required Future<void> Function() save,
    required Future<void> Function(String title, String body) notifier,
    required void Function() onBuildsChanged,
    required Future<void> Function(String projectId) onProjectBuilt,
  })  : _state = state,
        _save = save,
        _notifier = notifier,
        _onBuildsChanged = onBuildsChanged,
        _onProjectBuilt = onProjectBuilt;

  final BuildScheduler scheduler;
  final KeepAwake keepAwake;
  final BuildService buildService;
  final StateStore store;

  /// Read on each use: the app replaces its state when reloading from disk.
  final AppState Function() _state;
  final Future<void> Function() _save;
  final Future<void> Function(String title, String body) _notifier;
  final void Function() _onBuildsChanged;
  final Future<void> Function(String projectId) _onProjectBuilt;

  /// Queued, running and recently finished runs of this session.
  final List<ActiveRun> runs = [];
  static const int _keptFinishedRuns = 6;

  /// The run shown in the log drawer: one of [runs], or a stored log.
  ActiveRun? activeRun;
  bool logDrawerOpen = false;

  bool get hasPendingRuns => runs.any((run) => run.isPending);

  bool hasPendingRunFor(String projectId) =>
      runs.any((run) => run.isPending && run.projectId == projectId);

  /// Whether this very build is already queued or running.
  bool isPending(String projectId, String environmentId, String kind, {String variant = ''}) =>
      runs.any((run) =>
          run.isPending &&
          run.projectId == projectId &&
          run.environmentId == environmentId &&
          run.kind == kind &&
          run.variant == variant);

  bool isJobPending(String jobId) => runs.any((run) => run.isPending && run.jobId == jobId);

  int get parallelBuilds => _state()
      .settingInt(SettingKeys.maxParallelBuilds, fallback: BuildScheduler.defaultLimit)
      .clamp(1, BuildScheduler.maxSlots);

  bool get oneBuildOnBattery => _state().settingBool(SettingKeys.oneBuildOnBattery, fallback: true);

  // ---------------------------------------------------------------- lifecycle

  void appendLine(ActiveRun run, String text, {String stream = 'system'}) {
    run.log.add(LogLine(text, stream: stream));
  }

  /// Adds a queued run and brings it into view.
  ActiveRun _prepareRun({
    required String title,
    required String kind,
    required ProjectConfig project,
    required EnvironmentProfile env,
    String variant = '',
    String? jobId,
  }) {
    final run = ActiveRun(
      id: newId(),
      title: title,
      kind: kind,
      status: RunStatus.queued,
      startedAt: DateTime.now(),
      environmentLabel: env.label,
      projectId: project.id,
      projectName: project.name,
      environmentId: env.id,
      variant: variant,
      jobId: jobId,
    );
    run.control = RunControl();
    // Each finished run holds thousands of lines, so only a few are kept.
    final finished = runs.where((r) => !r.isPending).toList();
    for (var i = 0; i < finished.length - _keptFinishedRuns + 1; i++) {
      runs.remove(finished[i]);
    }
    runs.add(run);
    activeRun = run;
    logDrawerOpen = true;
    return run;
  }

  void _markRunning(ActiveRun run) {
    run.status = RunStatus.running;
    run.startedAt = DateTime.now();
    notifyListeners();
  }

  Future<void> _recordRunStart(ActiveRun run, ProjectConfig project, EnvironmentProfile env) async {
    final state = _state();
    state.history.insert(
      0,
      BuildRecord(
        id: run.id,
        projectId: project.id,
        environmentId: env.id,
        kind: run.kind,
        title: run.title,
        status: RunStatus.running,
        startedAt: run.startedAt.toUtc().toIso8601String(),
        logPath: run.logFile?.path,
      ),
    );
    if (state.history.length > 200) state.history.removeRange(200, state.history.length);
    // Show it before the disk write, which may wait behind other runs.
    notifyListeners();
    await _save();
  }

  void _finishRun(ActiveRun run, RunOutcome? outcome) {
    run.status = outcome?.status ?? RunStatus.failed;
    run.finishedAt = DateTime.now();
    run.exitCode = outcome?.exitCode;
    run.artifacts
      ..clear()
      ..addAll(outcome?.artifacts ?? const []);
    run.errorHeadline = outcome?.errorHeadline;
    run.errorSuggestion = outcome?.errorSuggestion;
    run.log.flush();
  }

  Future<void> _recordRunFinish(ActiveRun run) async {
    final history = _state().history;
    final index = history.indexWhere((r) => r.id == run.id);
    if (index >= 0) {
      final record = history[index];
      history[index] = record.copyWith(
        status: run.status,
        finishedAt: isoNow(),
        exitCode: run.exitCode,
        artifacts: run.artifacts,
        logPath: run.logFile?.path,
        meta: {
          ...record.meta,
          if (run.errorHeadline != null && run.errorHeadline!.isNotEmpty) 'error': run.errorHeadline!,
          if (run.errorSuggestion != null && run.errorSuggestion!.isNotEmpty)
            'suggestion': run.errorSuggestion!,
        },
      );
    }
    notifyListeners();
    await _save();
  }

  Future<void> _notifyRunFinished(ActiveRun run) async {
    final succeeded = run.status == RunStatus.success;
    final title = succeeded
        ? '${run.title} succeeded'
        : (run.status == RunStatus.cancelled ? '${run.title} cancelled' : '${run.title} failed');
    final body = succeeded
        ? 'Completed in ${formatDuration(run.duration)}'
        : (run.errorHeadline ?? 'Exit code ${run.exitCode ?? '?'}');
    await _notifier(title, body);
  }

  Future<void> Function()? _holdAwake() {
    if (!_state().settingBool(SettingKeys.keepAwakeDuringJobs, fallback: true)) return null;
    return keepAwake.hold();
  }

  /// Run logs are made one at a time, so runs reach the build queue in the
  /// order they were started.
  final Mutex _logOrder = Mutex();

  /// Queues a build, runs [execute] when it gets a slot and records the result.
  Future<void> launch({
    required ProjectConfig project,
    required EnvironmentProfile env,
    required String title,
    required String kind,
    required String lockOwner,
    required BuildOptions options,
    String variant = '',
    required Future<RunOutcome> Function(LogSession session, ActiveRun run, ProjectConfig project)
        execute,
  }) async {
    // Added before the first await, so a second click sees it.
    final run = _prepareRun(title: title, kind: kind, project: project, env: env, variant: variant);
    notifyListeners();
    final LogSession session;
    try {
      session = await _logOrder.run(() => LogService.createBuildLog(run.id));
    } catch (error) {
      _finishRun(run, null);
      run.errorHeadline = 'Could not create the log file';
      run.errorSuggestion = error.toString();
      notifyListeners();
      return;
    }
    run.logFile = session.file;

    void note(String text) {
      session.write(text);
      appendLine(run, text);
    }

    var recorded = false;
    BuildLease? lease;
    Future<void> Function()? allowSleep;
    RunOutcome? outcome;
    try {
      lease = await scheduler.acquire(
        project: project,
        owner: lockOwner,
        limit: () => parallelBuilds,
        oneOnBattery: () => oneBuildOnBattery,
        control: run.control,
        onMessage: note,
      );
      _markRunning(run);
      recorded = true;
      await _recordRunStart(run, project, env);
      allowSleep = _holdAwake();
      outcome = await execute(session, run, lease.project);
      outcome = await lease.collect(outcome, runId: run.id, options: options, log: note);
    } on BuildCancelled {
      note('⏹ Cancelled before it started.');
      outcome = RunOutcome(success: false, cancelled: true, exitCode: -1, duration: Duration.zero);
    } catch (error) {
      note('✗ Unexpected error: $error');
      outcome = RunOutcome(
        success: false,
        cancelled: false,
        exitCode: 1,
        errorHeadline: 'Unexpected error',
        errorSuggestion: error.toString(),
        duration: run.duration,
      );
    } finally {
      await allowSleep?.call();
      // Frees the slot for the next queued run.
      await lease?.release();
    }

    await session.close();
    _finishRun(run, outcome);
    // A run cancelled while queued never started, so it has no history.
    if (!recorded && run.status != RunStatus.cancelled) {
      recorded = true;
      await _recordRunStart(run, project, env);
    }
    if (recorded) {
      await _recordRunFinish(run);
      _onBuildsChanged();
      await _notifyRunFinished(run);
      await _onProjectBuilt(project.id);
    } else {
      notifyListeners();
    }
  }

  /// Runs a scheduled job now, shown in the drawer like any other run.
  Future<void> runJob(ScheduledJob job) async {
    if (isJobPending(job.id)) return;
    ProjectConfig? project;
    for (final candidate in _state().projects) {
      if (candidate.id == job.projectId) {
        project = candidate;
        break;
      }
    }
    if (project == null) return;
    final env = project.environmentById(job.environmentId) ??
        (project.environments.isNotEmpty
            ? project.environments.first
            : EnvironmentProfile.defaults().first);
    final run = _prepareRun(
      title: 'Scheduled build · ${env.label}',
      kind: RunKind.scheduledJob,
      project: project,
      env: env,
      jobId: job.id,
    );
    appendLine(run, '▸ Running ${job.launchAgentLabel} now (${job.describeSchedule()})');
    notifyListeners();
    try {
      final outcome = await JobRunner.run(
        job.id,
        store: store,
        recordId: run.id,
        onLine: (line) => appendLine(run, line.text, stream: line.stream),
        control: run.control,
        notify: true,
        force: true,
        scheduler: scheduler,
        buildService: buildService,
        keepAwake: keepAwake,
        settings: _state,
        mutate: (change) async {
          change(_state());
          notifyListeners();
          await _save();
        },
        onStarted: (logPath) {
          run.logFile = File(logPath);
          _markRunning(run);
        },
      );
      for (final candidate in _state().jobs) {
        if (candidate.id == job.id && candidate.lastLogPath != null) {
          run.logFile = File(candidate.lastLogPath!);
        }
      }
      _finishRun(run, outcome);
      notifyListeners();
      _onBuildsChanged();
      await _onProjectBuilt(project.id);
    } catch (error) {
      appendLine(run, '✗ Unexpected error: $error');
      _finishRun(run, null);
      run.errorHeadline = 'Unexpected error';
      run.errorSuggestion = error.toString();
      notifyListeners();
    }
  }

  void cancelRun(ActiveRun run) {
    if (!run.isPending || run.isCancelling) return;
    if (run.isRunning) {
      appendLine(run, '⏹ Cancelling — stopping the build…');
    }
    run.control?.cancel();
    notifyListeners();
  }

  // --------------------------------------------------------------- log drawer

  void selectRun(ActiveRun run) {
    activeRun = run;
    logDrawerOpen = true;
    notifyListeners();
  }

  Future<void> openHistoryRecord(BuildRecord record) async {
    for (final run in runs) {
      if (run.id == record.id) return selectRun(run);
    }
    final envLabel = _state().activeProject?.environmentById(record.environmentId)?.label ??
        record.environmentId;
    final run = ActiveRun(
      id: record.id,
      title: record.title,
      kind: record.kind,
      status: record.status,
      startedAt: record.startedAtLocal ?? DateTime.now(),
      environmentLabel: envLabel,
      projectId: record.projectId,
    )
      ..finishedAt = record.finishedAtLocal
      ..fromHistory = true
      ..exitCode = record.exitCode
      ..errorHeadline = record.meta['error']
      ..errorSuggestion = record.meta['suggestion'];
    run.artifacts.addAll(record.artifacts);
    final path = record.logPath;
    await _showStoredLog(run, path == null ? null : File(path));
  }

  /// Opens the drawer at once and fills it when the file has been read.
  Future<void> _showStoredLog(ActiveRun run, File? file) async {
    run.logFile = file;
    run.log.loading = file != null;
    selectRun(run);
    if (file == null) return;
    var lines = const <String>[];
    try {
      if (await file.exists()) lines = await LogService.readLogLines(file.path);
    } catch (_) {}
    // Each stored log has its own buffer, so a slow read cannot land in another.
    run.log.load(lines);
  }

  void toggleLogDrawer() {
    logDrawerOpen = !logDrawerOpen;
    notifyListeners();
  }

  /// Opens a standalone log file (e.g. the last log of a scheduled job).
  Future<void> openLogFile(String path, {String title = 'Log', String kind = RunKind.scheduledJob}) async {
    for (final run in runs) {
      if (run.isPending && run.logFile?.path == path) return selectRun(run);
    }
    final run = ActiveRun(
      id: newId(),
      title: title,
      kind: kind,
      status: 'log',
      startedAt: DateTime.now(),
    )
      ..finishedAt = DateTime.now()
      ..fromHistory = true;
    await _showStoredLog(run, File(path));
  }

  /// Takes a finished run's tab off the log drawer; it stays in History.
  void dismissRun(String runId) {
    if (runs.any((run) => run.id == runId && run.isPending)) return;
    runs.removeWhere((run) => run.id == runId);
    if (activeRun?.id == runId) {
      activeRun = runs.lastOrNull;
      if (activeRun == null) logDrawerOpen = false;
    }
    notifyListeners();
  }

  /// Removes a finished run from History, with its log file. Built files stay.
  /// Returns how to put both back, or null if there was nothing to delete.
  /// Throws if the log file cannot be deleted, leaving the run in place.
  Future<Future<void> Function()?> deleteRun(String runId) async {
    if (runs.any((run) => run.id == runId && run.isPending)) return null;
    final record = _state().history.where((r) => r.id == runId).firstOrNull;
    if (record == null) return null;
    final path = record.logPath;
    final file = path == null ? null : File(path);
    Uint8List? contents;
    if (file != null && await file.exists()) {
      contents = await file.readAsBytes();
      await file.delete();
    }
    final index = _state().history.indexWhere((r) => r.id == runId);
    if (index >= 0) _state().history.removeAt(index);
    dismissRun(runId);
    notifyListeners();
    _onBuildsChanged();
    await _save();

    return () async {
      if (file != null && contents != null) {
        await file.parent.create(recursive: true);
        await file.writeAsBytes(contents);
      }
      final history = _state().history;
      if (history.any((r) => r.id == runId)) return;
      history.insert(index.clamp(0, history.length), record);
      notifyListeners();
      _onBuildsChanged();
      await _save();
    };
  }

  /// Closes the drawer and its finished runs; unavailable while any is pending.
  void closeLogDrawer() {
    if (hasPendingRuns) return;
    reset();
    notifyListeners();
  }

  /// Forgets every run without notifying.
  void reset() {
    runs.clear();
    activeRun = null;
    logDrawerOpen = false;
  }
}
