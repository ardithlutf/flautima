import 'package:flautima/core/analysis_controller.dart';
import 'package:flautima/core/app_controller.dart';
import 'package:flautima/models/build_record.dart';
import 'package:flautima/ui/analyze/analyze_page.dart';
import 'package:flautima/ui/dashboard/dashboard_page.dart';
import 'package:flautima/ui/history/history_page.dart';
import 'package:flautima/ui/log_drawer.dart';
import 'package:flautima/ui/scheduler/scheduler_page.dart';
import 'package:flautima/ui/settings/settings_page.dart';
import 'package:flautima/ui/widgets/pressable.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

import 'ui_support.dart';

Future<void> _command(WidgetTester tester, LogicalKeyboardKey key) async {
  await tester.sendKeyDownEvent(LogicalKeyboardKey.metaLeft);
  await tester.sendKeyEvent(key);
  await tester.sendKeyUpEvent(LogicalKeyboardKey.metaLeft);
  await tester.pump();
  await tester.pump();
}

FakeController _controller() => FakeController(
      stateWith(demoProject()),
      analysis: AnalysisController(
        analyzeCode: (_, _) async => throw const FormatException('nothing to read'),
      ),
    );

void main() {
  testWidgets('command shortcuts open the pages, also while typing', (tester) async {
    await pumpApp(tester, _controller());
    for (final (key, page) in [
      (LogicalKeyboardKey.digit2, SchedulerPage),
      (LogicalKeyboardKey.digit3, HistoryPage),
      (LogicalKeyboardKey.digit4, AnalyzePage),
      (LogicalKeyboardKey.digit5, SettingsPage),
      (LogicalKeyboardKey.digit1, DashboardPage),
      (LogicalKeyboardKey.comma, SettingsPage),
    ]) {
      await _command(tester, key);
      expect(find.byType(page), findsOneWidget, reason: key.keyLabel);
    }
    await tester.showKeyboard(find.byType(EditableText).first);
    await _command(tester, LogicalKeyboardKey.digit1);
    expect(find.byType(DashboardPage), findsOneWidget);
  });

  testWidgets('shortcuts are off while a dialog is open', (tester) async {
    await pumpApp(tester, _controller());
    await tester.tap(find.text('Change'));
    await tester.pumpAndSettle();
    expect(find.text('Apply options'), findsOneWidget);
    await _command(tester, LogicalKeyboardKey.digit5);
    expect(find.byType(SettingsPage), findsNothing);
    expect(find.text('Apply options'), findsOneWidget);
  });

  testWidgets('command-L hides and shows the log; command-R refreshes', (tester) async {
    final controller = _controller();
    await pumpApp(tester, controller);
    await _command(tester, LogicalKeyboardKey.keyL); // Nothing to show yet.
    expect(find.byType(LogDrawer), findsNothing);

    controller.runs.add(ActiveRun(
      id: 'r',
      title: 'Build',
      kind: RunKind.apk,
      status: RunStatus.success,
      startedAt: DateTime.now(),
    ));
    controller.selectRun(controller.runs.single);
    await tester.pump();
    expect(find.byType(LogDrawer), findsOneWidget);
    await _command(tester, LogicalKeyboardKey.keyL);
    expect(find.byType(LogDrawer), findsNothing);
    await _command(tester, LogicalKeyboardKey.keyL);
    expect(find.byType(LogDrawer), findsOneWidget);

    // Resizing works without a drag.
    final before = tester.getSize(find.byType(LogDrawer)).height;
    await tester.tap(find.byTooltip('Larger log'));
    await tester.pump();
    expect(tester.getSize(find.byType(LogDrawer)).height, greaterThan(before));

    final count = controller.refreshes;
    await _command(tester, LogicalKeyboardKey.keyR);
    expect(controller.refreshes, count + 1);
  });

  testWidgets('screen readers hear which page and destination are selected', (tester) async {
    final semantics = tester.ensureSemantics();
    await pumpApp(tester, _controller());
    expect(
      tester.getSemantics(find.text('Dashboard')),
      containsSemantics(label: 'Dashboard', isButton: true, isSelected: true, hasTapAction: true),
    );
    expect(tester.getSemantics(find.text('Analyze')), containsSemantics(isButton: true, isSelected: false));
    expect(
      tester.getSemantics(find.text('APK file')),
      containsSemantics(isButton: true, isSelected: true, isInMutuallyExclusiveGroup: true),
    );
    semantics.dispose();
  });

  testWidgets('tab moves a visible focus ring and return activates', (tester) async {
    await pumpApp(tester, _controller());
    int? ringed() {
      final boxes = tester.widgetList<Pressable>(find.byType(Pressable)).toList();
      final focused = [
        for (var i = 0; i < boxes.length; i++)
          if (find
              .descendant(
                of: find.byWidget(boxes[i]),
                matching: find.byWidgetPredicate((w) =>
                    w is DecoratedBox &&
                    w.position == DecorationPosition.foreground &&
                    (w.decoration as BoxDecoration).border != null),
              )
              .evaluate()
              .isNotEmpty)
            i,
      ];
      expect(focused.length, lessThan(2));
      return focused.firstOrNull;
    }

    expect(ringed(), isNull);
    await tester.sendKeyEvent(LogicalKeyboardKey.tab);
    await tester.pump();
    expect(ringed(), 0); // Dashboard
    await tester.sendKeyEvent(LogicalKeyboardKey.tab);
    await tester.pump();
    expect(ringed(), 1); // Scheduler
    await tester.sendKeyEvent(LogicalKeyboardKey.enter);
    await tester.pump();
    expect(find.byType(SchedulerPage), findsOneWidget);
  });
}
