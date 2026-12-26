import 'package:flutter/material.dart';

import '../../app.dart';
import '../../models/app_state.dart';
import '../../services/build_scheduler.dart';
import '../theme.dart';
import '../widgets/common.dart';
import '../widgets/form_widgets.dart';
import 'credentials_cards.dart';
import 'env_editor.dart';
import 'uninstall_card.dart';

/// SET: environment mappings, Keychain credentials and general preferences.
class SettingsPage extends StatelessWidget {
  const SettingsPage({super.key});

  Widget _sectionTitle(BuildContext context, IconData icon, String title, String subtitle) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 10, top: 6),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Padding(padding: const EdgeInsets.only(top: 2), child: Icon(icon, size: 17, color: Palette.accent)),
          const SizedBox(width: 9),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(title, style: Theme.of(context).textTheme.titleMedium),
                const SizedBox(height: 2),
                Text(
                  subtitle,
                  style: const TextStyle(fontSize: 12, color: Palette.textMuted, height: 1.4),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final controller = AppScope.of(context);
    final project = controller.activeProject;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(24, 22, 24, 8),
          child: Text('Settings', style: Theme.of(context).textTheme.titleLarge),
        ),
        Expanded(
          child: Scrollbar(
            child: SingleChildScrollView(
              padding: const EdgeInsets.fromLTRB(24, 12, 24, 32),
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
                    _sectionTitle(
                      context,
                      Icons.layers_outlined,
                      'Environments',
                      'Map each environment to a flavor, entry point and Play track. Stored in state.json — no project files are touched.',
                    ),
                    for (final env in project.environments)
                      Padding(
                        padding: const EdgeInsets.only(bottom: 10),
                        child: EnvEditorCard(
                          key: ValueKey('${project.id}-${env.id}'),
                          env: env,
                          project: project,
                        ),
                      ),
                    const SizedBox(height: 18),
                    _sectionTitle(
                      context,
                      Icons.key,
                      'Credentials',
                      'Secrets live in the macOS Keychain and are never exported with logs or state.',
                    ),
                    const PlayCredentialsCard(),
                    const SizedBox(height: 12),
                    const AscCredentialsCard(),
                    const SizedBox(height: 12),
                    const FirebaseCredentialsCard(),
                    const SizedBox(height: 18),
                    _sectionTitle(context, Icons.tune, 'General', 'App-wide preferences.'),
                    const _GeneralCard(),
                  ],
                  const SizedBox(height: 26),
                  _sectionTitle(
                    context,
                    Icons.delete_forever_outlined,
                    'Uninstall',
                    'Remove Flautima and everything it stored on this Mac. Your projects are never touched.',
                  ),
                  const UninstallCard(),
                ],
              ),
            ),
          ),
        ),
      ],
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
                  ScaffoldMessenger.of(context).showSnackBar(
                    SnackBar(content: Text('IDE command set to "$value".')),
                  );
                },
                child: const Text('Save'),
              ),
            ],
          ),
          const SizedBox(height: 6),
          const Text(
            'The command Flautima launches with the project path as its argument.',
            style: TextStyle(fontSize: 11.5, color: Palette.textMuted),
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
