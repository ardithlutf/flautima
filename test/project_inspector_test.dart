import 'dart:io';

import 'package:flautima/core/app_paths.dart';
import 'package:flautima/services/project_inspector.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('ProjectInspector.parsePubspec', () {
    test('reads name, version and flutter constraint', () {
      const yaml = '''
name: brsn_connect
description: A sample app.
publish_to: 'none'
version: 2.4.1+57

environment:
  sdk: ">=3.0.0 <4.0.0"
  flutter: ">=3.19.0"

dependencies:
  flutter:
    sdk: flutter
''';
      final info = ProjectInspector.parsePubspec(yaml)!;
      expect(info.name, 'brsn_connect');
      expect(info.versionName, '2.4.1');
      expect(info.buildNumber, 57);
      expect(info.rawVersion, '2.4.1+57');
      expect(info.displayVersion, '2.4.1+57');
      expect(info.flutterConstraint, '>=3.19.0');
    });

    test('handles quoted values, inline comments and missing build number', () {
      const yaml = '''
name: "demo_app" # quoted
version: '1.0.0' # no build number
''';
      final info = ProjectInspector.parsePubspec(yaml)!;
      expect(info.name, 'demo_app');
      expect(info.versionName, '1.0.0');
      expect(info.buildNumber, 0);
      expect(info.displayVersion, '1.0.0');
      expect(info.flutterConstraint, isNull);
    });

    test('returns null when name is missing', () {
      expect(ProjectInspector.parsePubspec('version: 1.0.0+1\n'), isNull);
    });
  });

  group('ProjectInspector.readPinnedVersion', () {
    late Directory temp;

    setUp(() async {
      temp = await Directory.systemTemp.createTemp('flautima_pin_');
      AppPaths.homeOverride = temp.path;
    });

    tearDown(() async {
      AppPaths.homeOverride = null;
      if (await temp.exists()) await temp.delete(recursive: true);
    });

    test('reads .fvmrc flutter key', () async {
      final project = Directory('${temp.path}/proj')..createSync();
      File('${project.path}/.fvmrc').writeAsStringSync('{"flutter": "3.24.5"}');
      expect(await ProjectInspector.readPinnedVersion(project.path), '3.24.5');
    });

    test('falls back to legacy .fvm/fvm_config.json', () async {
      final project = Directory('${temp.path}/proj')..createSync();
      Directory('${project.path}/.fvm').createSync();
      File('${project.path}/.fvm/fvm_config.json')
          .writeAsStringSync('{"flutterSdkVersion": "3.19.6"}');
      expect(await ProjectInspector.readPinnedVersion(project.path), '3.19.6');
    });

    test('returns null when no config or invalid json', () async {
      final project = Directory('${temp.path}/proj')..createSync();
      File('${project.path}/.fvmrc').writeAsStringSync('not json');
      expect(await ProjectInspector.readPinnedVersion(project.path), isNull);
    });
  });

  test('isValidFlutterProject requires pubspec.yaml and lib/', () async {
    final temp = await Directory.systemTemp.createTemp('flautima_valid_');
    addTearDown(() => temp.delete(recursive: true));

    expect(await ProjectInspector.isValidFlutterProject(temp.path), isFalse);

    File('${temp.path}/pubspec.yaml').writeAsStringSync('name: x\n');
    expect(await ProjectInspector.isValidFlutterProject(temp.path), isFalse);

    Directory('${temp.path}/lib').createSync();
    expect(await ProjectInspector.isValidFlutterProject(temp.path), isTrue);
    expect(await ProjectInspector.isValidFlutterProject(''), isFalse);
  });

  test('parseFlutterVersion extracts the version from flutter --version output', () {
    const output = 'Flutter 3.24.5 • channel stable • https://github.com/flutter/flutter.git';
    expect(ProjectInspector.parseFlutterVersion(output), '3.24.5');
    expect(ProjectInspector.parseFlutterVersion('no version here'), isNull);
  });
}
