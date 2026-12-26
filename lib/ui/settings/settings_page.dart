import 'package:flutter/material.dart';

import '../../app.dart';
import '../../models/app_state.dart';
import '../../models/project_config.dart';
import '../../services/build_scheduler.dart';
import '../shell_nav.dart';
import '../theme.dart';
import '../widgets/common.dart';
import '../widgets/form_widgets.dart';
import '../widgets/notice.dart';
import '../widgets/page_scaffold.dart';
import '../widgets/pressable.dart';
import '../widgets/segment_bar.dart';
import 'credentials_cards.dart';
import 'env_editor.dart';
import 'uninstall_card.dart';

/// SET: environment mappings, Keychain credentials and general preferences.
/// One scrolling page with a list of its sections beside it.
class SettingsPage extends StatefulWidget {
  const SettingsPage({super.key, this.target});

  /// The section another page asked for.
  final SettingsTarget? target;

  @override
  State<SettingsPage> createState() => _SettingsPageState();
}

class _SettingsPageState extends State<SettingsPage> {
  static const Map<SettingsSection, (IconData, String, String)> _sections = {
    SettingsSection.environments: (
      Icons.layers_outlined,
      'Environments',
      'The flavor, entry point and Play track of each environment. Your project files are not changed.',
    ),
    SettingsSection.credentials: (
      Icons.key,
      'Credentials',
      'Kept in the macOS Keychain, never in logs or in Flautima’s own files.',
    ),
    SettingsSection.general: (Icons.tune, 'General', 'For all projects.'),
    SettingsSection.uninstall: (
      Icons.delete_forever_outlined,
      'Uninstall',
      'Remove Flautima and everything it stored on this Mac. Your projects are never touched.',
    ),
  };

  final Map<SettingsSection, GlobalKey> _keys = {
    for (final section in SettingsSection.values) section: GlobalKey(),
  };
  String? _envId;

  @override
  void initState() {
    super.initState();
    _goToTarget();
  }

  @override
  void didUpdateWidget(SettingsPage oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!identical(widget.target, oldWidget.target)) _goToTarget();
  }

  void _goToTarget() {
    final section = widget.target?.section;
    if (section == null) return;
    WidgetsBinding.instance.addPostFrameCallback((_) => _goTo(section));
  }

  void _goTo(SettingsSection section) {
    final target = _keys[section]!.currentContext;
    if (!mounted || target == null) return;
    Scrollable.ensureVisible(target, duration: AppMotion.quick(context), curve: Curves.easeOut);
  }

  Widget _section(SettingsSection section, List<Widget> children) {
    final (icon, title, subtitle) = _sections[section]!;
    return Padding(
      key: _keys[section],
      padding: const EdgeInsets.only(bottom: AppSpace.xxl),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Icon(icon, size: 18, color: Palette.accent),
              const SizedBox(width: AppSpace.sm),
              Semantics(header: true, child: Text(title, style: Theme.of(context).textTheme.titleMedium)),
            ],
          ),
          Text(subtitle, style: Theme.of(context).textTheme.bodySmall),
          const SizedBox(height: AppSpace.md),
          ...children,
        ],
      ),
    );
  }

  Widget _nav(bool hasProject) {
    return SizedBox(
      width: 176,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          for (final entry in _sections.entries)
            if (hasProject || entry.key == SettingsSection.uninstall)
              Pressable(
                onTap: () => _goTo(entry.key),
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: AppSpace.md, vertical: AppSpace.sm),
                  child: Row(
                    children: [
                      Icon(entry.value.$1, size: 16, color: Palette.textSecondary),
                      const SizedBox(width: AppSpace.sm),
                      Expanded(
                        child: Text(
                          entry.value.$2,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(fontSize: AppText.body),
                        ),
                      ),
                    ],
                  ),
                ),
              ),
        ],
      ),
    );
  }

  List<Widget> _environments(ProjectConfig project) {
    final selected = project.environments.any((env) => env.id == _envId)
        ? _envId!
        : AppScope.of(context).activeEnvironment?.id ?? '';
    return [
      Align(
        alignment: Alignment.centerLeft,
        child: SegmentBar<String>(
          value: selected,
          onChanged: (id) => setState(() => _envId = id),
          options: [for (final env in project.environments) SegmentOption(value: env.id, label: env.label)],
        ),
      ),
      const SizedBox(height: AppSpace.sm),
      // All stay alive, so switching keeps edits that are not saved yet.
      for (final env in project.environments)
        Offstage(
          key: ValueKey('${project.id}-${env.id}'),
          offstage: env.id != selected,
          child: ExcludeFocus(
            excluding: env.id != selected,
            child: EnvEditorCard(env: env, project: project),
          ),
        ),
    ];
  }

  @override
  Widget build(BuildContext context) {
    final project = AppScope.of(context).activeProject;
    return PageScaffold(
      title: 'Settings',
      subtitle: project == null ? null : 'For ${project.name}',
      child: LayoutBuilder(
        builder: (context, constraints) => Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            if (constraints.maxWidth >= 840)
              Padding(
                padding: const EdgeInsets.only(left: AppSpace.md),
                child: FocusTraversalGroup(child: _nav(project != null)),
              ),
            Expanded(
              child: SingleChildScrollView(
                padding: const EdgeInsets.fromLTRB(AppSpace.xl, 0, AppSpace.xl, AppSpace.xl),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    if (project == null)
                      const EmptyHint(
                        icon: Icons.tune,
                        title: 'No project selected',
                        message: 'Add a Flutter project to configure its environments and credentials.',
                      )
                    else ...[
                      _section(SettingsSection.environments, _environments(project)),
                      _section(SettingsSection.credentials, [
                        PlayCredentialsCard(key: ValueKey('play-${project.id}')),
                        const SizedBox(height: AppSpace.sm),
                        AscCredentialsCard(key: ValueKey('asc-${project.id}')),
                        const SizedBox(height: AppSpace.sm),
                        FirebaseCredentialsCard(key: ValueKey('firebase-${project.id}')),
                      ]),
                      _section(SettingsSection.general, const [_GeneralCard()]),
                    ],
                    _section(SettingsSection.uninstall, const [UninstallCard()]),
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _GeneralCard extends StatefulWidget {
  const _GeneralCard();

  @override
  State<_GeneralCard> createState() => _GeneralCardState();
}

class _GeneralCardState extends State<_GeneralCard> {
  late final TextEditingController _ide;
  bool _initialized = false;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (!_initialized) {
      _initialized = true;
      _ide = TextEditingController(text: AppScope.read(context).ideCommand);
    }
  }

  @override
  void dispose() {
    _ide.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final controller = AppScope.of(context);
    final keepAwake = controller.state.settingBool(SettingKeys.keepAwakeDuringJobs, fallback: true);
    final graphLimit = controller.state.settingInt(SettingKeys.gitGraphLimit, fallback: 40);

    return SectionCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const FieldLabel('IDE command for "Open in …"'),
          Row(
            children: [
              Expanded(
                child: TextField(
                  controller: _ide,
                  style: monoText,
                  decoration: const InputDecoration(hintText: 'code, cursor, xed …'),
                ),
              ),
              const SizedBox(width: 10),
              FilledButton(
                onPressed: () async {
                  final value = _ide.text.trim().isEmpty ? 'code' : _ide.text.trim();
                  await controller.setSetting(SettingKeys.ideCommand, value);
                  if (!context.mounted) return;
                  showNotice(context, 'IDE command set to "$value".');
                },
                child: const Text('Save'),
              ),
            ],
          ),
          const SizedBox(height: 6),
          const Text(
            'The command Flautima launches with the project path as its argument.',
            style: TextStyle(fontSize: AppText.small, color: Palette.textMuted),
          ),
          const SizedBox(height: 14),
          const FieldLabel('Parallel builds'),
          SizedBox(
            width: 190,
            child: AppDropdown<int>(
              value: controller.parallelBuilds,
              items: [
                for (var count = 1; count <= BuildScheduler.maxSlots; count++)
                  DropdownMenuItem(value: count, child: Text('$count at a time')),
              ],
              onChanged: (value) async {
                if (value == null) return;
                await controller.setSetting(SettingKeys.maxParallelBuilds, '$value');
              },
            ),
          ),
          const SizedBox(height: 10),
          ToggleRow(
            title: 'One build at a time on battery',
            subtitle: 'Queues further builds while this Mac is unplugged; running builds continue',
            value: controller.oneBuildOnBattery,
            onChanged: (value) async {
              await controller.setSetting(SettingKeys.oneBuildOnBattery, value ? 'true' : 'false');
            },
          ),
          const SizedBox(height: 10),
          ToggleRow(
            title: 'Keep Mac awake during builds',
            subtitle: 'Stops idle sleep while a build or upload runs (caffeinate -i -s)',
            value: keepAwake,
            onChanged: (value) async {
              await controller.setSetting(SettingKeys.keepAwakeDuringJobs, value ? 'true' : 'false');
            },
          ),
          const SizedBox(height: 10),
          const FieldLabel('Git graph depth'),
          SizedBox(
            width: 190,
            child: AppDropdown<int>(
              value: const [20, 40, 60, 100].contains(graphLimit) ? graphLimit : 40,
              items: [
                for (final limit in const [20, 40, 60, 100])
                  DropdownMenuItem(value: limit, child: Text('$limit commits')),
              ],
              onChanged: (value) async {
                if (value == null) return;
                await controller.setSetting(SettingKeys.gitGraphLimit, '$value');
                await controller.refreshInspection();
              },
            ),
          ),
        ],
      ),
    );
  }
}
