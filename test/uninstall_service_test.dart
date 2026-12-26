import 'dart:convert';
import 'dart:io';

import 'package:flautima/core/app_paths.dart';
import 'package:flautima/models/app_state.dart';
import 'package:flautima/models/project_config.dart';
import 'package:flautima/models/scheduled_job.dart';
import 'package:flautima/services/credential_service.dart';
import 'package:flautima/services/keychain_service.dart';
import 'package:flautima/services/launchd_service.dart';
import 'package:flautima/services/state_store.dart';
import 'package:flautima/services/uninstall_service.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  late Directory temp;
  late InMemoryKeychain keychain;
  late CredentialService credentials;

  setUp(() async {
    temp = await Directory.systemTemp.createTemp('flautima_uninstall_');
    AppPaths.homeOverride = temp.path;
    keychain = InMemoryKeychain();
    credentials = CredentialService(keychain: keychain);
  });

  tearDown(() async {
    AppPaths.homeOverride = null;
    if (await temp.exists()) await temp.delete(recursive: true);
  });

  ProjectConfig makeProject() => ProjectConfig.create(name: 'demo', path: '${temp.path}/project');

  /// Creates every artifact an uninstall has to remove, plus a few controls
  /// that must survive.
  Future<(AppState, ProjectConfig, ScheduledJob)> seed() async {
    final project = makeProject();
    final job = ScheduledJob.create(
      projectId: project.id,
      environmentId: 'staging',
      scheduleType: ScheduleType.calendar,
      spec: const {'hour': 4, 'minute': 0},
    );
    final state = AppState(
      onboardingComplete: true,
      projects: [project],
      activeProjectId: project.id,
      jobs: [job],
    );

    // State file
    await StateStore(rootPath: AppPaths.appSupport).save(state);

    // Keychain secrets
    await credentials.savePlayJson(
      project.id,
      jsonEncode({
        'type': 'service_account',
        'client_email': 'deploy@demo.iam.gserviceaccount.com',
        'private_key': '-----BEGIN PRIVATE KEY-----\nabc\n-----END PRIVATE KEY-----\n',
      }),
    );
    await credentials.saveAsc(
      project.id,
      const AscCredentials(
        keyId: 'ABC123',
        issuerId: 'issuer',
        p8Content: '-----BEGIN PRIVATE KEY-----\nabc\n-----END PRIVATE KEY-----\n',
      ),
    );
    final staging = project.environments.firstWhere((env) => env.id == 'staging');
    await credentials.saveKeystorePassword(staging, 'keystore-pass');

    // Logs
    Directory(AppPaths.jobLogDir(job.id)).createSync(recursive: true);
    File('${AppPaths.jobLogDir(job.id)}/20260101-040000.log').writeAsStringSync('job log');
    Directory(AppPaths.buildsLogsDir).createSync(recursive: true);
    File(AppPaths.buildLogFile('run-1')).writeAsStringSync('build log');
    Directory(AppPaths.jobLogDir('orphan-job')).createSync(recursive: true);
    File('${AppPaths.jobLogDir('orphan-job')}/old.log').writeAsStringSync('orphan');

    // LaunchAgents: one for the job, one orphan, one belonging to someone else
    Directory(AppPaths.launchAgentsDir).createSync(recursive: true);
    File(LaunchdService.plistPath(job)).writeAsStringSync('<plist/>');
    File('${AppPaths.launchAgentsDir}/com.flautima.job.orphan.plist').writeAsStringSync('<plist/>');
    File('${AppPaths.launchAgentsDir}/com.example.other.plist').writeAsStringSync('<plist/>');

    // Caches / preferences / saved state
    Directory(AppPaths.cachesDir).createSync(recursive: true);
    File('${AppPaths.cachesDir}/cache.db').writeAsStringSync('cache');
    Directory('${temp.path}/Library/Preferences').createSync(recursive: true);
    File(AppPaths.preferencesFile).writeAsStringSync('prefs');
    Directory(AppPaths.savedStateDir).createSync(recursive: true);
    Directory(AppPaths.httpStoragesDir).createSync(recursive: true);

    // The user's project must never be touched
    Directory('${project.path}/lib').createSync(recursive: true);
    File('${project.path}/pubspec.yaml').writeAsStringSync('name: demo\n');
    File('${project.path}/lib/main_development.dart').writeAsStringSync('void main() {}\n');

    return (state, project, job);
  }

  test('removes agents, keychain, state, logs and caches but leaves the project alone', () async {
    final (state, project, job) = await seed();
    final observed = <UninstallStep>[];
    final report = await UninstallService.run(
      state: state,
      keychain: keychain,
      onStep: observed.add,
    );

    expect(report.steps.map((s) => s.title).toList(), UninstallService.stepTitles.take(5).toList());
    expect(observed.length, 5);
    expect(report.ok, isTrue, reason: report.failures.map((s) => '${s.title}: ${s.detail}').join('\n'));

    // LaunchAgents: job plist + orphan gone, unrelated agent untouched.
    expect(File(LaunchdService.plistPath(job)).existsSync(), isFalse);
    expect(File('${AppPaths.launchAgentsDir}/com.flautima.job.orphan.plist').existsSync(), isFalse);
    expect(File('${AppPaths.launchAgentsDir}/com.example.other.plist').existsSync(), isTrue);
    expect(report.steps[0].removedCount, 2);

    // Keychain: all records referenced by the state are gone.
    expect(await credentials.hasPlayJson(project.id), isFalse);
    expect(await credentials.hasAsc(project.id), isFalse);
    expect(
      await credentials.hasKeystorePassword(project.environments.firstWhere((e) => e.id == 'staging')),
      isFalse,
    );
    expect(report.steps[1].removedCount, 3); // play.<id>, asc.<id>, signing.staging

    // State, logs, caches/preferences/saved state are gone.
    expect(Directory(AppPaths.appSupport).existsSync(), isFalse);
    expect(Directory(AppPaths.logsRoot).existsSync(), isFalse);
    expect(Directory(AppPaths.cachesDir).existsSync(), isFalse);
    expect(File(AppPaths.preferencesFile).existsSync(), isFalse);
    expect(Directory(AppPaths.savedStateDir).existsSync(), isFalse);
    expect(Directory(AppPaths.httpStoragesDir).existsSync(), isFalse);
    expect(report.steps[2].removedCount, 1);
    expect(report.steps[3].removedCount, 1);
    expect(report.steps[4].removedCount, 4);

    // User project intact.
    expect(File('${project.path}/pubspec.yaml').existsSync(), isTrue);
    expect(File('${project.path}/lib/main_development.dart').existsSync(), isTrue);
  });

  test('is a no-op when nothing was ever stored', () async {
    final report = await UninstallService.run(state: AppState(), keychain: keychain);
    expect(report.ok, isTrue);
    expect(report.removedCount, 0);
    expect(report.steps.every((s) => s.detail.contains('No ') || s.detail.contains('Nothing')), isTrue,
        reason: report.steps.map((s) => '${s.title}: ${s.detail}').join('\n'));
  });

  test('can keep Keychain secrets when requested', () async {
    final (state, project, _) = await seed();
    final report = await UninstallService.run(
      state: state,
      keychain: keychain,
      removeKeychainSecrets: false,
    );
    expect(report.ok, isTrue);
    expect(report.steps.map((s) => s.title), isNot(contains('Keychain credentials')));
    expect(await credentials.hasPlayJson(project.id), isTrue);
    expect(await credentials.hasAsc(project.id), isTrue);
    expect(Directory(AppPaths.appSupport).existsSync(), isFalse);
  });

  group('app bundle', () {
    test('moves the bundle to the trash when asked', () async {
      final bundle = Directory('${temp.path}/Applications/Flautima.app')..createSync(recursive: true);
      File('${bundle.path}/Info.plist').writeAsStringSync('<plist/>');
      final trashed = <String>[];

      final report = await UninstallService.run(
        state: AppState(),
        keychain: keychain,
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
      expect(report.steps.last.title, 'App bundle');
      expect(report.steps.last.removedCount, 1);
      expect(report.steps.last.detail, contains('Moved'));
    });

    test('is skipped when no bundle path is available', () async {
      final report = await UninstallService.run(
        state: AppState(),
        keychain: keychain,
        moveAppBundleToTrash: true,
        appBundlePath: null,
        trash: (_) async => true,
      );
      if (UninstallService.runningAppBundle() == null) {
        expect(report.ok, isTrue);
        expect(report.steps.last.detail, contains('not running from an app bundle'));
      }
    });

    test('reports a missing bundle without failing', () async {
      final report = await UninstallService.run(
        state: AppState(),
        keychain: keychain,
        moveAppBundleToTrash: true,
        appBundlePath: '${temp.path}/Applications/Nope.app',
        trash: (_) async => true,
      );
      expect(report.ok, isTrue);
      expect(report.steps.last.detail, contains('was not found'));
    });

    test('reports a refused or throwing trash callback as a failed step', () async {
      final bundle = Directory('${temp.path}/Applications/Flautima.app')..createSync(recursive: true);

      final refused = await UninstallService.run(
        state: AppState(),
        keychain: keychain,
        moveAppBundleToTrash: true,
        appBundlePath: bundle.path,
        trash: (_) async => false,
      );
      expect(refused.ok, isFalse);
      expect(refused.failures.single.title, 'App bundle');
      expect(refused.failures.single.detail, contains('Could not move'));

      final thrown = await UninstallService.run(
        state: AppState(),
        keychain: keychain,
        moveAppBundleToTrash: true,
        appBundlePath: bundle.path,
        trash: (_) async => throw const FileSystemException('denied'),
      );
      expect(thrown.ok, isFalse);
      expect(thrown.steps.last.detail, contains('denied'));
      expect(bundle.existsSync(), isTrue, reason: 'a failed trash must not delete anything');
    });
  });
}
