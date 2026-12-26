import 'dart:io';

import 'package:flautima/core/app_paths.dart';
import 'package:flautima/core/run_controller.dart';
import 'package:flautima/models/build_record.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'ui_support.dart';

void main() {
  test('deleting a run removes its record and log, and Undo restores both', () async {
    final project = demoProject();
    final log = File('${AppPaths.buildsLogsDir}/one.log')
      ..createSync(recursive: true)
      ..writeAsStringSync('hello');
    final one = BuildRecord(
      id: 'one',
      projectId: project.id,
      environmentId: project.environments.first.id,
      kind: RunKind.apk,
      title: 'Run one',
      status: RunStatus.success,
      startedAt: DateTime.now().toUtc().toIso8601String(),
      logPath: log.path,
    );
    final controller = FakeController(stateWith(project, history: [one, record(project, 'two')]));
    addTearDown(controller.dispose);

    final undo = await controller.deleteRun('one');
    expect(controller.state.history.map((r) => r.id), ['two']);
    expect(log.existsSync(), isFalse);

    await undo!();
    expect(controller.state.history.map((r) => r.id), ['one', 'two']);
    expect(log.readAsStringSync(), 'hello');
  });

  testWidgets('History asks before deleting one run, and offers Undo', (tester) async {
    final project = demoProject();
    final controller = FakeController(
      stateWith(project, history: [record(project, 'one'), record(project, 'two', ago: const Duration(hours: 1))]),
    );
    await pumpApp(tester, controller);
    await tester.tap(find.text('Build History'));
    await tester.pumpAndSettle();

    await tester.tap(find.byTooltip('Delete this log').first);
    await tester.pumpAndSettle();
    expect(find.text('Delete this log?'), findsOneWidget);
    await tester.tap(find.widgetWithText(FilledButton, 'Delete log'));
    await tester.pumpAndSettle();

    expect(find.text('Run one'), findsNothing);
    expect(find.text('Run two'), findsOneWidget);

    await tester.tap(find.text('Undo'));
    await tester.pumpAndSettle();
    expect(find.text('Run one'), findsOneWidget);
  });

  testWidgets('clearing a log tab keeps the run in History', (tester) async {
    final project = demoProject();
    final controller = FakeController(stateWith(project, history: [record(project, 'one')]));
    await pumpApp(tester, controller);
    controller.selectRun(ActiveRun(
      id: 'one',
      title: 'Run one',
      kind: RunKind.apk,
      status: RunStatus.success,
      startedAt: DateTime.now(),
    )..finishedAt = DateTime.now());
    await tester.pumpAndSettle();
    expect(find.byTooltip('Delete this log'), findsOneWidget);

    await tester.tap(find.byTooltip('Clear this tab (kept in History)'));
    await tester.pumpAndSettle();

    expect(controller.logDrawerOpen, isFalse);
    expect(controller.state.history.map((r) => r.id), ['one']);
  });
}
