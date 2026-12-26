import 'dart:io';

import 'package:flautima/core/app_controller.dart';
import 'package:flautima/models/app_state.dart';
import 'package:flautima/models/project_config.dart';
import 'package:flautima/services/keychain_service.dart';
import 'package:flautima/services/project_watcher.dart';
import 'package:flautima/services/state_store.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  late Directory temp;

  setUp(() => temp = Directory.systemTemp.createTempSync('flautima_watch_'));
  tearDown(() => temp.deleteSync(recursive: true));

  void write(String path, String content) => File('${temp.path}/$path')
    ..createSync(recursive: true)
    ..writeAsStringSync(content);

  Future<void> until(bool Function() condition) async {
    for (var i = 0; i < 100 && !condition(); i++) {
      await Future<void>.delayed(const Duration(milliseconds: 100));
    }
    expect(condition(), isTrue);
  }

  Future<void> settle() => Future<void>.delayed(const Duration(milliseconds: 1500));

  test('build output, caches and git bookkeeping are ignored', () {
    for (final path in [
      'build/app/outputs/a.apk',
      'android/build/x',
      '.dart_tool/package_config.json',
      'ios/Pods/x',
      'ios/Flutter/Generated.xcconfig',
      '.git/index',
      '.git/index.lock',
    ]) {
      expect(ProjectWatcher.isRelevant(path), isFalse, reason: path);
    }
    for (final path in ['pubspec.yaml', 'lib/features/build/a.dart', '.git/HEAD', '.env.staging']) {
      expect(ProjectWatcher.isRelevant(path), isTrue, reason: path);
    }
    expect(ProjectWatcher.affectsDetection('config/staging.json'), isTrue);
    expect(ProjectWatcher.affectsDetection('README.md'), isFalse);
  });

  test('reports a changed file once, and not a rewrite of the same content', () async {
    write('pubspec.yaml', 'name: a\n');
    final seen = <String>[];
    final watcher = ProjectWatcher(temp.path, onChanged: seen.addAll)..start();
    addTearDown(watcher.dispose);
    await settle();
    seen.clear();

    write('pubspec.yaml', 'name: a\nversion: 1.0.0+1\n');
    write('build/out.txt', 'x');
    await until(() => seen.contains('pubspec.yaml'));
    expect(seen, isNot(contains('build/out.txt')));
    await settle();
    seen.clear();

    write('pubspec.yaml', 'name: a\nversion: 1.0.0+1\n');
    await settle();
    expect(seen, isNot(contains('pubspec.yaml')));
  });

  test('the controller follows edits to the open project', () async {
    write('pubspec.yaml', 'name: a\nversion: 1.0.0+1\n');
    write('lib/main.dart', '');
    write('android/app/build.gradle', 'android { defaultConfig { applicationId "a.one" } }');
    final project = ProjectConfig.create(name: 'a', path: temp.path);
    final controller = AppController(
      store: StateStore(rootPath: '${temp.path}/build/state'),
      keychain: InMemoryKeychain(),
    )..state = AppState(projects: [project], activeProjectId: project.id);
    addTearDown(controller.dispose);

    await controller.refreshInspection();
    expect(controller.inspection!.pubspec!.rawVersion, '1.0.0+1');
    await settle();

    write('pubspec.yaml', 'name: a\nversion: 1.1.0+2\n');
    await until(() => controller.inspection!.pubspec!.rawVersion == '1.1.0+2');

    write('android/app/build.gradle', 'android { defaultConfig { applicationId "a.two" } }');
    await until(() => controller.activeEnvironment!.androidPackageName == 'a.two');
  });
}
