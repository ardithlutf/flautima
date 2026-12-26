import 'package:flutter/material.dart';

import '../../app.dart';
import '../../core/analysis_controller.dart';
import '../../core/app_controller.dart';
import '../../models/project_config.dart';
import '../widgets/common.dart';
import '../widgets/page_scaffold.dart';
import '../widgets/pressable.dart';
import '../widgets/segment_bar.dart';
import 'app_builds_tab.dart';
import 'packages_tab.dart';
import 'structure_tab.dart';

/// Code structure, packages and built apps of the active project.
class AnalyzePage extends StatelessWidget {
  const AnalyzePage({super.key});

  @override
  Widget build(BuildContext context) {
    final controller = AppScope.of(context);
    final project = controller.activeProject;
    if (project == null) {
      return const EmptyHint(
        icon: Icons.analytics_outlined,
        title: 'Nothing to analyze yet',
        message: 'Add a Flutter project first.',
      );
    }
    return ListenableBuilder(
      listenable: controller.analysis,
      builder: (context, _) => _body(context, controller, project),
    );
  }

  Widget _body(BuildContext context, AppController controller, ProjectConfig project) {
    final analysis = controller.analysis;
    final tab = analysis.tab;
    return PageScaffold(
      title: 'Analyze',
      subtitle: switch (tab) {
        AnalyzeTab.structure => 'The Dart code of ${project.name}',
        AnalyzeTab.packages => 'What ${project.name} depends on',
        AnalyzeTab.builds => 'What is inside ${project.name}’s builds',
      },
      actions: [
        SegmentBar<AnalyzeTab>(
          value: tab,
          onChanged: analysis.selectTab,
          options: const [
            SegmentOption(value: AnalyzeTab.structure, label: 'Structure', icon: Icons.account_tree_outlined),
            SegmentOption(value: AnalyzeTab.packages, label: 'Packages', icon: Icons.inventory_2_outlined),
            SegmentOption(value: AnalyzeTab.builds, label: 'App builds', icon: Icons.phone_android),
          ],
        ),
        IconAction(
          tooltip: 'Analyze again',
          icon: Icons.refresh,
          onTap: () => switch (tab) {
            AnalyzeTab.structure => analysis.loadStructure(project, force: true),
            AnalyzeTab.packages => analysis.loadPackages(project, force: true),
            AnalyzeTab.builds => analysis.loadBuilds(
              project,
              controller.state.historyFor(project.id),
              force: true,
            ),
          },
        ),
      ],
      // A new project starts with a fresh view: no old selection or search.
      child: KeyedSubtree(
        key: ValueKey('${project.id}-${tab.name}'),
        child: switch (tab) {
          AnalyzeTab.structure => StructureTab(project: project),
          AnalyzeTab.packages => PackagesTab(project: project),
          AnalyzeTab.builds => AppBuildsTab(project: project),
        },
      ),
    );
  }
}
