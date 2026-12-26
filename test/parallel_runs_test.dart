import 'dart:async';
import 'dart:io';

import 'package:flautima/core/app_controller.dart';
import 'package:flautima/core/app_paths.dart';
import 'package:flautima/models/app_state.dart';
import 'package:flautima/models/build_options.dart';
import 'package:flautima/models/build_record.dart';
import 'package:flautima/models/environment_profile.dart';
import 'package:flautima/models/project_config.dart';
import 'package:flautima/models/scheduled_job.dart';
import 'package:flautima/services/build_scheduler.dart';
import 'package:flautima/services/build_service.dart';
import 'package:flautima/services/keep_awake.dart';
import 'package:flautima/services/keychain_service.dart';
import 'package:flautima/services/log_service.dart';
import 'package:flautima/services/process_runner.dart';
import 'package:flautima/services/project_inspector.dart';
import 'package:flautima/services/shell_env.dart';
import 'package:flautima/services/state_store.dart';
import 'package:flutter_test/flutter_test.dart';

class _Build {
  _Build(this.path, this.environment, this.control, this.onLine);

  final String path;
  final String environment;
  final RunControl? control;
  final LogSink? onLine;
  final Completer<RunOutcome> done = Completer<RunOutcome>();

  /// Writes an APK into the folder the build ran in, then succeeds.
  void succeed() {
    final apk = File('$path/build/app/outputs/flutter-apk/app-$environment.apk')
      ..createSync(recursive: true)
      ..writeAsStringSync(environment);
    done.complete(RunOutcome(
      success: true,
      cancelled: false,
      exitCode: 0,
      artifacts: [apk.path],
      duration: const Duration(seconds: 1),
    ));
  }
}

/// Builds that run until the test finishes them.
class _FakeBuildService extends BuildService {
  final List<_Build> builds = [];

  @override
  Future<RunOutcome> buildApk({
    required ProjectConfig project,
    required EnvironmentProfile env,
    required BuildOptions options,
    required LogSession log,
    LogSink? onLine,
    RunControl? control,
  }) {
    final build = _Build(project.path, env.id, control, onLine);
    builds.add(build);
    control?.onCancel(() {
      if (build.done.isCompleted) return;
      build.done.complete(
          const RunOutcome(success: false, cancelled: true, exitCode: -1, duration: Duration.zero));
    });
    return build.done.future;
  }
}

Future<void> until(bool Function() condition) async {
  final deadline = DateTime.now().add(const Duration(seconds: 10));
  while (!condition()) {
    if (DateTime.now().isAfter(deadline)) fail('Condition was never met');
    await Future<void>.delayed(const Duration(milliseconds: 10));
  }
}

void main() {
  late Directory temp;
  late StateStore store;
  late _FakeBuildService builds;
  late AppController controller;
  late ProjectConfig project;
  var versionChecks = 0;

  setUp(() async {
    temp = Directory.systemTemp.createTempSync('flautima_parallel_');
    AppPaths.homeOverride = temp.path;
    ShellEnvironment.overrideForTest({'PATH': '/usr/bin:/bin', 'HOME': temp.path});
    final root = '${temp.path}/code/demo';
    File('$root/pubspec.yaml')
      ..createSync(recursive: true)
      ..writeAsStringSync('name: demo\nversion: 1.0.0+1\n');
    Directory('$root/lib').createSync();
    project = ProjectConfig.create(name: 'demo', path: root);
    store = StateStore(rootPath: AppPaths.appSupport);
    builds = _FakeBuildService();
    versionChecks = 0;
    controller = AppController(
      store: store,
      keychain: InMemoryKeychain(),
      buildService: builds,
      scheduler: BuildScheduler(
        onBattery: () async => false,
        poll: const Duration(milliseconds: 20),
      ),
      keepAwake: KeepAwake(spawn: (_) => Process.start('/bin/sleep', ['30'])),
      inspectFvm: (_) async {
        versionChecks++;
        return const FvmInfo(fvmInstalled: false);
      },
      notifier: (_, _) async {},
    );
    controller.state = AppState(
      onboardingComplete: true,
      projects: [project],
      activeProjectId: project.id,
    );
    controller.ready = true;
  });

  tearDown(() async {
    controller.dispose();
    await Future<void>.delayed(const Duration(milliseconds: 50));
    ShellEnvironment.resetCache();
    AppPaths.homeOverride = null;
    temp.deleteSync(recursive: true);
  });

  /// Wrapped in a record so awaiting [start] does not wait for the build.
  Future<({Future<void> done})> start(String environment) async {
    await controller.selectEnvironment(environment);
    return (done: controller.startApkBuild(const BuildOptions()));
  }

  List<String> statuses() => controller.runs.map((run) => run.status).toList();

  test('builds of one project run together and the third is queued', () async {
    final development = await start('development');
    final staging = await start('staging');
    final production = await start('production');
    await until(() => builds.builds.length == 2);

    expect(statuses(), ['running', 'running', 'queued']);
    final [first, second] = builds.builds;
    expect({first.path, second.path}, hasLength(2), reason: 'each needs its own folder');
    expect([first.path, second.path], contains(project.path));
    expect(controller.state.history, hasLength(2), reason: 'a queued run has no history yet');

    first.succeed();
    await until(() => builds.builds.length == 3);
    second.succeed();
    builds.builds.last.succeed();
    await Future.wait([development.done, staging.done, production.done]);

    expect(statuses(), ['success', 'success', 'success']);
    final saved = (await store.load()).history;
    expect(saved.map((r) => r.status), everyElement(RunStatus.success));
    expect(saved, hasLength(3));
    for (final record in saved) {
      expect(record.artifacts.single, startsWith(project.path));
      expect(File(record.artifacts.single).existsSync(), isTrue, reason: record.title);
    }
    expect(Directory('${AppPaths.workspacesDir}/${project.id}').listSync(), isEmpty);
  });

  test('only the identical build is blocked, and editing the version waits', () async {
    final run = await start('development');
    await controller.startApkBuild(const BuildOptions());
    expect(controller.runs, hasLength(1));
    expect(await controller.setAppVersion('1.0.1', 2), contains('Wait'));

    controller.closeLogDrawer();
    expect(controller.runs, hasLength(1), reason: 'the drawer stays while a run is pending');

    await until(() => builds.builds.length == 1);
    builds.builds.single.succeed();
    await run.done;
    controller.closeLogDrawer();
    expect(controller.runs, isEmpty);
  });

  test('cancelling a queued run leaves no history and others finish', () async {
    controller.state.settings[SettingKeys.maxParallelBuilds] = '1';
    final development = await start('development');
    final staging = await start('staging');
    await until(() => builds.builds.length == 1);

    controller.cancelRun(controller.runs.last);
    await staging.done;
    builds.builds.single.succeed();
    await development.done;

    expect(statuses(), ['success', 'cancelled']);
    expect(builds.builds, hasLength(1));
    expect(controller.state.history, hasLength(1));
  });

  test('a build that throws frees its slot', () async {
    controller.state.settings[SettingKeys.maxParallelBuilds] = '1';
    final development = await start('development');
    final staging = await start('staging');
    await until(() => builds.builds.length == 1);

    builds.builds.first.done.completeError(StateError('boom'));
    await until(() => builds.builds.length == 2);
    builds.builds.last.succeed();
    await Future.wait([development.done, staging.done]);

    expect(statuses(), ['failed', 'success']);
  });

  test('new output does not rebuild the app, and history opens during a build', () async {
    final run = await start('development');
    await until(() => builds.builds.length == 1);
    await Future<void>.delayed(const Duration(milliseconds: 300));

    var appChanges = 0;
    var logChanges = 0;
    controller.addListener(() => appChanges++);
    final live = controller.runs.single;
    live.log.addListener(() => logChanges++);
    for (var i = 0; i < 50; i++) {
      builds.builds.single.onLine!(LogLine('line $i'));
    }
    await Future<void>.delayed(const Duration(milliseconds: 400));
    expect(appChanges, 0);
    expect(logChanges, 1, reason: 'lines are drawn in one batch');

    final older = File('${temp.path}/older.log')..writeAsStringSync('old one\nold two');
    final newer = File('${temp.path}/newer.log')..writeAsStringSync('new one');
    BuildRecord record(String id, File log) => BuildRecord(
          id: id,
          projectId: project.id,
          environmentId: 'development',
          kind: RunKind.apk,
          title: id,
          status: RunStatus.success,
          startedAt: DateTime.now().toIso8601String(),
          logPath: log.path,
        );
    final first = controller.openHistoryRecord(record('older', older));
    expect(controller.activeRun!.log.loading, isTrue, reason: 'the panel opens before the read');
    final second = controller.openHistoryRecord(record('newer', newer));
    await Future.wait([first, second]);
    expect(controller.activeRun!.lines.map((l) => l.text), ['new one']);

    // The running build's own record goes back to its live tab.
    await controller.openHistoryRecord(controller.state.history.single);
    expect(controller.activeRun, same(live));

    builds.builds.single.succeed();
    await run.done;
  });

  test('Run Now alongside a manual build keeps both records', () async {
    final job = ScheduledJob.create(
      projectId: project.id,
      environmentId: 'staging',
      scheduleType: ScheduleType.calendar,
      spec: const {'hour': 3, 'minute': 0},
    );
    controller.state.jobs.add(job);
    await store.save(controller.state);

    final manual = await start('development');
    final scheduled = controller.runJobNow(job);
    await until(() => builds.builds.length == 2);
    await controller.runJobNow(job);
    expect(controller.runs, hasLength(2), reason: 'the same job cannot start twice');
    expect(statuses(), ['running', 'running']);

    builds.builds.last.succeed();
    await scheduled;
    builds.builds.first.succeed();
    await manual.done;

    final saved = await store.load();
    expect(saved.history.map((r) => r.status), [RunStatus.success, RunStatus.success]);
    expect(saved.history.map((r) => r.id), containsAll(controller.runs.map((r) => r.id)));
  });

  test('the Flutter version is asked once until Refresh', () async {
    await controller.refreshInspection();
    await controller.refreshInspection();
    expect(versionChecks, 1);

    await controller.refreshInspection(force: true);
    expect(versionChecks, 2);
  });
}
