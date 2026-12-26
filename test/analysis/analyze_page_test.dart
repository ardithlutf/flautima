import 'dart:async';

import 'package:flautima/app.dart';
import 'package:flautima/core/analysis_controller.dart';
import 'package:flautima/core/app_controller.dart';
import 'package:flautima/models/analysis/app_report.dart';
import 'package:flautima/models/analysis/code_structure.dart';
import 'package:flautima/models/analysis/package_report.dart';
import 'package:flautima/models/app_state.dart';
import 'package:flautima/models/project_config.dart';
import 'package:flautima/services/keychain_service.dart';
import 'package:flautima/services/state_store.dart';
import 'package:flautima/ui/analyze/analyze_page.dart';
import 'package:flautima/ui/theme.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

class _MemoryStore extends StateStore {
  _MemoryStore(this._state) : super(rootPath: '/tmp/flautima_widget_test');

  AppState _state;

  @override
  Future<AppState> load() async => _state;

  @override
  Future<void> save(AppState state) async => _state = state;
}

CodeStructure _code() {
  SourceFile file(String path, int lines, [List<String> imports = const []]) => SourceFile(
        path: path,
        owner: '',
        lines: lines,
        bytes: lines * 30,
        imports: imports,
        usedPackages: const {'dio'},
      );
  final main = file('lib/main.dart', 120, ['lib/features/a_very_long_folder_name/a.dart']);
  final long = file('lib/features/a_very_long_folder_name/a.dart', 4200);
  long.importedBy.add(main.path);
  final root = FolderNode('', '');
  final lib = FolderNode('lib', 'lib')
    ..lines = 4320
    ..fileCount = 2
    ..files.add(main);
  final features = FolderNode('features', 'lib/features')..lines = 4200;
  final deep = FolderNode('a_very_long_folder_name', 'lib/features/a_very_long_folder_name')
    ..lines = 4200
    ..files.add(long);
  features.folders.add(deep);
  lib.folders.add(features);
  root.folders.add(lib);
  return CodeStructure(
    projectPath: '/tmp/demo',
    files: {main.path: main, long.path: long},
    root: root,
    cycles: [
      [long.path, main.path],
    ],
    unused: [long.path],
    totalLines: 4320,
    sourceFiles: 2,
    folderCount: 3,
  );
}

PackageReport _packages() => const PackageReport(
      projectPath: '/tmp/demo',
      packages: [
        PackageInfo(
          name: 'a_package_with_a_really_long_name_indeed',
          kind: PackageKind.direct,
          constraint: '^1.0.0',
          version: '1.0.0',
          source: 'git',
          sourceDetail: 'https://github.com/example/a-very-long-repository-name @ abcdef0',
          unusedHint: true,
          platforms: ['android', 'ios'],
        ),
        PackageInfo(name: 'dio', kind: PackageKind.direct, version: '5.0.0', source: 'pub.dev'),
      ],
      undeclared: [UndeclaredImport('meta', ['lib/main.dart'])],
    );

AppReport _app() {
  final report = AppReport(
    path: '/tmp/demo/build/app/outputs/flutter-apk/app-release.apk',
    kind: AppKind.apk,
    fileSize: 108 * 1024 * 1024,
    modified: DateTime(2026, 12, 1),
  )
    ..appId = 'com.example.a.rather.long.application.identifier'
    ..versionName = '1.4.4'
    ..versionCode = '147'
    ..manifestRead = true
    ..targetSdk = 35
    ..minSdk = 24
    ..categories = {
      SizeCategory.dartCode: const SizedItem('Dart code', compressed: 4000, size: 9000),
      SizeCategory.dex: const SizedItem('DEX (Java/Kotlin)', compressed: 1, size: 2),
    }
    ..downloadByAbi = {'arm64-v8a': 100, 'armeabi-v7a': 90, 'x86_64': 110}
    ..permissions = const [
      AppPermission(
        'com.google.android.finsky.permission.BIND_GET_INSTALL_REFERRER_SERVICE_AND_MORE',
      ),
      AppPermission('android.permission.READ_SMS', restricted: true, note: 'Reads text messages'),
    ]
    ..nativeLibs = const [
      NativeLibrary(
        abi: 'arm64-v8a',
        name: 'libimage_processing_util_jni_with_a_long_name.so',
        size: 10,
        compressed: 5,
        loadAlignment: 4096,
      ),
    ]
    ..findings = const [
      Finding(
        Severity.error,
        'Targets API 35; Google Play requires 36',
        'New apps and updates have needed API 36 since 31 August 2026.',
        link: 'https://developer.android.com/google/play/requirements/target-sdk',
        check: StoreCheck.targetSdk,
      ),
    ];
  return report;
}

AppController _controller(AnalysisController analysis) {
  final project = ProjectConfig.create(name: 'demo', path: '/tmp/demo');
  final state = AppState(
    onboardingComplete: true,
    projects: [project],
    activeProjectId: project.id,
  );
  final controller = AppController(
    store: _MemoryStore(state),
    keychain: InMemoryKeychain(),
    analysis: analysis,
  );
  controller.state = state;
  controller.ready = true;
  return controller;
}

/// The page at the width the shell leaves it in the smallest window (beside the
/// 218 px sidebar), so overflows fail the test.
Future<void> _open(WidgetTester tester, AnalysisController analysis, {double height = 720}) async {
  tester.view.physicalSize = Size(1080, height);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  final controller = _controller(analysis);
  addTearDown(controller.dispose);
  await tester.pumpWidget(AppScope(
    controller: controller,
    child: MaterialApp(
      theme: buildFlautimaTheme(),
      home: const Scaffold(
        body: Row(
          children: [
            SizedBox(width: 218),
            Expanded(child: AnalyzePage()),
          ],
        ),
      ),
    ),
  ));
  await tester.pump();
  await tester.pump();
}

AnalysisController _analysis() => AnalysisController(
      analyzeCode: (_, _) async => _code(),
      analyzePackages: (_) async => _packages(),
      checkOutdated: (_) async => const {
        'dio': OutdatedInfo(current: '5.0.0', latest: '6.0.0', discontinued: true),
      },
      analyzeApp: (_) async => _app(),
      findBuilds: (_, _) async => [
        BuildFile(
          path: '/tmp/demo/build/app/outputs/flutter-apk/app-release.apk',
          size: 108 * 1024 * 1024,
          modified: DateTime(2026, 12, 1),
        ),
      ],
    );

Future<void> _tap(WidgetTester tester, Finder finder) async {
  await tester.tap(finder);
  await tester.pump();
  await tester.pump();
}

void main() {
  testWidgets('the sidebar opens the page', (tester) async {
    tester.view.physicalSize = const Size(1600, 1000);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final controller = _controller(_analysis());
    addTearDown(controller.dispose);
    await tester.pumpWidget(FlautimaApp(controller: controller));
    await _tap(tester, find.text('Analyze'));
    expect(find.byType(AnalyzePage), findsOneWidget);
  });

  testWidgets('structure: tree, overview and file details', (tester) async {
    await _open(tester, _analysis());
    expect(find.text('Circular imports'), findsWidgets);
    expect(find.text('main.dart'), findsOneWidget);

    await _tap(tester, find.text('main.dart'));
    expect(find.text('Imported by'), findsOneWidget);
    expect(find.text('Nothing imports this file.'), findsOneWidget);

    // Following an import opens the folders around it in the tree.
    await _tap(tester, find.text('lib/features/a_very_long_folder_name/a.dart'));
    expect(find.text('a_very_long_folder_name'), findsOneWidget);
    expect(find.text('In a cycle of 2'), findsOneWidget);

    await tester.enterText(find.byType(TextField), 'nothing like this');
    await tester.pump();
    expect(find.text('No file matches'), findsOneWidget);
  });

  testWidgets('packages: rows, details and the update check', (tester) async {
    await _open(tester, _analysis());
    await _tap(tester, find.text('Packages'));
    expect(find.text('Imported but not in pubspec.yaml'), findsOneWidget);
    expect(find.textContaining('sends your package names to pub.dev'), findsOneWidget);
    expect(find.text('Discontinued'), findsNothing);

    await _tap(tester, find.text('a_package_with_a_really_long_name_indeed'));
    expect(find.text('Plugin platforms'), findsOneWidget);

    await _tap(tester, find.text('Check for updates'));
    expect(find.text('Discontinued'), findsOneWidget);
    expect(find.text('Outdated 1'), findsOneWidget);
  });

  testWidgets('app builds: every section of a report', (tester) async {
    await _open(tester, _analysis());
    await _tap(tester, find.text('App builds'));
    expect(find.text('com.example.a.rather.long.application.identifier'), findsOneWidget);
    expect(find.text('Targets API 35; Google Play requires 36'), findsOneWidget);

    await _tap(tester, find.text('Size'));
    expect(find.text('Where the space goes'), findsOneWidget);
    await _tap(tester, find.text('Permissions'));
    expect(find.text('Restricted'), findsOneWidget);
    await _tap(tester, find.text('Signing & store'));
    expect(find.text('Fails'), findsOneWidget);
    // The wide test font pushes the last section past the edge; the bar scrolls.
    await tester.ensureVisible(find.text('Native & assets'));
    await tester.pump();
    await _tap(tester, find.text('Native & assets'));
    expect(find.text('4 KB aligned'), findsOneWidget);
  });

  testWidgets('loading, empty and error states', (tester) async {
    final pending = Completer<CodeStructure>();
    var fail = true;
    await _open(
      tester,
      AnalysisController(
        analyzeCode: (_, _) => pending.future,
        analyzePackages: (_) async => throw const FormatException('unused'),
        findBuilds: (_, _) async {
          if (fail) throw const FormatException('disk on fire');
          return const [];
        },
      ),
    );
    expect(find.text('Reading the code…'), findsOneWidget);

    await _tap(tester, find.text('App builds'));
    expect(find.text('disk on fire'), findsOneWidget);
    fail = false;
    await _tap(tester, find.text('Try again'));
    expect(find.text('No builds found'), findsOneWidget);
    pending.complete(_code());
    await tester.pump();
  });

  testWidgets('adding or switching projects reads the new one', (tester) async {
    final read = <String>[];
    await _open(
      tester,
      AnalysisController(analyzeCode: (path, _) async {
        read.add(path);
        return _code();
      }),
    );
    final controller = AppScope.read(tester.element(find.byType(AnalyzePage)));
    // Adding a project makes it active without going through selectProject.
    await controller.registerProject(path: '/tmp/added', name: 'added');
    await tester.pump();
    await tester.pump();
    expect(read, ['/tmp/demo', '/tmp/added']);

    // Switching back, without the reset `selectProject` does: it would start
    // real git processes, which a widget test cannot wait for.
    controller.state.selectProject(controller.state.projects.first.id);
    await controller.setSetting('rebuild', 'now');
    await tester.pump();
    await tester.pump();
    expect(read, ['/tmp/demo', '/tmp/added', '/tmp/demo']);
  });

  testWidgets('a short window still lays out', (tester) async {
    await _open(tester, _analysis(), height: 480);
    for (final tab in ['Packages', 'App builds', 'Structure']) {
      await _tap(tester, find.text(tab));
    }
  });
}
