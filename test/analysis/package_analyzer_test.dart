import 'dart:io';

import 'package:flautima/models/analysis/package_report.dart';
import 'package:flautima/models/project_config.dart';
import 'package:flautima/services/analysis/code_analyzer.dart';
import 'package:flautima/services/analysis/mini_yaml.dart';
import 'package:flautima/services/analysis/package_analyzer.dart';
import 'package:flautima/services/command_builder.dart';
import 'package:flutter_test/flutter_test.dart';

import 'fixtures.dart';

void main() {
  test('parseYaml reads nested maps, lists, inline maps and skips block text', () {
    final yaml = parseYaml('''
name: demo # the app
description: >-
  Long text: with a colon
  dependencies: not a section
dependencies:
  flutter:
    sdk: flutter
  local: {path: ../local}
  dio: "^5.0.0" # comment
  empty:
assets:
- a/
- b/
''');
    expect(yaml['name'], 'demo');
    expect(yaml['description'], '');
    expect(yaml['dependencies'], {
      'flutter': {'sdk': 'flutter'},
      'local': {'path': '../local'},
      'dio': '^5.0.0',
      'empty': null,
    });
    expect(yaml['assets'], ['a/', 'b/']);
  });

  group('report', () {
    late Directory temp;

    setUp(() => temp = Directory.systemTemp.createTempSync('flautima_pkg_'));
    tearDown(() => temp.deleteSync(recursive: true));

    test('joins pubspec, lockfile, graph and imports', () async {
      writeFiles(temp.path, {
        'pubspec.yaml': '''
name: app
environment:
  sdk: ^3.0.0
  flutter: ">=3.20.0"
dependencies:
  flutter:
    sdk: flutter
  dio: ^5.0.0
  unused_one: ^1.0.0
  core:
    path: packages/core
dev_dependencies:
  mocktail: ^1.0.0
''',
        'pubspec.lock': '''
packages:
  dio:
    dependency: "direct main"
    description:
      name: dio
      url: "https://pub.dev"
    source: hosted
    version: "5.4.0"
  unused_one:
    dependency: "direct main"
    description:
      name: unused_one
      url: "https://private.example.com"
    source: hosted
    version: "1.0.1"
  meta:
    dependency: transitive
    description:
      name: meta
      url: "https://pub.dev"
    source: hosted
    version: "1.11.0"
  mocktail:
    dependency: "direct dev"
    description:
      url: "https://github.com/x/mocktail"
      resolved-ref: abcdef0123456789
    source: git
    version: "1.0.3"
  core:
    dependency: "direct main"
    description:
      path: "packages/core"
      relative: true
    source: path
    version: "0.0.1"
  flutter:
    dependency: "direct main"
    description: flutter
    source: sdk
    version: "0.0.0"
''',
        '.dart_tool/package_graph.json':
            '{"packages":[{"name":"dio","dependencies":["meta"]},{"name":"core","dependencies":["meta"]}]}',
        '.dart_tool/package_config.json':
            '{"packages":[{"name":"core","rootUri":"../packages/core"},{"name":"gone","rootUri":"../gone"}]}',
        'packages/core/pubspec.yaml': '''
name: core
flutter:
  plugin:
    platforms:
      android:
        pluginClass: CorePlugin
      ios:
        pluginClass: CorePlugin
''',
        'lib/main.dart': '''
import 'package:dio/dio.dart';
import 'package:meta/meta.dart';
import 'package:mocktail/mocktail.dart';
import 'package:core/core.dart';
import 'package:flutter/material.dart';
void main() {}
''',
        'packages/core/lib/core.dart': "import 'package:path/path.dart';\n",
      });

      final report = await PackageAnalyzer.analyze(await CodeAnalyzer.analyze(temp.path));
      PackageInfo find(String name) => report.packages.singleWhere((p) => p.name == name);

      expect(report.notes, isEmpty);
      expect(report.sdkConstraint, '^3.0.0');
      expect(report.flutterConstraint, '>=3.20.0');
      expect(report.count(PackageKind.direct), 4);
      expect(find('dio').version, '5.4.0');
      expect(find('dio').constraint, '^5.0.0');
      expect(find('dio').source, 'pub.dev');
      expect(find('dio').files, ['lib/main.dart']);
      expect(find('dio').unusedHint, isFalse);
      expect(find('unused_one').unusedHint, isTrue);
      expect(find('unused_one').source, 'private.example.com');
      expect(find('flutter').source, 'SDK');
      expect(find('core').files, ['lib/main.dart']);
      expect(find('core').platforms, ['android', 'ios']);
      expect(find('core').constraint, isNull);
      expect(find('mocktail').devUsedInLib, isTrue);
      expect(find('mocktail').source, 'git');
      expect(find('mocktail').sourceDetail, 'https://github.com/x/mocktail @ abcdef0');
      expect(find('meta').kind, PackageKind.transitive);
      expect(find('meta').requiredBy, ['core', 'dio']);
      // `path` is imported by the local package only, which has its own pubspec.
      expect(report.undeclared.map((u) => u.name), ['meta']);
    });

    test('says what is missing without a lockfile', () {
      writeFiles(temp.path, {'pubspec.yaml': 'name: app\ndependencies:\n  dio:\n'});
      final report = PackageAnalyzer.analyzeSync(temp.path, const {});
      expect(report.packages.single.constraint, isNull);
      expect(report.notes, hasLength(3));
    });
  });

  test('parseOutdated reads flags after other output', () {
    final result = PackageAnalyzer.parseOutdated('''
Resolving dependencies...
{
  "packages": [
    {"package": "a", "isDiscontinued": true, "current": {"version": "1.0.0"},
     "latest": {"version": "2.0.0"}, "resolvable": {"version": "1.5.0"}, "upgradable": null},
    {"package": "b", "isCurrentAffectedByAdvisory": true, "current": {"version": "1.0.0"},
     "latest": {"version": "1.0.0"}}
  ]
}
''');
    expect(result['a']!.discontinued, isTrue);
    expect(result['a']!.hasNewer, isTrue);
    expect(result['a']!.resolvable, '1.5.0');
    expect(result['a']!.upgradable, isNull);
    expect(result['b']!.advisory, isTrue);
    expect(result['b']!.hasNewer, isFalse);
    expect(() => PackageAnalyzer.parseOutdated('nothing here'), throwsFormatException);
  });

  test('pub outdated runs through FVM only when the project pins a version', () {
    final pinned = ProjectConfig.create(name: 'a', path: '/tmp/a', pinnedFlutterVersion: '3.38.5');
    final spec = CommandBuilder.pubOutdated(project: pinned, fvmAvailable: true);
    expect(spec.display, 'fvm flutter pub outdated --json --show-all');
    expect(spec.workingDirectory, '/tmp/a');
    expect(CommandBuilder.pubOutdated(project: pinned, fvmAvailable: false).executable, 'flutter');
  });
}
