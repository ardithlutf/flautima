import 'package:flutter/material.dart';

import '../../app.dart';
import '../theme.dart';
import '../widgets/common.dart';
import 'app_header.dart';
import 'git_graph_panel.dart';
import 'recent_builds.dart';
import 'ship_card.dart';
import 'status_strip.dart';

/// DSH: project header, build status, the ship card and recent activity.
class DashboardPage extends StatelessWidget {
  const DashboardPage({super.key});

  @override
  Widget build(BuildContext context) {
    final controller = AppScope.of(context);
    final project = controller.activeProject;
    if (project == null) {
      return EmptyHint(
        icon: Icons.folder_open,
        title: 'No Flutter project registered',
        message: 'Add a Flutter project folder to start building and uploading.',
        action: FilledButton.icon(
          onPressed: controller.beginAddProjectFlow,
          icon: const Icon(Icons.add, size: 16),
          label: const Text('Add project'),
        ),
      );
    }
    return SingleChildScrollView(
      padding: const EdgeInsets.all(AppSpace.xl),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          const AppHeader(),
          const SizedBox(height: AppSpace.lg),
          const StatusStrip(),
          ShipCard(key: ValueKey(project.id)),
          const SizedBox(height: AppSpace.lg),
          const Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(flex: 3, child: RecentBuilds()),
              SizedBox(width: AppSpace.lg),
              Expanded(flex: 2, child: ScheduledSummary()),
            ],
          ),
          const SizedBox(height: AppSpace.lg),
          const GitGraphPanel(),
        ],
      ),
    );
  }
}
