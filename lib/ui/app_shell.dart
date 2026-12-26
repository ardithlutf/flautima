import 'package:flutter/material.dart';

import '../app.dart';
import '../models/project_config.dart';
import 'analyze/analyze_page.dart';
import 'dashboard/dashboard_page.dart';
import 'history/history_page.dart';
import 'log_drawer.dart';
import 'onboarding/onboarding_page.dart';
import 'scheduler/scheduler_page.dart';
import 'settings/settings_page.dart';
import 'theme.dart';

enum ShellPage { dashboard, scheduler, history, analyze, settings }

class AppShell extends StatefulWidget {
  const AppShell({super.key});

  @override
  State<AppShell> createState() => _AppShellState();
}

class _AppShellState extends State<AppShell> {
  ShellPage _page = ShellPage.dashboard;

  void _select(ShellPage page) {
    setState(() => _page = page);
    final controller = AppScope.read(context);
    if (page == ShellPage.dashboard) controller.refreshInspection();
    if (page == ShellPage.scheduler) controller.refreshLaunchdStatus();
  }

  @override
  Widget build(BuildContext context) {
    final controller = AppScope.of(context);
    if (!controller.ready) {
      return const Scaffold(body: Center(child: CircularProgressIndicator()));
    }
    if (!controller.state.onboardingComplete || controller.addProjectFlow) {
      return OnboardingPage(
        onDone: () {
          setState(() => _page = ShellPage.dashboard);
          controller.refreshInspection();
        },
      );
    }

    final page = switch (_page) {
      ShellPage.dashboard => const DashboardPage(),
      ShellPage.scheduler => const SchedulerPage(),
      ShellPage.history => const HistoryPage(),
      ShellPage.analyze => const AnalyzePage(),
      ShellPage.settings => const SettingsPage(),
    };

    return Scaffold(
      body: Row(
        children: [
          _Sidebar(page: _page, onSelect: _select),
          Expanded(
            child: Column(
              children: [
                Expanded(child: page),
                if (controller.logDrawerOpen && controller.activeRun != null) const LogDrawer(),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _Sidebar extends StatelessWidget {
  const _Sidebar({required this.page, required this.onSelect});

  final ShellPage page;
  final ValueChanged<ShellPage> onSelect;

  @override
  Widget build(BuildContext context) {
    final controller = AppScope.of(context);
    final project = controller.activeProject;
    final enabledJobs = controller.state.jobs.where((job) => job.enabled).length;

    return Container(
      width: 218,
      decoration: const BoxDecoration(
        color: Palette.surface,
        border: Border(right: BorderSide(color: Palette.border)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(18, 22, 18, 20),
            child: Row(
              children: [
                Container(
                  width: 30,
                  height: 30,
                  decoration: BoxDecoration(
                    gradient: const LinearGradient(colors: [Palette.accent, Palette.accentDeep]),
                    borderRadius: BorderRadius.circular(8),
                  ),
                  child: const Icon(Icons.bolt_rounded, size: 18, color: Color(0xFF04202F)),
                ),
                const SizedBox(width: 10),
                const Text(
                  'Flautima',
                  style: TextStyle(fontSize: 16, fontWeight: FontWeight.w800, letterSpacing: -0.2),
                ),
              ],
            ),
          ),
          _NavItem(
            icon: Icons.dashboard_outlined,
            label: 'Dashboard',
            selected: page == ShellPage.dashboard,
            onTap: () => onSelect(ShellPage.dashboard),
          ),
          _NavItem(
            icon: Icons.schedule_outlined,
            label: 'Scheduler',
            selected: page == ShellPage.scheduler,
            onTap: () => onSelect(ShellPage.scheduler),
            badge: enabledJobs > 0 ? '$enabledJobs' : null,
          ),
          _NavItem(
            icon: Icons.history,
            label: 'Build History',
            selected: page == ShellPage.history,
            onTap: () => onSelect(ShellPage.history),
          ),
          _NavItem(
            icon: Icons.analytics_outlined,
            label: 'Analyze',
            selected: page == ShellPage.analyze,
            onTap: () => onSelect(ShellPage.analyze),
          ),
          _NavItem(
            icon: Icons.tune,
            label: 'Settings',
            selected: page == ShellPage.settings,
            onTap: () => onSelect(ShellPage.settings),
          ),
          const Spacer(),
          if (project != null)
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
              child: _ProjectSwitcher(project: project),
            ),
          const Padding(
            padding: EdgeInsets.fromLTRB(18, 6, 18, 16),
            child: Text('v1.0.0 · macOS', style: TextStyle(fontSize: 11, color: Palette.textMuted)),
          ),
        ],
      ),
    );
  }
}

class _NavItem extends StatelessWidget {
  const _NavItem({
    required this.icon,
    required this.label,
    required this.selected,
    required this.onTap,
    this.badge,
  });

  final IconData icon;
  final String label;
  final bool selected;
  final VoidCallback onTap;
  final String? badge;

  @override
  Widget build(BuildContext context) {
    final color = selected ? Palette.accent : Palette.textSecondary;
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 2),
      child: Material(
        color: selected ? Palette.accent.withValues(alpha: 0.1) : Colors.transparent,
        borderRadius: BorderRadius.circular(9),
        child: InkWell(
          onTap: onTap,
          borderRadius: BorderRadius.circular(9),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
            child: Row(
              children: [
                Icon(icon, size: 18, color: color),
                const SizedBox(width: 10),
                Expanded(
                  child: Text(
                    label,
                    style: TextStyle(
                      fontSize: 13,
                      fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
                      color: selected ? Palette.text : Palette.textSecondary,
                    ),
                  ),
                ),
                if (badge != null)
                  Container(
                    padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 1),
                    decoration: BoxDecoration(
                      color: Palette.accent.withValues(alpha: 0.18),
                      borderRadius: BorderRadius.circular(999),
                    ),
                    child: Text(
                      badge!,
                      style: const TextStyle(
                        fontSize: 11,
                        color: Palette.accent,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

String _baseName(String path) {
  final parts = path.split('/').where((part) => part.isNotEmpty).toList();
  return parts.isEmpty ? path : parts.last;
}

class _ProjectSwitcher extends StatelessWidget {
  const _ProjectSwitcher({required this.project});

  final ProjectConfig project;

  @override
  Widget build(BuildContext context) {
    final controller = AppScope.of(context);
    final projects = controller.state.projects;
    return PopupMenuButton<String>(
      tooltip: 'Switch project',
      offset: const Offset(0, -8),
      onSelected: (value) {
        if (value == '__add__') {
          controller.beginAddProjectFlow();
          return;
        }
        controller.selectProject(value);
      },
      itemBuilder: (context) => [
        for (final candidate in projects)
          PopupMenuItem<String>(
            value: candidate.id,
            child: Row(
              children: [
                Icon(
                  candidate.id == project.id ? Icons.radio_button_checked : Icons.radio_button_unchecked,
                  size: 15,
                  color: candidate.id == project.id ? Palette.accent : Palette.textMuted,
                ),
                const SizedBox(width: 8),
                Flexible(
                  child: Text(
                    candidate.name,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(fontSize: 13),
                  ),
                ),
              ],
            ),
          ),
        const PopupMenuDivider(),
        const PopupMenuItem<String>(
          value: '__add__',
          child: Row(
            children: [
              Icon(Icons.add, size: 16, color: Palette.accent),
              SizedBox(width: 8),
              Text('Add project…', style: TextStyle(fontSize: 13, color: Palette.accent)),
            ],
          ),
        ),
      ],
      child: Container(
        padding: const EdgeInsets.all(10),
        decoration: BoxDecoration(
          color: Palette.surfaceHigh,
          borderRadius: BorderRadius.circular(10),
          border: Border.all(color: Palette.border),
        ),
        child: Row(
          children: [
            const Icon(Icons.flutter_dash, size: 18, color: Palette.accent),
            const SizedBox(width: 8),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    project.name,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(fontSize: 12.5, fontWeight: FontWeight.w700),
                  ),
                  Text(
                    _baseName(project.path),
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(fontSize: 11, color: Palette.textMuted),
                  ),
                ],
              ),
            ),
            const Icon(Icons.unfold_more, size: 15, color: Palette.textMuted),
          ],
        ),
      ),
    );
  }
}

