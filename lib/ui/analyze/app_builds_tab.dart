import 'package:flutter/material.dart';

import '../../app.dart';
import '../../core/analysis_controller.dart';
import '../../models/analysis/app_report.dart';
import '../../models/project_config.dart';
import '../../util/format.dart';
import '../theme.dart';
import '../widgets/common.dart';
import '../widgets/pressable.dart';
import 'analyze_widgets.dart';
import 'app_report_view.dart';

/// The project's APKs, app bundles and IPAs, and what is inside one.
class AppBuildsTab extends StatefulWidget {
  const AppBuildsTab({super.key, required this.project});

  final ProjectConfig project;

  @override
  State<AppBuildsTab> createState() => _AppBuildsTabState();
}

class _AppBuildsTabState extends State<AppBuildsTab> {
  @override
  void initState() {
    super.initState();
    // Builds made outside Flautima are not watched, so look on every visit.
    WidgetsBinding.instance.addPostFrameCallback((_) => _load());
  }

  void _load() {
    if (!mounted) return;
    final controller = AppScope.read(context);
    controller.analysis.loadBuilds(widget.project, controller.state.historyFor(widget.project.id));
  }

  @override
  Widget build(BuildContext context) {
    final analysis = AppScope.of(context).analysis;
    if (!analysis.isFor(widget.project) || analysis.builds.needsLoad) {
      WidgetsBinding.instance.addPostFrameCallback((_) => _load());
    }
    return LoadableView<List<BuildFile>>(
      loadable: analysis.builds,
      loadingLabel: 'Looking for builds…',
      onRetry: _load,
      builder: (builds) {
        if (builds.isEmpty) {
          return const EmptyHint(
            icon: Icons.inventory_2_outlined,
            title: 'No builds found',
            message:
                'Build an APK, app bundle or IPA (from the Dashboard or with Flutter) '
                'and it appears here.',
          );
        }
        return Padding(
          padding: const EdgeInsets.fromLTRB(24, 6, 24, 20),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              SizedBox(width: 220, child: _list(analysis, builds)),
              const SizedBox(width: 12),
              Expanded(child: _report(analysis, builds)),
            ],
          ),
        );
      },
    );
  }

  Widget _list(AnalysisController analysis, List<BuildFile> builds) {
    return SectionCard(
      padding: const EdgeInsets.all(6),
      child: Material(
        type: MaterialType.transparency,
        child: ListView.builder(
          itemCount: builds.length,
          itemBuilder: (context, index) {
            final build = builds[index];
            final selected = build.path == analysis.selectedBuild;
            return Tooltip(
              message: build.path,
              waitDuration: const Duration(milliseconds: 700),
              child: Pressable(
                onTap: () => analysis.analyzeBuild(build),
                selected: selected,
                child: Container(
                  padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
                  decoration: BoxDecoration(
                    color: selected ? Palette.accent.withValues(alpha: 0.14) : null,
                    borderRadius: BorderRadius.circular(AppRadius.md),
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        build.name,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: AppText.body,
                          fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
                        ),
                      ),
                      Text(
                        '${formatBytes(build.size)} · ${relativeTime(build.modified)}',
                        style: const TextStyle(fontSize: AppText.caption, color: Palette.textMuted),
                      ),
                    ],
                  ),
                ),
              ),
            );
          },
        ),
      ),
    );
  }

  Widget _report(AnalysisController analysis, List<BuildFile> builds) {
    return LoadableView<AppReport>(
      loadable: analysis.report,
      loadingLabel: 'Opening the build…',
      onRetry: () {
        final build = builds.where((b) => b.path == analysis.selectedBuild).firstOrNull;
        if (build != null) analysis.analyzeBuild(build);
      },
      builder: (report) => AppReportView(report: report),
    );
  }
}
