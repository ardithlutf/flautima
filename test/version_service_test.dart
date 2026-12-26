import 'dart:io';

import 'package:flautima/app.dart';
import 'package:flautima/core/app_controller.dart';
import 'package:flautima/models/app_state.dart';
import 'package:flautima/models/project_config.dart';
import 'package:flautima/services/keychain_service.dart';
import 'package:flautima/services/state_store.dart';
import 'package:flautima/services/version_service.dart';
import 'package:flautima/ui/dashboard/version_dialog.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  late Directory temp;

  setUp(() => temp = Directory.systemTemp.createTempSync('flautima_version_'));
  tearDown(() => temp.deleteSync(recursive: true));

  void write(String path, String content) => File('${temp.path}/$path')
    ..createSync(recursive: true)
    ..writeAsStringSync(content);
  String read(String path) => File('${temp.path}/$path').readAsStringSync();

  const config = '''
class AppConfig {
  static const String latestAppVersion = '1.4.4';
  static const String latestAppBuild = '147';
  static const String minAppVersion = '1.0.0';
  static const int apiVersion = 3;
  static const String version = '2.0.0';
  static const int versionCode = 147;
  // static const String appVersion = '0.0.1';
}
''';

  test('updates pubspec and only the constants that mean this app version', () {
    write('pubspec.yaml', 'name: a\r\nversion: 1.4.4+147 # release\r\n');
    write('lib/configs/app_config.dart', config);
    write('lib/other.dart', "const appVersion = '1.4.4';\n");

    final plan = VersionService.plan(temp.path, '1.5.0', 148);
    expect(read('pubspec.yaml'), contains('1.4.4+147'), reason: 'planning writes nothing');
    VersionService.write(temp.path, plan);

    expect(read('pubspec.yaml'), 'name: a\r\nversion: 1.5.0+148 # release\r\n');
    expect(
      read('lib/configs/app_config.dart'),
      config
          .replaceFirst("latestAppVersion = '1.4.4'", "latestAppVersion = '1.5.0'")
          .replaceFirst("latestAppBuild = '147'", "latestAppBuild = '148'")
          .replaceFirst('versionCode = 147', 'versionCode = 148'),
    );
    expect(read('lib/other.dart'), "const appVersion = '1.4.4';\n");
    expect(plan.edits.map((e) => e.name),
        ['version', 'latestAppVersion', 'latestAppBuild', 'versionCode']);
  });

  test('adds a missing version line and reports no edits when unchanged', () {
    write('pubspec.yaml', 'name: a\ndescription: b\n');
    VersionService.write(temp.path, VersionService.plan(temp.path, '1.0.0', 1));
    expect(read('pubspec.yaml'), 'name: a\nversion: 1.0.0+1\ndescription: b\n');
    expect(VersionService.plan(temp.path, '1.0.0', 1).edits, isEmpty);
  });

  test('validates version and build number', () {
    expect(VersionService.validate('1.4.0', '27'), isNull);
    expect(VersionService.validate('1.4', '27'), isNotNull);
    expect(VersionService.validate("1.4.0'; x", '27'), isNotNull);
    expect(VersionService.validate('1.4.0', '0'), isNotNull);
    expect(VersionService.validate('1.4.0', '007'), isNotNull);
  });

  testWidgets('the dialog opens on the version now in the file', (tester) async {
    write('pubspec.yaml', 'name: a\nversion: 2.0.0+200\n');
    final controller = AppController(
      store: StateStore(rootPath: '${temp.path}/state'),
      keychain: InMemoryKeychain(),
    );
    addTearDown(controller.dispose);
    await tester.pumpWidget(AppScope(
      controller: controller,
      child: MaterialApp(
        home: Builder(
          builder: (context) => TextButton(
            // What the dashboard showed before the file was edited.
            onPressed: () =>
                showVersionDialog(context, projectPath: temp.path, current: '1.4.4+147'),
            child: const Text('open'),
          ),
        ),
      ),
    ));
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
    expect(find.text('2.0.0'), findsOneWidget);
    expect(find.text('200'), findsOneWidget);
    expect(find.text('No changes.'), findsOneWidget);

    // Edited again while the dialog is open: it follows once the app notices.
    write('pubspec.yaml', 'name: a\nversion: 2.1.0+210\n');
    controller.toggleLogDrawer(); // any notification
    await tester.pumpAndSettle();
    expect(find.text('2.1.0'), findsOneWidget);
    expect(find.text('210'), findsOneWidget);
  });

  testWidgets('the dialog previews the change and writes it on save', (tester) async {
    write('pubspec.yaml', 'name: a\nversion: 1.4.4+147\n');
    write('lib/app_config.dart', config);
    final project = ProjectConfig.create(name: 'a', path: temp.path);
    final controller = AppController(
      store: StateStore(rootPath: '${temp.path}/state'),
      keychain: InMemoryKeychain(),
    )..state = AppState(projects: [project], activeProjectId: project.id);
    addTearDown(controller.dispose);

    await tester.pumpWidget(AppScope(
      controller: controller,
      child: MaterialApp(
        home: Builder(
          builder: (context) => TextButton(
            onPressed: () =>
                showVersionDialog(context, projectPath: temp.path, current: '1.4.4+147'),
            child: const Text('open'),
          ),
        ),
      ),
    ));
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
    expect(find.text('No changes.'), findsOneWidget);

    await tester.enterText(find.byType(TextField).last, '148');
    await tester.pumpAndSettle();
    expect(find.text('pubspec.yaml · version: 1.4.4+147 → 1.4.4+148'), findsOneWidget);
    expect(find.text('lib/app_config.dart · latestAppBuild: 147 → 148'), findsOneWidget);

    await tester.runAsync(() async {
      await tester.tap(find.text('Save version'));
      await Future<void>.delayed(const Duration(milliseconds: 300));
    });
    await tester.pumpAndSettle();
    expect(find.text('App version'), findsNothing);
    expect(read('pubspec.yaml'), 'name: a\nversion: 1.4.4+148\n');
  });
}
