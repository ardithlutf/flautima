import 'dart:io';

import 'package:flautima/core/app_paths.dart';
import 'package:flautima/models/app_state.dart';
import 'package:flautima/models/build_options.dart';
import 'package:flautima/models/build_record.dart';
import 'package:flautima/models/environment_profile.dart';
import 'package:flautima/models/project_config.dart';
import 'package:flautima/models/scheduled_job.dart';
import 'package:flautima/services/job_runner.dart';
import 'package:flautima/services/process_runner.dart';
import 'package:flautima/services/state_store.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  late Directory temp;
  late StateStore store;

  setUp(() async {
    temp = await Directory.systemTemp.createTemp('flautima_job_');
    AppPaths.homeOverride = temp.path;
    store = StateStore(rootPath: '${temp.path}/Library/Application Support/Flautima');
  });

  tearDown(() async {
    AppPaths.homeOverride = null;
    if (await temp.exists()) await temp.delete(recursive: true);
  });

  ProjectConfig projectAt(String path) => ProjectConfig(
        id: 'p1',
        name: 'demo',
        path: path,
        environments: [
          const EnvironmentProfile(id: 'development', label: 'Development'),
        ],
      );

  Future<ScheduledJob> seed({bool enabled = true, String? projectPath}) async {
    final project = projectAt(projectPath ?? '${temp.path}/does-not-exist');
    final job = ScheduledJob(
      id: 'job-1',
      projectId: project.id,
      environmentId: 'development',
      enabled: enabled,
      scheduleType: ScheduleType.calendar,
      cronOrCalendarSpec: const {'hour': 3, 'minute': 0},
      launchAgentLabel: ScheduledJob.labelFor('job-1'),
      buildOptions: const BuildOptions(),
    );
    await store.save(AppState(
      projects: [project],
      activeProjectId: project.id,
      jobs: [job],
    ));
    return job;
  }

  test('unknown job ids fail fast without touching state', () async {
    final outcome = await JobRunner.run('missing', store: store, notify: false);
    expect(outcome.success, isFalse);
    expect(outcome.exitCode, 1);
    expect(outcome.errorHeadline, 'Scheduled job not found');
    expect((await store.load()).history, isEmpty);
  });

  test('disabled jobs are skipped unless forced', () async {
    await seed(enabled: false);
    final outcome = await JobRunner.run('job-1', store: store, notify: false);
    expect(outcome.cancelled, isTrue);
    expect(outcome.errorHeadline, 'Job is disabled');
    final state = await store.load();
    expect(state.history, isEmpty);
    expect(state.jobs.single.lastStatus, JobStatus.never);
  });

  test('job whose project was removed reports a clear error', () async {
    final job = await seed();
    final state = await store.load();
    state.projects.clear();
    await store.save(state);

    final outcome = await JobRunner.run(job.id, store: store, notify: false);
    expect(outcome.success, isFalse);
    expect(outcome.errorHeadline, 'Project not found');
  });

  test('a run records the log, history entry and failure status', () async {
    final job = await seed();
    final lines = <LogLine>[];
    final outcome = await JobRunner.run(
      job.id,
      store: store,
      notify: false,
      lockWait: Duration.zero,
      force: true,
      onLine: lines.add,
    );

    // The project directory does not exist, so the build fails immediately.
    expect(outcome.success, isFalse);
    expect(outcome.exitCode, isNot(0));

    final state = await store.load();
    final updated = state.jobs.single;
    expect(updated.lastStatus, JobStatus.failed);
    expect(updated.lastRunAt, isNotNull);
    expect(updated.lastLogPath, isNotNull);
    expect(updated.enabled, isTrue, reason: 'failed runs must not disable the job');

    final record = state.history.single;
    expect(record.kind, RunKind.scheduledJob);
    expect(record.status, RunStatus.failed);
    expect(record.finishedAt, isNotNull);
    expect(record.logPath, updated.lastLogPath);

    final logFile = File(updated.lastLogPath!);
    expect(logFile.existsSync(), isTrue);
    expect(logFile.path, startsWith('${temp.path}/Library/Logs/Flautima/jobs/job-1/'));
    final log = logFile.readAsStringSync();
    expect(log, contains('Flautima scheduled job job-1'));
    expect(log, contains('Daily at 03:00'));
    expect(log, contains('Build options: release'));

    // Lines were streamed to the in-app sink as well.
    expect(lines.map((l) => l.text).join('\n'), contains('Flautima scheduled job job-1'));

    // The lock must be released even on failure.
    expect(File('${AppPaths.locksDir}/p1.lock').existsSync(), isFalse);
    expect(File('${AppPaths.locksDir}/state.lock').existsSync(), isFalse);
  });
}
