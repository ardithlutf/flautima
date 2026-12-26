import 'package:flutter/material.dart';

import '../../app.dart';
import '../widgets/common.dart';
import 'app_header.dart';
import 'env_selector.dart';
import 'git_graph_panel.dart';
import 'quick_actions.dart';

/// DSH: project header, environment selector, quick actions and git graph.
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
    return Scrollbar(
      child: SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(24, 22, 24, 28),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: const [
            AppHeader(),
            SizedBox(height: 16),
            EnvSelector(),
            SizedBox(height: 16),
            QuickActions(),
            SizedBox(height: 16),
            GitGraphPanel(),
          ],
        ),
      ),
    );
  }
}
