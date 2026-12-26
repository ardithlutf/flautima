import 'dart:io';

import 'package:flautima/app.dart';
import 'package:flautima/core/app_controller.dart';
import 'package:flautima/core/app_paths.dart';
import 'package:flautima/models/app_state.dart';
import 'package:flautima/models/project_config.dart';
import 'package:flautima/models/scheduled_job.dart';
import 'package:flautima/services/keychain_service.dart';
import 'package:flautima/services/state_store.dart';
import 'package:flautima/ui/settings/settings_page.dart';
import 'package:flautima/ui/theme.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

/// In-memory store so widget tests never touch the real state folder.
class _MemoryStore extends StateStore {
  _MemoryStore(this._state) : super(rootPath: '/tmp/flautima_widget_test');

  AppState _state;

  @override
  Future<AppState> load() async => _state;

  @override
  Future<void> save(AppState state) async {
    _state = state;
  }
}

void main() {
  testWidgets('settings exposes the uninstall button behind a confirmation dialog', (tester) async {
    final project = ProjectConfig.create(name: 'demo', path: '/tmp/demo');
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
    final controller = AppController(store: _MemoryStore(state), keychain: InMemoryKeychain());
    controller.state = state;
    controller.ready = true;
    addTearDown(controller.dispose);

    await tester.pumpWidget(
      AppScope(
        controller: controller,
        child: MaterialApp(
          theme: buildFlautimaTheme(),
          home: const Scaffold(body: SettingsPage()),
        ),
      ),
    );
    await tester.pump();

    final button = find.text('Uninstall Flautima…');
    await tester.ensureVisible(button);
    await tester.pumpAndSettle();
    expect(button, findsOneWidget);
    expect(find.textContaining('Scheduled jobs: 1 job'), findsOneWidget);
    expect(find.textContaining('for 1 project'), findsOneWidget);

    // Cancelling the confirmation must leave everything untouched.
    await tester.tap(button);
    await tester.pumpAndSettle();
    expect(find.text('Uninstall Flautima?'), findsOneWidget);
    expect(find.text('Uninstall everything'), findsOneWidget);
    expect(find.textContaining('State & locks'), findsWidgets);

    // The dialog scrolls on a small test surface; bring Cancel into view.
    final cancel = find.text('Cancel');
    await tester.ensureVisible(cancel);
    await tester.pumpAndSettle();
    await tester.tap(cancel);
    await tester.pumpAndSettle();
    expect(find.text('Uninstall Flautima?'), findsNothing);
    expect(controller.state.projects, hasLength(1));
  });

  testWidgets('the uninstall section is still reachable without a project', (tester) async {
    final controller = AppController(store: _MemoryStore(AppState()), keychain: InMemoryKeychain());
    controller.state = AppState();
    controller.ready = true;
    addTearDown(controller.dispose);

    await tester.pumpWidget(
      AppScope(
        controller: controller,
        child: MaterialApp(
          theme: buildFlautimaTheme(),
          home: const Scaffold(body: SettingsPage()),
        ),
      ),
    );
    await tester.pump();

    expect(find.text('No project selected'), findsOneWidget);
    final button = find.text('Uninstall Flautima…');
    await tester.ensureVisible(button);
    await tester.pumpAndSettle();
    expect(button, findsOneWidget);
  });

  // Uses the real app widget: dialogs open above `home`, so this only works
  // when AppScope sits above the Navigator.
  testWidgets('uninstall runs from the dialog in the real app tree', (tester) async {
    tester.view.physicalSize = const Size(1280, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final home = Directory.systemTemp.createTempSync('flautima_ui_uninstall_');
    AppPaths.homeOverride = home.path;
    addTearDown(() {
      AppPaths.homeOverride = null;
      home.deleteSync(recursive: true);
    });

    final state = AppState(onboardingComplete: true);
    final controller = AppController(store: _MemoryStore(state), keychain: InMemoryKeychain());
    controller.state = state;
    controller.ready = true;
    addTearDown(controller.dispose);

    await tester.pumpWidget(FlautimaApp(controller: controller));
    await tester.tap(find.text('Settings'));
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.text('Uninstall Flautima…'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Uninstall Flautima…'));
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    expect(find.text('Uninstall Flautima?'), findsOneWidget);

    await tester.ensureVisible(find.text('Uninstall everything'));
    await tester.pumpAndSettle();
    await tester.runAsync(() async {
      await tester.tap(find.text('Uninstall everything'));
      await Future<void>.delayed(const Duration(milliseconds: 500));
    });
    await tester.pumpAndSettle();
    expect(find.text('Flautima was uninstalled'), findsOneWidget);

    await tester.ensureVisible(find.text('Close'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Close'));
    await tester.pumpAndSettle();
    expect(find.text('Welcome to Flautima'), findsOneWidget);
  });
}
