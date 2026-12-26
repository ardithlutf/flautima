import 'dart:io';

import 'package:flautima/core/app_controller.dart';
import 'package:flautima/core/app_paths.dart';
import 'package:flautima/models/app_state.dart';
import 'package:flautima/models/build_record.dart';
import 'package:flautima/models/models.dart';
import 'package:flautima/models/project_config.dart';
import 'package:flautima/models/scheduled_job.dart';
import 'package:flautima/services/keychain_service.dart';
import 'package:flautima/services/state_store.dart';
import 'package:flautima/services/uninstall_service.dart';
import 'package:flutter_test/flutter_test.dart';

/// In-memory store so the controller never reads the real state folder.
class _MemoryStore extends StateStore {
  _MemoryStore(this._state) : super(rootPath: '/tmp/flautima_controller_test');

  AppState _state;

  @override
  Future<AppState> load() async => _state;

  @override
  Future<void> save(AppState state) async {
    _state = state;
  }
}

void main() {
  late Directory temp;
  late InMemoryKeychain keychain;

  setUp(() async {
    temp = await Directory.systemTemp.createTemp('flautima_uninstall_ctrl_');
    AppPaths.homeOverride = temp.path;
    keychain = InMemoryKeychain();
  });

  tearDown(() async {
    AppPaths.homeOverride = null;
    if (await temp.exists()) await temp.delete(recursive: true);
  });

  AppController buildController() {
    final project = ProjectConfig.create(name: 'demo', path: '${temp.path}/project');
    final job = ScheduledJob.create(
      projectId: project.id,
      environmentId: 'staging',
      scheduleType: ScheduleType.calendar,
      spec: const {'hour': 4, 'minute': 0},
    );
    final seeded = AppState(
      tutorialSeen: true,
      onboardingComplete: true,
      onboardingStep: OnboardingStep.preflight,
      projects: [project],
      activeProjectId: project.id,
      jobs: [job],
    );
    final controller = AppController(store: _MemoryStore(seeded), keychain: keychain);
    controller.state = seeded;
    controller.ready = true;
    return controller;
  }

  test('uninstallFlautima wipes disk data and resets the app to a fresh install', () async {
    final controller = buildController();
    final project = controller.state.projects.single;
    final jobId = controller.state.jobs.single.id;

    // Disk artifacts as the running app would have written them.
    await StateStore(rootPath: AppPaths.appSupport).save(controller.state);
    Directory(AppPaths.jobLogDir(jobId)).createSync(recursive: true);
    File('${AppPaths.jobLogDir(jobId)}/run.log').writeAsStringSync('log');
    Directory(AppPaths.launchAgentsDir).createSync(recursive: true);
    final plist = File('${AppPaths.launchAgentsDir}/com.flautima.job.$jobId.plist');
    plist.writeAsStringSync('<plist/>');
    await controller.savePlayJson(
      '{"type":"service_account","client_email":"a@b.c","private_key":"-----BEGIN PRIVATE KEY-----\\nabc\\n-----END PRIVATE KEY-----"}',
    );
    expect(controller.hasPlayJson, isTrue);

    var notifications = 0;
    controller.addListener(() => notifications++);
    final steps = <UninstallStep>[];

    final report = await controller.uninstallFlautima(onStep: steps.add);

    expect(report.ok, isTrue, reason: report.failures.map((s) => '${s.title}: ${s.detail}').join('\n'));
    expect(steps, isNotEmpty);
    expect(notifications, greaterThan(0));

    // Fresh-install state in memory, nothing persisted again.
    expect(controller.state.projects, isEmpty);
    expect(controller.state.jobs, isEmpty);
    expect(controller.state.onboardingComplete, isFalse);
    expect(controller.state.onboardingStep, OnboardingStep.intro);
    expect(controller.inspection, isNull);
    expect(controller.activeRun, isNull);
    expect(controller.hasPlayJson, isFalse);
    expect(controller.hasAscKey, isFalse);

    // Disk artifacts are gone and nothing re-created the state folder.
    expect(Directory(AppPaths.appSupport).existsSync(), isFalse);
    expect(Directory(AppPaths.logsRoot).existsSync(), isFalse);
    expect(plist.existsSync(), isFalse);
    expect(await keychain.getSecret('com.flautima.play.${project.id}', 'service-account-json'), isNull);
  });

  test('refuses to uninstall while a build or upload is running', () async {
    final controller = buildController();
    await StateStore(rootPath: AppPaths.appSupport).save(controller.state);
    controller.activeRun = ActiveRun(
      id: 'run-1',
      title: 'Build APK',
      kind: RunKind.apk,
      status: RunStatus.running,
      startedAt: DateTime.now(),
    );

    final blocked = await controller.uninstallFlautima();
    expect(blocked.ok, isFalse);
    expect(blocked.steps.single.detail, contains('still running'));
    expect(controller.state.projects, hasLength(1));
    expect(Directory(AppPaths.appSupport).existsSync(), isTrue);

    // Once the run finishes the uninstall goes through.
    controller.activeRun!.status = RunStatus.success;
    final report = await controller.uninstallFlautima();
    expect(report.ok, isTrue);
    expect(controller.state.projects, isEmpty);
    expect(Directory(AppPaths.appSupport).existsSync(), isFalse);
  });

  test('forwards the app-bundle option to the service', () async {
    final controller = buildController();
    final bundle = Directory('${temp.path}/Applications/Flautima.app')..createSync(recursive: true);
    final trashed = <String>[];

    final report = await controller.uninstallFlautima(
      moveAppBundleToTrash: true,
      appBundlePath: bundle.path,
      trash: (path) async {
        trashed.add(path);
        await Directory(path).delete(recursive: true);
        return true;
      },
    );

    expect(report.ok, isTrue);
    expect(trashed, [bundle.path]);
    expect(bundle.existsSync(), isFalse);
  });
}
