import 'package:flautima/app.dart';
import 'package:flautima/core/app_controller.dart';
import 'package:flautima/models/app_state.dart';
import 'package:flautima/models/build_record.dart';
import 'package:flautima/services/keychain_service.dart';
import 'package:flautima/services/process_runner.dart';
import 'package:flautima/services/state_store.dart';
import 'package:flautima/ui/log_drawer.dart';
import 'package:flautima/ui/theme.dart';
import 'package:flautima/ui/widgets/log_view.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

class _MemoryStore extends StateStore {
  _MemoryStore() : super(rootPath: '/tmp/flautima_widget_test');

  AppState saved = AppState();

  @override
  Future<AppState> load() async => saved;

  @override
  Future<void> save(AppState state) async => saved = state;
}

void main() {
  group('log view', () {
    final lines = <LogLine>[];
    var revision = 0;
    late StateSetter redraw;

    Future<ScrollPosition> pump(WidgetTester tester) async {
      lines
        ..clear()
        ..addAll([for (var i = 0; i < 200; i++) LogLine('line $i')]);
      await tester.pumpWidget(MaterialApp(
        theme: buildFlautimaTheme(),
        home: Scaffold(
          body: SizedBox(
            height: 300,
            child: StatefulBuilder(builder: (context, setState) {
              redraw = setState;
              return LogView(lines: lines, revision: revision);
            }),
          ),
        ),
      ));
      await tester.pumpAndSettle();
      return tester.widget<ListView>(find.byType(ListView)).controller!.position;
    }

    /// The list is mutated in place, as a running build does.
    Future<void> append(WidgetTester tester, int count) async {
      redraw(() {
        for (var i = 0; i < count; i++) {
          lines.add(LogLine('new ${lines.length}'));
        }
        revision++;
      });
      await tester.pumpAndSettle();
    }

    testWidgets('follows new output, also after old lines are trimmed', (tester) async {
      final position = await pump(tester);
      expect(position.pixels, position.maxScrollExtent);

      await append(tester, 50);
      expect(position.pixels, position.maxScrollExtent);
      expect(find.text('new 249'), findsOneWidget);

      redraw(() {
        lines.removeRange(0, 100);
        lines.addAll([for (var i = 0; i < 100; i++) LogLine('later $i')]);
        revision++;
      });
      await tester.pumpAndSettle();
      expect(find.text('later 99'), findsOneWidget);
    });

    testWidgets('stays put once scrolled up, until asked to jump back', (tester) async {
      final position = await pump(tester);
      await tester.drag(find.byType(ListView), const Offset(0, 500));
      await tester.pumpAndSettle();
      final reading = position.pixels;

      await append(tester, 50);
      expect(position.pixels, reading);

      await tester.tap(find.text('Jump to latest'));
      await tester.pumpAndSettle();
      expect(position.pixels, position.maxScrollExtent);
      expect(find.text('Jump to latest'), findsNothing);
    });
  });

  testWidgets('the selected tab is scrolled into view', (tester) async {
    tester.view.physicalSize = const Size(1080, 720); // The smallest window.
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final controller = AppController(store: _MemoryStore(), keychain: InMemoryKeychain());
    addTearDown(controller.dispose);
    for (var i = 1; i <= 5; i++) {
      controller.runs.add(ActiveRun(
        id: 'r$i',
        title: 'Run $i',
        kind: RunKind.apk,
        status: RunStatus.success,
        startedAt: DateTime.now(),
        environmentLabel: 'Development $i',
      ));
    }

    await tester.pumpWidget(AppScope(
      controller: controller,
      child: MaterialApp(
        theme: buildFlautimaTheme(),
        home: const Scaffold(
          body: Column(children: [Expanded(child: SizedBox()), LogDrawer()]),
        ),
      ),
    ));

    for (final run in [controller.runs.last, controller.runs.first]) {
      controller.selectRun(run);
      await tester.pumpAndSettle();
      final label = find.textContaining('APK · ${run.environmentLabel}');
      // Hit testable only while inside the visible part of the tab strip.
      expect(label.hitTestable(), findsOneWidget);
    }
  });

  testWidgets('the panel resizes, stays within the window and remembers its height', (tester) async {
    tester.view.physicalSize = const Size(1280, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final store = _MemoryStore();
    final controller = AppController(store: store, keychain: InMemoryKeychain());
    final run = ActiveRun(
      id: 'r1',
      title: 'Build APK · Development',
      kind: RunKind.apk,
      status: RunStatus.failed,
      startedAt: DateTime.now(),
    )
      ..errorHeadline = 'Gradle failed'
      ..errorSuggestion = 'Read the log.'
      ..artifacts.add('/tmp/app.apk');
    controller.runs.add(run);
    controller.selectRun(run);
    addTearDown(controller.dispose);

    await tester.pumpWidget(AppScope(
      controller: controller,
      child: MaterialApp(
        theme: buildFlautimaTheme(),
        home: const Scaffold(
          body: Column(children: [Expanded(child: SizedBox()), LogDrawer()]),
        ),
      ),
    ));
    await tester.pump();
    double height() => tester.getSize(find.byType(LogDrawer)).height;
    final handle = find.byKey(LogDrawer.resizeHandle);
    expect(height(), LogDrawer.defaultHeight);

    Future<void> dragBy(double dy) async {
      await tester.timedDrag(handle, Offset(0, dy), const Duration(milliseconds: 200));
      await tester.pumpAndSettle();
    }

    await dragBy(-200);
    final taller = height();
    expect(taller, greaterThan(LogDrawer.defaultHeight + 150));
    expect(store.saved.settings[SettingKeys.logPanelHeight], '${taller.round()}');

    await dragBy(-2000);
    expect(height(), 900 - LogDrawer.pageReserve);
    await dragBy(2000);
    expect(height(), LogDrawer.minHeight);
    expect(tester.takeException(), isNull, reason: 'the error card must fit the smallest panel');

    // A smaller window shrinks a tall panel.
    await dragBy(-2000);
    tester.view.physicalSize = const Size(1280, 720);
    await tester.pumpAndSettle();
    expect(height(), 720 - LogDrawer.pageReserve);

    await tester.tap(handle);
    await tester.pump(const Duration(milliseconds: 80));
    await tester.tap(handle);
    await tester.pumpAndSettle();
    expect(height(), LogDrawer.defaultHeight);

    await tester.tap(find.byTooltip('Collapse log'));
    await tester.pumpAndSettle();
    expect(height(), lessThan(50));
  });
}
