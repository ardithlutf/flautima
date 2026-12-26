import 'dart:io';

import 'package:flautima/services/build_service.dart';
import 'package:flautima/services/build_workspace.dart';
import 'package:flautima/services/project_lock.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  late Directory temp;
  late String project;
  late String root;

  void write(String path, [String content = 'x']) => File('${temp.path}/$path')
    ..createSync(recursive: true)
    ..writeAsStringSync(content);

  setUp(() {
    temp = Directory.systemTemp.createTempSync('flautima_workspace_');
    project = '${temp.path}/code/my app';
    root = '${temp.path}/workspaces';
    write('code/my app/pubspec.yaml', 'name: demo\ndependencies:\n  shared:\n    path: ../shared\n');
    write('code/my app/lib/main.dart');
    write('code/shared/pubspec.yaml', 'name: shared\n');
  });

  tearDown(() => temp.deleteSync(recursive: true));

  Future<BuildWorkspace> create([int slot = 0]) =>
      BuildWorkspace.create(projectId: 'p1', projectPath: project, slot: slot, root: root);

  test('copies ignored files but not build output or tool caches', () async {
    const kept = [
      '.env',
      'android/key.properties',
      'android/app/build.gradle.kts',
      'ios/Podfile.lock',
      'lib/features/build/build_screen.dart',
    ];
    const skipped = [
      'build/app/old.apk',
      '.dart_tool/package_config.json',
      'android/.gradle/cache',
      'android/app/.cxx/object',
      'ios/Pods/Manifest.lock',
      'ios/.symlinks/plugin',
      'packages/a/.dart_tool/x',
    ];
    write('code/my app/packages/a/pubspec.yaml', 'name: a\n');
    for (final path in [...kept, ...skipped]) {
      write('code/my app/$path');
    }

    final workspace = await create();

    expect(workspace.path, '$root/p1/0/my_app');
    for (final path in kept) {
      expect(File('${workspace.path}/$path').existsSync(), isTrue, reason: path);
    }
    for (final path in skipped) {
      expect(File('${workspace.path}/$path').existsSync(), isFalse, reason: path);
    }
    expect(File('${workspace.path}/../shared/pubspec.yaml').existsSync(), isTrue);
  });

  test('deleting the copy leaves linked folders and the project alone', () async {
    write('elsewhere/keep.txt');
    Link('$project/assets').createSync('${temp.path}/elsewhere');
    final workspace = await create();
    File('${workspace.path}/lib/main.dart').writeAsStringSync('changed in the copy');

    await workspace.delete();

    expect(Directory('$root/p1/0').existsSync(), isFalse);
    expect(File('${temp.path}/code/shared/pubspec.yaml').existsSync(), isTrue);
    expect(File('${temp.path}/elsewhere/keep.txt').existsSync(), isTrue);
    expect(File('$project/lib/main.dart').readAsStringSync(), 'x');
  });

  test('projects that cannot be copied say why', () async {
    expect(await BuildWorkspace.copyBlocker(project), isNull);

    write('code/my app/pubspec.yaml', 'name: demo\nresolution: workspace\n');
    expect(await BuildWorkspace.copyBlocker(project), contains('pub workspace'));

    write('code/my app/pubspec.yaml', 'name: demo\ndependencies:\n  far:\n    path: ../../far\n');
    expect(await BuildWorkspace.copyBlocker(project), contains('../../far'));

    write('code/my app/pubspec.yaml', 'name: demo\ndependencies:\n  near:\n    path: packages/x/../../../near\n');
    expect(await BuildWorkspace.copyBlocker(project), isNull);
  });

  test('brings artifacts and symbols back before the copy is deleted', () async {
    final workspace = await create();
    for (final path in [
      'build/app/outputs/flutter-apk/app-release.apk',
      'build/app/outputs/mapping/release/mapping.txt',
      'build/symbols/app.android-arm64.symbols',
    ]) {
      write('workspaces/p1/0/my_app/$path', path);
    }

    final outcome = await workspace.collect(
      RunOutcome(
        success: true,
        cancelled: false,
        exitCode: 0,
        artifacts: ['${workspace.path}/build/app/outputs/flutter-apk/app-release.apk'],
        duration: Duration.zero,
      ),
      runId: 'run1',
      symbolsPath: 'build/symbols',
    );
    await workspace.delete();

    final saved = '$project/build/flautima/run1';
    expect(outcome.artifacts, ['$saved/app-release.apk']);
    expect(File(outcome.artifacts.single).existsSync(), isTrue);
    expect(File('$saved/mapping/release/mapping.txt').existsSync(), isTrue);
    expect(File('$saved/symbols/app.android-arm64.symbols').existsSync(), isTrue);
  });

  test('sweeping removes abandoned copies only', () async {
    final locks = '${temp.path}/locks';
    await create();
    await create(1);
    final inUse =
        await ProjectLock.acquire(BuildWorkspace.lockName('p1', 1), owner: 'build', locksDir: locks);

    await BuildWorkspace.sweep(root: root, locksDir: locks);

    expect(Directory('$root/p1/0').existsSync(), isFalse);
    expect(Directory('$root/p1/1').existsSync(), isTrue);
    await inUse.release();
  });
}
