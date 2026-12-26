import 'dart:io';

import 'package:flautima/models/app_state.dart';
import 'package:flautima/models/build_options.dart';
import 'package:flautima/models/models.dart';
import 'package:flautima/models/project_config.dart';
import 'package:flautima/models/scheduled_job.dart';
import 'package:flautima/services/state_store.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  late Directory temp;
  late StateStore store;

  setUp(() async {
    temp = await Directory.systemTemp.createTemp('flautima_state_');
    store = StateStore(rootPath: temp.path);
  });

  tearDown(() async {
    if (await temp.exists()) await temp.delete(recursive: true);
  });

  test('load returns an empty state when nothing was saved', () async {
    final state = await store.load();
    expect(state.projects, isEmpty);
    expect(state.onboardingStep, OnboardingStep.intro);
    expect(state.onboardingComplete, isFalse);
  });

  test('save + load round-trips projects, settings and jobs', () async {
    final project = ProjectConfig.create(
      name: 'demo',
      path: '/tmp/demo',
      pinnedFlutterVersion: '3.24.5',
    );
    final job = ScheduledJob.create(
      projectId: project.id,
      environmentId: 'staging',
      scheduleType: ScheduleType.calendar,
      spec: {'weekday': 2, 'hour': 7, 'minute': 45},
      buildOptions: const BuildOptions(mode: 'profile', splitPerAbi: true),
    );
    final state = AppState(
      onboardingComplete: true,
      onboardingStep: OnboardingStep.done,
      projects: [project],
      activeProjectId: project.id,
      selectedEnvironment: {project.id: 'staging'},
      jobs: [job],
      settings: {'ideCommand': 'code', 'gitGraphLimit': '25'},
    );

    await store.save(state);

    // Atomic write leaves no tmp file behind.
    expect(File('${store.stateFile.path}.tmp').existsSync(), isFalse);

    final loaded = await store.load();
    expect(loaded.onboardingComplete, isTrue);
    expect(loaded.onboardingStep, OnboardingStep.done);
    expect(loaded.activeProjectId, project.id);
    expect(loaded.selectedEnvironment[project.id], 'staging');
    expect(loaded.settings['ideCommand'], 'code');
    expect(loaded.settingInt('gitGraphLimit', fallback: 0), 25);

    final loadedProject = loaded.projects.single;
    expect(loadedProject.name, 'demo');
    expect(loadedProject.pinnedFlutterVersion, '3.24.5');
    expect(loadedProject.environments.map((e) => e.id), ['development', 'staging', 'production']);

    final loadedJob = loaded.jobs.single;
    expect(loadedJob.id, job.id);
    expect(loadedJob.scheduleType, ScheduleType.calendar);
    expect(loadedJob.cronOrCalendarSpec, {'weekday': 2, 'hour': 7, 'minute': 45});
    expect(loadedJob.launchAgentLabel, 'com.flautima.job.${job.id}');
    expect(loadedJob.buildOptions.mode, 'profile');
    expect(loadedJob.buildOptions.splitPerAbi, isTrue);
  });

  test('corrupt state is backed up as .corrupt and replaced with a default', () async {
    await temp.create(recursive: true);
    await store.stateFile.writeAsString('{not valid json');

    final loaded = await store.load();
    expect(loaded.projects, isEmpty);
    final backup = File('${store.stateFile.path}.corrupt');
    expect(backup.existsSync(), isTrue);
    expect(backup.readAsStringSync(), '{not valid json');
  });

  test('non-object json and empty files fall back to defaults', () async {
    await temp.create(recursive: true);
    await store.stateFile.writeAsString('[]');
    expect((await store.load()).projects, isEmpty);

    await store.stateFile.writeAsString('   ');
    expect((await store.load()).projects, isEmpty);
  });
}
