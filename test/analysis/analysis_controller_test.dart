import 'dart:async';
import 'dart:io';

import 'package:flautima/core/analysis_controller.dart';
import 'package:flautima/models/analysis/app_report.dart';
import 'package:flautima/models/analysis/code_structure.dart';
import 'package:flautima/models/analysis/package_report.dart';
import 'package:flautima/models/build_record.dart';
import 'package:flautima/models/project_config.dart';
import 'package:flautima/services/project_watcher.dart';
import 'package:flutter_test/flutter_test.dart';

import 'fixtures.dart';

CodeStructure _code(String path) =>
    CodeStructure(projectPath: path, files: const {}, root: FolderNode('', ''));

void main() {
  final first = ProjectConfig.create(name: 'one', path: '/tmp/one');
  final second = ProjectConfig.create(name: 'two', path: '/tmp/two');

  test('a result that arrives after a project switch is dropped', () async {
    final slow = <String, Completer<CodeStructure>>{};
    final analysis = AnalysisController(
      analyzeCode: (path, _) => (slow[path] = Completer<CodeStructure>()).future,
    );
    final old = analysis.loadStructure(first);
    final current = analysis.loadStructure(second);
    slow['/tmp/one']!.complete(_code('/tmp/one'));
    await old;
    expect(analysis.structure.data, isNull);
    expect(analysis.structure.loading, isTrue);
    slow['/tmp/two']!.complete(_code('/tmp/two'));
    await current;
    expect(analysis.structure.data!.projectPath, '/tmp/two');
  });

  test('loads once, again when stale, and keeps errors until retried', () async {
    var reads = 0;
    var fail = false;
    final analysis = AnalysisController(analyzeCode: (path, _) async {
      reads++;
      if (fail) throw const FormatException('broken');
      return _code(path);
    });
    await analysis.loadStructure(first);
    await analysis.loadStructure(first);
    expect(reads, 1);
    analysis.markSourcesStale();
    expect(analysis.structure.needsLoad, isTrue);
    await analysis.loadStructure(first);
    expect(reads, 2);

    fail = true;
    await analysis.loadStructure(first, force: true);
    expect(analysis.structure.error, 'broken');
    expect(analysis.structure.needsLoad, isFalse);
  });

  test('packages share the structure scan and keep what pub.dev said', () async {
    var scans = 0;
    final analysis = AnalysisController(
      analyzeCode: (path, _) async {
        scans++;
        return _code(path);
      },
      analyzePackages: (code) async => PackageReport(
        projectPath: code.projectPath,
        packages: const [PackageInfo(name: 'dio', kind: PackageKind.direct)],
      ),
      checkOutdated: (_) async => const {'dio': OutdatedInfo(current: '1', latest: '2')},
    );
    await analysis.loadStructure(first);
    await analysis.loadPackages(first);
    expect(scans, 1);
    await analysis.checkUpdates(first);
    expect(analysis.packages.data!.packages.single.outdated!.hasNewer, isTrue);
    await analysis.loadPackages(first, force: true);
    expect(scans, 2);
    expect(analysis.packages.data!.packages.single.outdated!.hasNewer, isTrue);
  });

  test('a failed update check is reported', () async {
    final analysis = AnalysisController(
      checkOutdated: (_) async => throw const ProcessException('flutter', [], 'offline'),
    );
    await analysis.checkUpdates(first);
    expect(analysis.updatesError, 'offline');
    expect(analysis.checkingUpdates, isFalse);
  });

  test('opens the newest build and caches its report', () async {
    var opened = <String>[];
    final old = BuildFile(path: '/a/old.apk', size: 1, modified: DateTime(2026, 1, 1));
    var builds = [BuildFile(path: '/a/new.apk', size: 2, modified: DateTime(2026, 2, 1)), old];
    final analysis = AnalysisController(
      findBuilds: (_, _) async => builds,
      analyzeApp: (path) async {
        opened.add(path);
        return AppReport(path: path, kind: AppKind.apk, fileSize: 1, modified: DateTime(2026));
      },
    );
    await analysis.loadBuilds(first, const []);
    expect(analysis.selectedBuild, '/a/new.apk');
    await analysis.analyzeBuild(old);
    await analysis.analyzeBuild(builds.first);
    expect(opened, ['/a/new.apk', '/a/old.apk']);

    // Rebuilt in place: a new size means a new report.
    builds = [BuildFile(path: '/a/new.apk', size: 3, modified: DateTime(2026, 3, 1)), old];
    await analysis.loadBuilds(first, const []);
    expect(opened.last, '/a/new.apk');
    expect(opened, hasLength(3));

    builds = [];
    await analysis.loadBuilds(first, const []);
    expect(analysis.selectedBuild, isNull);
    expect(analysis.report.data, isNull);
  });

  test('lists builds from the project and its history, newest first', () async {
    final temp = Directory.systemTemp.createTempSync('flautima_builds_');
    addTearDown(() => temp.deleteSync(recursive: true));
    writeFiles(temp.path, {
      'build/app/outputs/flutter-apk/app-release.apk': 'a',
      'build/app/outputs/flutter-apk/app-release.apk.sha1': 'x',
      'build/app/outputs/bundle/release/app-release.aab': 'bb',
      'build/app/intermediates/bundle/x.aab': 'no',
      'build/ios/ipa/Runner.ipa': 'ccc',
      'artifacts/moved.apk': 'dddd',
    });
    File('${temp.path}/artifacts/moved.apk').setLastModifiedSync(DateTime(2030));
    final project = ProjectConfig.create(name: 'x', path: temp.path);
    final record = BuildRecord(
      id: 'r',
      projectId: project.id,
      environmentId: 'staging',
      kind: RunKind.apk,
      title: 't',
      status: RunStatus.success,
      startedAt: '2026-01-01T00:00:00Z',
      artifacts: ['${temp.path}/artifacts/moved.apk', '${temp.path}/gone.apk', '/etc/hosts'],
    );
    final found = await AnalysisController.findBuildFiles(project, [record]);
    expect(found.first.name, 'moved.apk');
    expect(found.map((b) => b.name),
        unorderedEquals(['moved.apk', 'app-release.apk', 'app-release.aab', 'Runner.ipa']));
  });

  test('source and package files are what make the analysis stale', () {
    expect(ProjectWatcher.affectsAnalysis('lib/main.dart'), isTrue);
    expect(ProjectWatcher.affectsAnalysis('packages/a/pubspec.yaml'), isTrue);
    expect(ProjectWatcher.affectsAnalysis('pubspec.lock'), isTrue);
    expect(ProjectWatcher.affectsAnalysis('assets/logo.png'), isFalse);
  });
}
