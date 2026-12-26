import 'dart:io';

import '../models/app_state.dart';
import '../models/build_record.dart';
import '../models/environment_profile.dart';
import '../models/models.dart';
import '../models/project_config.dart';
import '../models/scheduled_job.dart';
import '../util/format.dart';
import 'build_service.dart';
import 'log_service.dart';
import 'notification_service.dart';
import 'process_runner.dart';
import 'project_lock.dart';
import 'state_store.dart';

/// Executes a scheduled APK job. Shared by the headless launchd entry point
/// (`--flautima-job`) and the in-app "Run Now" button.
class JobRunner {
  static Future<RunOutcome> run(
    String jobId, {
    StateStore? store,
    LogSink? onLine,
    RunControl? control,
    bool notify = true,
    bool force = false,
    Duration lockWait = const Duration(minutes: 25),
  }) async {
    final stateStore = store ?? StateStore();
    final state = await stateStore.load();

    ScheduledJob? found;
    for (final candidate in state.jobs) {
      if (candidate.id == jobId) {
        found = candidate;
        break;
      }
    }
    if (found == null) {
      return const RunOutcome(
        success: false,
        cancelled: false,
        exitCode: 1,
        errorHeadline: 'Scheduled job not found',
        errorSuggestion: 'It may have been deleted — recreate it from the Scheduler.',
        duration: Duration.zero,
      );
    }
    final job = found;
    if (!job.enabled && !force) {
      return const RunOutcome(
        success: false,
        cancelled: true,
        exitCode: 0,
        errorHeadline: 'Job is disabled',
        errorSuggestion: 'Enable the job in the Scheduler to run it again.',
        duration: Duration.zero,
      );
    }

    ProjectConfig? project;
    for (final candidate in state.projects) {
      if (candidate.id == job.projectId) {
        project = candidate;
        break;
      }
    }
    if (project == null) {
      return const RunOutcome(
        success: false,
        cancelled: false,
        exitCode: 1,
        errorHeadline: 'Project not found',
        errorSuggestion: 'The project for this job was removed — delete the job and re-add the project.',
        duration: Duration.zero,
      );
    }
    final activeProject = project;
    final env = activeProject.environmentById(job.environmentId) ??
        (activeProject.environments.isNotEmpty
            ? activeProject.environments.first
            : EnvironmentProfile.defaults().first);

    final recordId = newId();
    final logSession = await LogService.createJobLog(job.id);
    final stopwatch = Stopwatch()..start();

    void emit(String text) {
      logSession.write(text);
      onLine?.call(LogLine(text, stream: 'system'));
    }

    emit('Flautima scheduled job ${job.id}');
    emit('▸ Project ${activeProject.name} · environment ${env.label} · ${job.describeSchedule()}');
    emit('▸ Build options: ${job.buildOptions.summary}');

    await _mutateState(stateStore, (current) {
      final index = current.jobs.indexWhere((j) => j.id == job.id);
      if (index >= 0) {
        current.jobs[index] = current.jobs[index].copyWith(
          lastStatus: JobStatus.running,
          lastRunAt: isoNow(),
        );
      }
      current.history.insert(
        0,
        BuildRecord(
          id: recordId,
          projectId: activeProject.id,
          environmentId: env.id,
          kind: RunKind.scheduledJob,
          title: 'Scheduled build · ${env.label}',
          status: RunStatus.running,
          startedAt: isoNow(),
          logPath: logSession.file.path,
        ),
      );
      if (current.history.length > 200) {
        current.history.removeRange(200, current.history.length);
      }
    });

    ProjectLock? lock;
    Process? caffeinate;
    try {
      try {
        lock = await ProjectLock.acquire(
          activeProject.id,
          owner: 'Scheduled job (${env.label})',
          wait: lockWait,
          poll: const Duration(seconds: 5),
        );
      } on ProjectLockException catch (error) {
        emit('✗ ${error.message}');
        await logSession.close();
        await _finalize(
          stateStore,
          job,
          recordId,
          status: JobStatus.failed,
          exitCode: 1,
          durationMs: stopwatch.elapsedMilliseconds,
          logPath: logSession.file.path,
          artifacts: const [],
          headline: 'Project is busy',
          suggestion: error.message,
        );
        if (notify) {
          await NotificationService.notify(
            'Scheduled build failed',
            '${activeProject.name} · ${env.label} — another task is still running',
          );
        }
        return RunOutcome(
          success: false,
          cancelled: false,
          exitCode: 1,
          errorHeadline: 'Project is busy',
          errorSuggestion: error.message,
          duration: stopwatch.elapsed,
        );
      }

      // Keep the Mac awake for the duration of the build (PRD §2 hint).
      if (Platform.isMacOS) {
        try {
          caffeinate = await Process.start('/usr/bin/caffeinate', ['-i', '-m', '-s']);
        } catch (_) {}
      }

      final outcome = await BuildService().buildApk(
        project: activeProject,
        env: env,
        options: job.buildOptions,
        log: logSession,
        onLine: onLine,
        control: control,
      );
      await logSession.close();

      final status = outcome.cancelled
          ? JobStatus.cancelled
          : (outcome.success ? JobStatus.success : JobStatus.failed);
      await _finalize(
        stateStore,
        job,
        recordId,
        status: status,
        exitCode: outcome.exitCode,
        durationMs: outcome.duration.inMilliseconds,
        logPath: logSession.file.path,
        artifacts: outcome.artifacts,
        headline: outcome.errorHeadline,
        suggestion: outcome.errorSuggestion,
      );
      await LogService.rotateJobLogs(job.id);

      if (notify) {
        final title = outcome.success
            ? 'Scheduled build succeeded'
            : (outcome.cancelled ? 'Scheduled build cancelled' : 'Scheduled build failed');
        final body = outcome.success
            ? '${activeProject.name} · ${env.label} · APK ready in ${formatDuration(outcome.duration)}'
            : '${activeProject.name} · ${env.label} · ${outcome.errorHeadline ?? 'exit code ${outcome.exitCode}'}';
        await NotificationService.notify(title, body);
      }
      return outcome;
    } catch (error) {
      emit('✗ Unexpected error: $error');
      try {
        await logSession.close();
      } catch (_) {}
      await _finalize(
        stateStore,
        job,
        recordId,
        status: JobStatus.failed,
        exitCode: 1,
        durationMs: stopwatch.elapsedMilliseconds,
        logPath: logSession.file.path,
        artifacts: const [],
        headline: 'Unexpected error',
        suggestion: error.toString(),
      );
      if (notify) {
        await NotificationService.notify(
          'Scheduled build failed',
          '${activeProject.name} · ${env.label} — $error',
        );
      }
      return RunOutcome(
        success: false,
        cancelled: false,
        exitCode: 1,
        errorHeadline: 'Unexpected error',
        errorSuggestion: error.toString(),
        duration: stopwatch.elapsed,
      );
    } finally {
      caffeinate?.kill();
      await lock?.release();
    }
  }

  static Future<void> _finalize(
    StateStore store,
    ScheduledJob job,
    String recordId, {
    required String status,
    required int exitCode,
    required int durationMs,
    required String logPath,
    required List<String> artifacts,
    String? headline,
    String? suggestion,
  }) async {
    await _mutateState(store, (state) {
      final index = state.jobs.indexWhere((j) => j.id == job.id);
      if (index >= 0) {
        final current = state.jobs[index];
        final disableOneOff = current.scheduleType == ScheduleType.oneoff && status == JobStatus.success;
        state.jobs[index] = current.copyWith(
          lastStatus: status,
          lastExitCode: exitCode,
          lastDurationMs: durationMs,
          lastLogPath: logPath,
          enabled: disableOneOff ? false : current.enabled,
        );
      }
      final recordIndex = state.history.indexWhere((r) => r.id == recordId);
      if (recordIndex >= 0) {
        final record = state.history[recordIndex];
        state.history[recordIndex] = record.copyWith(
          status: status == JobStatus.cancelled
              ? RunStatus.cancelled
              : (status == JobStatus.success ? RunStatus.success : RunStatus.failed),
          finishedAt: isoNow(),
          exitCode: exitCode,
          artifacts: artifacts,
          logPath: logPath,
          meta: {
            ...record.meta,
            if (headline != null && headline.isNotEmpty) 'error': headline,
            if (suggestion != null && suggestion.isNotEmpty) 'suggestion': suggestion,
          },
        );
      }
    });
  }

  /// Serialises read-modify-write cycles on `state.json` so a headless job and
  /// the GUI never overwrite each other's updates.
  static Future<void> _mutateState(
    StateStore store,
    void Function(AppState state) mutate,
  ) async {
    ProjectLock? lock;
    try {
      lock = await ProjectLock.acquire(
        'state',
        owner: 'state-writer',
        wait: const Duration(seconds: 30),
        poll: const Duration(milliseconds: 150),
      );
    } on ProjectLockException {
      // Best effort: continue unlocked rather than lose the result.
    }
    try {
      final state = await store.load();
      mutate(state);
      await store.save(state);
    } finally {
      await lock?.release();
    }
  }
}
