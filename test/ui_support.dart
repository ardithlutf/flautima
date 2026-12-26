import 'package:flautima/app.dart';
import 'package:flautima/core/app_controller.dart';
import 'package:flautima/models/app_state.dart';
import 'package:flautima/models/build_record.dart';
import 'package:flautima/models/project_config.dart';
import 'package:flautima/services/keychain_service.dart';
import 'package:flautima/services/state_store.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

class MemoryStore extends StateStore {
  MemoryStore(this.saved) : super(rootPath: '/tmp/flautima_widget_test');

  AppState saved;

  @override
  Future<AppState> load() async => saved;

  @override
  Future<void> save(AppState state) async => saved = state;
}

/// Records what the UI asked for instead of building anything.
class FakeController extends AppController {
  FakeController(AppState state, {super.analysis})
      : super(store: MemoryStore(state), keychain: InMemoryKeychain()) {
    this.state = state;
    ready = true;
  }

  int refreshes = 0;
  final List<BuildRecord> opened = [];

  @override
  Future<void> refreshInspection({bool force = false}) async => refreshes++;

  @override
  Future<void> refreshLaunchdStatus() async {}

  @override
  Future<void> syncDetected() async {}

  @override
  Future<void> openHistoryRecord(BuildRecord record) async => opened.add(record);
}

ProjectConfig demoProject() => ProjectConfig.create(name: 'demo', path: '/tmp/flautima_no_such_project');

AppState stateWith(ProjectConfig project, {List<BuildRecord>? history}) => AppState(
      onboardingComplete: true,
      projects: [project],
      activeProjectId: project.id,
      history: history,
    );

BuildRecord record(
  ProjectConfig project,
  String id, {
  String kind = RunKind.apk,
  String status = RunStatus.success,
  Duration ago = const Duration(minutes: 5),
  String? error,
  List<String> artifacts = const [],
}) {
  final start = DateTime.now().subtract(ago);
  return BuildRecord(
    id: id,
    projectId: project.id,
    environmentId: project.environments.first.id,
    kind: kind,
    title: 'Run $id',
    status: status,
    startedAt: start.toUtc().toIso8601String(),
    finishedAt: start.add(const Duration(minutes: 2)).toUtc().toIso8601String(),
    artifacts: artifacts,
    meta: {'error': ?error},
  );
}

/// The whole app at the smallest window size.
Future<void> pumpApp(WidgetTester tester, AppController controller, {Size size = const Size(1080, 720)}) async {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  addTearDown(controller.dispose);
  await tester.pumpWidget(FlautimaApp(controller: controller));
  await tester.pump();
}
