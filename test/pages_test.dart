import 'package:flautima/models/app_state.dart';
import 'package:flautima/models/build_options.dart';
import 'package:flautima/models/build_record.dart';
import 'package:flautima/models/models.dart';
import 'package:flautima/models/scheduled_job.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'ui_support.dart';

/// Leaves launchd alone.
class _Controller extends FakeController {
  _Controller(super.state);

  @override
  Future<void> deleteJob(ScheduledJob job) async {
    state.jobs.removeWhere((j) => j.id == job.id);
    await setSetting('changed', 'delete');
  }

  @override
  Future<String?> restoreJob(ScheduledJob job) async {
    state.jobs.add(job);
    await setSetting('changed', 'restore');
    return null;
  }
}

void main() {
  test('steps saved by older versions continue at the check', () {
    for (final old in ['fvm', 'git', 'preflight']) {
      expect(AppState.fromJson({'onboardingStep': old}).onboardingStep, OnboardingStep.preflight);
    }
    expect(AppState.fromJson({'onboardingStep': 'codebase'}).onboardingStep, OnboardingStep.codebase);
    expect(OnboardingStep.ordered, hasLength(3));
  });

  testWidgets('history filters by status, type and text', (tester) async {
    final project = demoProject();
    final controller = _Controller(stateWith(project, history: [
      record(project, 'one'),
      record(project, 'two', status: RunStatus.failed, error: 'Keystore not found'),
      record(project, 'three', kind: RunKind.iosUpload, ago: const Duration(days: 40)),
    ]));
    await pumpApp(tester, controller);
    await tester.tap(find.text('Build History'));
    await tester.pump();
    expect(find.textContaining('Run '), findsNWidgets(3));
    expect(find.text('Keystore not found'), findsOneWidget);

    await tester.tap(find.text('Failed').first);
    await tester.pump();
    expect(find.textContaining('Run '), findsOneWidget);
    expect(find.text('Run two'), findsOneWidget);

    await tester.enterText(find.byType(TextField), 'nothing like this');
    await tester.pump();
    expect(find.text('No runs match'), findsOneWidget);
    await tester.tap(find.text('Clear filters'));
    await tester.pump();
    expect(find.textContaining('Run '), findsNWidgets(3));

    await tester.enterText(find.byType(TextField), 'testflight');
    await tester.pump();
    expect(find.text('Run three'), findsOneWidget);
    await tester.tap(find.text('Run three'));
    expect(controller.opened.single.id, 'three');
  });

  testWidgets('a deleted job can be brought back', (tester) async {
    final project = demoProject();
    final state = stateWith(project)
      ..jobs.add(ScheduledJob.create(
        projectId: project.id,
        environmentId: project.environments.first.id,
        scheduleType: ScheduleType.calendar,
        spec: const {'hour': 9, 'minute': 0},
        buildOptions: const BuildOptions(),
      ));
    await pumpApp(tester, _Controller(state));
    await tester.tap(find.text('Scheduler'));
    await tester.pump();
    expect(find.textContaining('Next run'), findsOneWidget);

    await tester.tap(find.byTooltip('Delete job'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Delete job'));
    await tester.pumpAndSettle();
    expect(state.jobs, isEmpty);
    expect(find.text('No scheduled jobs yet'), findsOneWidget);

    await tester.tap(find.text('Undo'));
    await tester.pumpAndSettle();
    expect(state.jobs, hasLength(1));
    expect(find.textContaining('Next run'), findsOneWidget);
  });

  testWidgets('settings keep unsaved edits per environment and show errors inline', (tester) async {
    final project = demoProject();
    await pumpApp(tester, _Controller(stateWith(project)));
    await tester.tap(find.text('Settings'));
    await tester.pumpAndSettle();
    expect(find.text('All changes saved'), findsOneWidget);

    final [first, second, ...] = project.environments;
    final field = find.widgetWithText(TextField, first.label);
    await tester.enterText(field, 'Renamed');
    await tester.pump();
    expect(find.text('Unsaved changes'), findsOneWidget);
    await tester.tap(find.text(second.label).first);
    await tester.pumpAndSettle();
    expect(find.text('All changes saved'), findsOneWidget);
    await tester.tap(find.text(first.label).first);
    await tester.pumpAndSettle();
    expect(find.text('Renamed'), findsOneWidget);

    final defines = find.widgetWithText(TextField, 'APP_ENV=staging').first;
    await tester.ensureVisible(defines);
    await tester.enterText(defines, 'not a pair');
    await tester.pump();
    await tester.ensureVisible(find.text('Save environment'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Save environment'));
    await tester.pumpAndSettle();
    expect(find.text('Each line must look like KEY=VALUE.'), findsOneWidget);

    // Credential forms open on request.
    await tester.ensureVisible(find.text('Add').first);
    await tester.pumpAndSettle();
    expect(find.text('Service account JSON'), findsNothing);
    await tester.tap(find.text('Add').first);
    await tester.pumpAndSettle();
    expect(find.text('Service account JSON'), findsOneWidget);
  });

  // An overflow fails the test by itself. Each step of onboarding is included.
  for (final size in const [Size(1080, 720), Size(1280, 820)]) {
    testWidgets('every page fits at ${size.width.round()}×${size.height.round()}', (tester) async {
      final project = demoProject();
      final state = stateWith(project, history: [
        record(project, 'one', artifacts: ['/tmp/app-release.apk']),
        record(project, 'two', status: RunStatus.failed, error: 'A long explanation. ' * 12),
      ])
        ..jobs.add(ScheduledJob.create(
          projectId: project.id,
          environmentId: project.environments.first.id,
          scheduleType: ScheduleType.calendar,
          spec: const {'hour': 9, 'minute': 0},
        ));
      final controller = _Controller(state)
        ..jobErrors[state.jobs.single.id] = 'launchctl said no. ' * 8;
      await pumpApp(tester, controller, size: size);
      for (final destination in ['Google Play', 'TestFlight', 'Firebase', 'APK file']) {
        await tester.tap(find.text(destination));
        await tester.pump();
      }
      await tester.tap(find.text('Details'));
      await tester.pump();
      for (final page in ['Scheduler', 'Build History', 'Settings']) {
        await tester.tap(find.text(page).first);
        await tester.pump();
        if (page == 'Scheduler') {
          await tester.tap(find.text('Details'));
          await tester.pump();
        }
      }
      controller.beginAddProjectFlow();
      await tester.pump();
      expect(find.text('Choose your codebase'), findsOneWidget);
    });
  }

  testWidgets('dashboard and settings scroll without errors on macOS', (tester) async {
    await pumpApp(tester, _Controller(stateWith(demoProject())));
    for (final page in ['Dashboard', 'Settings']) {
      await tester.tap(find.text(page));
      await tester.pumpAndSettle();
      await tester.drag(find.byType(SingleChildScrollView).last, const Offset(0, -200));
      await tester.pumpAndSettle();
    }
  }, variant: TargetPlatformVariant.only(TargetPlatform.macOS));
}
