import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../app.dart';
import '../core/app_controller.dart';
import '../models/project_config.dart';
import 'analyze/analyze_page.dart';
import 'dashboard/dashboard_page.dart';
import 'history/history_page.dart';
import 'log_drawer.dart';
import 'onboarding/onboarding_page.dart';
import 'scheduler/scheduler_page.dart';
import 'settings/settings_page.dart';
import 'shell_nav.dart';
import 'theme.dart';
import 'widgets/key_bindings.dart';
import 'widgets/pressable.dart';
import 'widgets/project_avatar.dart';

class AppShell extends StatefulWidget {
  const AppShell({super.key});

  @override
  State<AppShell> createState() => _AppShellState();
}

class _AppShellState extends State<AppShell> {
  ShellPage _page = ShellPage.dashboard;

  /// Where Settings should open; a new object each time, so it can repeat.
  SettingsTarget? _target;

  void _select(ShellPage page, {SettingsSection? section}) {
    setState(() {
      _page = page;
      _target = section == null ? null : SettingsTarget(section);
    });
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
      ShellPage.settings => SettingsPage(target: _target),
    };

    SingleActivator key(LogicalKeyboardKey key) => SingleActivator(key, meta: true, includeRepeats: false);
    return KeyBindings(
      bindings: {
        key(LogicalKeyboardKey.digit1): () => _select(ShellPage.dashboard),
        key(LogicalKeyboardKey.digit2): () => _select(ShellPage.scheduler),
        key(LogicalKeyboardKey.digit3): () => _select(ShellPage.history),
        key(LogicalKeyboardKey.digit4): () => _select(ShellPage.analyze),
        key(LogicalKeyboardKey.digit5): () => _select(ShellPage.settings),
        key(LogicalKeyboardKey.comma): () => _select(ShellPage.settings),
        key(LogicalKeyboardKey.keyR): () => controller.refreshInspection(force: true),
        key(LogicalKeyboardKey.keyL): () {
          if (controller.activeRun != null) controller.toggleLogDrawer();
        },
      },
      child: ShellNav(
        open: _select,
        child: Scaffold(
          body: Row(
            children: [
              // Tab goes through the sidebar, then the page, then the log.
              FocusTraversalGroup(
                child: _Sidebar(page: _page, onSelect: _select),
              ),
              Expanded(
                child: Column(
                  children: [
                    Expanded(child: FocusTraversalGroup(child: page)),
                    if (controller.logDrawerOpen && controller.activeRun != null)
                      FocusTraversalGroup(child: const LogDrawer()),
                  ],
                ),
              ),
            ],
          ),
        ),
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
                Image.asset(
                  'assets/icon/logo_mark.png',
                  width: 30,
                  height: 30,
                  filterQuality: FilterQuality.medium,
                ),
                const SizedBox(width: 10),
                const Text(
                  'Flautima',
                  style: TextStyle(fontSize: AppText.title, fontWeight: FontWeight.w800, letterSpacing: -0.2),
                ),
              ],
            ),
          ),
          _NavItem(
            icon: Icons.dashboard_outlined,
            label: 'Dashboard',
            shortcut: '⌘1',
            selected: page == ShellPage.dashboard,
            onTap: () => onSelect(ShellPage.dashboard),
          ),
          _NavItem(
            icon: Icons.schedule_outlined,
            label: 'Scheduler',
            shortcut: '⌘2',
            selected: page == ShellPage.scheduler,
            onTap: () => onSelect(ShellPage.scheduler),
            badge: enabledJobs > 0 ? '$enabledJobs' : null,
          ),
          _NavItem(
            icon: Icons.history,
            label: 'Build History',
            shortcut: '⌘3',
            selected: page == ShellPage.history,
            onTap: () => onSelect(ShellPage.history),
          ),
          _NavItem(
            icon: Icons.analytics_outlined,
            label: 'Analyze',
            shortcut: '⌘4',
            selected: page == ShellPage.analyze,
            onTap: () => onSelect(ShellPage.analyze),
          ),
          _NavItem(
            icon: Icons.tune,
            label: 'Settings',
            shortcut: '⌘5',
            selected: page == ShellPage.settings,
            onTap: () => onSelect(ShellPage.settings),
          ),
          const Spacer(),
          const _BuildActivity(),
          if (project != null)
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
              child: _ProjectSwitcher(project: project),
            ),
          const Padding(
            padding: EdgeInsets.fromLTRB(18, 6, 18, 16),
            child: Text(
              'v1.0.0 · macOS',
              style: TextStyle(fontSize: AppText.caption, color: Palette.textMuted),
            ),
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
    required this.shortcut,
    this.badge,
  });

  final IconData icon;
  final String label;
  final bool selected;
  final VoidCallback onTap;
  final String shortcut;
  final String? badge;

  @override
  Widget build(BuildContext context) {
    final color = selected ? Palette.accent : Palette.textSecondary;
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 2),
      child: Pressable(
        color: selected ? Palette.accent.withValues(alpha: 0.1) : Palette.none,
        selected: selected,
        tooltip: '$label  $shortcut',
        onTap: onTap,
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
                    fontSize: AppText.body,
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
                    borderRadius: BorderRadius.circular(AppRadius.full),
                  ),
                  child: Text(
                    badge!,
                    style: const TextStyle(
                      fontSize: AppText.caption,
                      color: Palette.accent,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Queued and running builds, visible from every page.
class _BuildActivity extends StatelessWidget {
  const _BuildActivity();

  @override
  Widget build(BuildContext context) {
    final controller = AppScope.of(context);
    final pending = controller.runs.where((run) => run.isPending).toList();
    if (pending.isEmpty) return const SizedBox.shrink();
    final running = pending.where((run) => run.isRunning).length;
    final queued = pending.length - running;
    final ActiveRun shown = pending.firstWhere((run) => run.isRunning, orElse: () => pending.first);
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: AppSpace.md),
      child: Pressable(
        color: Palette.accent.withValues(alpha: 0.1),
        tooltip: 'Show the build log',
        onTap: () => controller.selectRun(shown),
        child: Padding(
          padding: const EdgeInsets.all(10),
          child: Row(
            children: [
              Icon(running > 0 ? Icons.autorenew : Icons.hourglass_empty, size: 16, color: Palette.accent),
              const SizedBox(width: AppSpace.sm),
              Expanded(
                child: Text(
                  [if (running > 0) '$running running', if (queued > 0) '$queued queued'].join(' · '),
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(fontSize: AppText.small, fontWeight: FontWeight.w700),
                ),
              ),
            ],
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
                ProjectAvatar(
                  project: candidate,
                  size: 18,
                  radius: AppRadius.xs,
                  fallback: const Icon(Icons.flutter_dash, size: 18, color: Palette.textMuted),
                ),
                const SizedBox(width: 8),
                Flexible(
                  child: Text(
                    candidate.name,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(fontSize: AppText.body),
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
              Text(
                'Add project…',
                style: TextStyle(fontSize: AppText.body, color: Palette.accent),
              ),
            ],
          ),
        ),
      ],
      child: Container(
        padding: const EdgeInsets.all(10),
        decoration: BoxDecoration(
          color: Palette.surfaceHigh,
          borderRadius: BorderRadius.circular(AppRadius.lg),
          border: Border.all(color: Palette.border),
        ),
        child: Row(
          children: [
            ProjectAvatar(
              project: project,
              size: 28,
              radius: AppRadius.sm,
              fallback: const Icon(Icons.flutter_dash, size: 18, color: Palette.accent),
            ),
            const SizedBox(width: 8),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    project.name,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(fontSize: AppText.body, fontWeight: FontWeight.w700),
                  ),
                  Text(
                    _baseName(project.path),
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(fontSize: AppText.caption, color: Palette.textMuted),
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
