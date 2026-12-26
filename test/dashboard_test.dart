import 'package:flautima/core/app_controller.dart';
import 'package:flautima/models/app_state.dart';
import 'package:flautima/models/build_options.dart';
import 'package:flautima/models/build_record.dart';
import 'package:flautima/models/environment_profile.dart';
import 'package:flautima/models/models.dart';
import 'package:flautima/models/project_config.dart';
import 'package:flautima/services/credential_service.dart';
import 'package:flautima/services/keychain_service.dart';
import 'package:flautima/services/preflight_service.dart';
import 'package:flautima/ui/settings/settings_page.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

import 'ui_support.dart';

class _Preflight extends PreflightService {
  _Preflight(this.blockers) : super(credentials: CredentialService(keychain: InMemoryKeychain()));

  final List<String> blockers;

  @override
  Future<List<String>> blockersForAndroidUpload(ProjectConfig project, EnvironmentProfile env) async =>
      blockers;
}

class _Controller extends FakeController {
  _Controller(super.state, {this.blockers = const []});

  final List<String> blockers;
  final List<String> started = [];
  final List<ActiveRun> cancelled = [];

  @override
  // ignore: overridden_fields
  late final PreflightService preflight = _Preflight(blockers);

  @override
  List<EnvIssue> validateEnvironment(EnvironmentProfile env, ProjectConfig project) => const [];

  @override
  Future<void> startApkBuild(BuildOptions options) async => started.add('apk');

  @override
  Future<void> startAndroidUpload({
    required String trackSelection,
    required BuildOptions options,
  }) async =>
      started.add('play:$trackSelection');

  @override
  void cancelRun(ActiveRun run) => cancelled.add(run);
}

void main() {
  testWidgets('each destination has its own button and is remembered', (tester) async {
    final project = demoProject();
    final controller = _Controller(stateWith(project));
    await pumpApp(tester, controller);

    expect(find.text('Build APK'), findsOneWidget);
    for (final (tile, button) in [
      ('Google Play', 'Upload to Internal testing'),
      ('TestFlight', 'Upload to TestFlight'),
      ('Firebase', 'Distribute to testers…'),
    ]) {
      await tester.tap(find.text(tile));
      await tester.pumpAndSettle();
      expect(find.text(button), findsOneWidget);
      expect(find.text('Build APK'), findsNothing);
      expect(find.text('Play track'), tile == 'Google Play' ? findsOneWidget : findsNothing);
    }
    expect(controller.state.settings[SettingKeys.destination(project.id)], 'firebase');
  });

  testWidgets('command-return builds', (tester) async {
    final controller = _Controller(stateWith(demoProject()));
    await pumpApp(tester, controller);
    await tester.sendKeyDownEvent(LogicalKeyboardKey.metaLeft);
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.metaLeft);
    await tester.pumpAndSettle();
    expect(controller.started, ['apk']);
  });

  testWidgets('production is uploaded only after confirming', (tester) async {
    final project = demoProject();
    final live = project.copyWith(environments: [
      for (final env in project.environments) env.copyWith(androidTrackDefault: PlayTrack.production),
    ]);
    final controller = _Controller(stateWith(live));
    await pumpApp(tester, controller);
    await tester.tap(find.text('Google Play'));
    await tester.pumpAndSettle();

    await tester.tap(find.text('Upload to Production'));
    await tester.pumpAndSettle();
    expect(find.text('Upload to production?'), findsOneWidget);
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();
    expect(controller.started, isEmpty);

    await tester.tap(find.text('Upload to Production'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Upload to production'));
    await tester.pumpAndSettle();
    expect(controller.started, ['play:production']);
  });

  testWidgets('what blocks an upload is shown in the card and leads to Settings', (tester) async {
    final controller = _Controller(stateWith(demoProject()), blockers: ['The key is missing.']);
    await pumpApp(tester, controller);
    await tester.tap(find.text('Google Play'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Upload to Internal testing'));
    await tester.pumpAndSettle();
    expect(find.text('The key is missing.'), findsOneWidget);
    expect(controller.started, isEmpty);

    await tester.tap(find.text('Open Settings'));
    await tester.pumpAndSettle();
    expect(find.byType(SettingsPage), findsOneWidget);
    expect(find.text('Google Play service account').hitTestable(), findsOneWidget);
  });

  testWidgets('the status strip shows a running build, then the last result', (tester) async {
    final project = demoProject();
    final controller = _Controller(stateWith(project, history: [
      record(project, 'broken', status: RunStatus.failed, error: 'Gradle ran out of memory'),
    ]));
    final run = ActiveRun(
      id: 'now',
      title: 'Build APK · Staging',
      kind: RunKind.apk,
      status: RunStatus.running,
      startedAt: DateTime.now(),
      projectId: project.id,
      environmentId: project.environments.first.id,
    );
    controller.runs.add(run);
    await pumpApp(tester, controller);
    expect(find.textContaining('Running for'), findsOneWidget);
    expect(find.text('1 running'), findsOneWidget);
    // The identical build cannot be started twice.
    expect(find.text('Already building'), findsOneWidget);
    await tester.tap(find.text('Cancel'));
    expect(controller.cancelled, [run]);

    controller.runs.clear();
    await controller.setSetting('rebuild', 'now');
    await tester.pump();
    expect(find.textContaining('Failed'), findsOneWidget);
    expect(find.textContaining('Gradle ran out of memory'), findsWidgets);
    await tester.tap(find.text('View log'));
    expect(controller.opened.single.id, 'broken');
  });
}
