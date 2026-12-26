import 'package:flutter/material.dart';

import '../../app.dart';
import '../../services/uninstall_service.dart';
import '../theme.dart';
import '../widgets/dialogs.dart';
import '../widgets/form_widgets.dart';

/// Confirmation → progress → result dialog for [AppController.uninstallFlautima].
Future<void> showUninstallDialog(BuildContext context) {
  return showAppDialog<void>(context, width: 560, child: const UninstallDialog());
}

class UninstallDialog extends StatefulWidget {
  const UninstallDialog({super.key});

  @override
  State<UninstallDialog> createState() => _UninstallDialogState();
}

class _UninstallDialogState extends State<UninstallDialog> {
  bool _moveApp = false;
  bool _running = false;
  bool _done = false;
  UninstallReport? _report;
  final List<UninstallStep> _steps = [];

  Future<void> _start() async {
    final controller = AppScope.read(context);
    setState(() {
      _running = true;
      _steps.clear();
    });
    final report = await controller.uninstallFlautima(
      moveAppBundleToTrash: _moveApp,
      onStep: (step) {
        if (mounted) setState(() => _steps.add(step));
      },
    );
    if (!mounted) return;
    setState(() {
      _running = false;
      _done = true;
      _report = report;
      _steps
        ..clear()
        ..addAll(report.steps);
    });
  }

  @override
  Widget build(BuildContext context) {
    if (_done) return _resultBody(context);
    if (_running) return _progressBody(context);
    return _confirmBody(context);
  }

  // ------------------------------------------------------------- confirmation

  Widget _confirmBody(BuildContext context) {
    final controller = AppScope.of(context);
    final projects = controller.state.projects.length;
    final jobs = controller.state.jobs.length;
    final bundlePath = UninstallService.runningAppBundle();

    Widget item(IconData icon, String title, String detail) {
      return Padding(
        padding: const EdgeInsets.only(bottom: 10),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Padding(padding: const EdgeInsets.only(top: 2), child: Icon(icon, size: 15, color: Palette.danger)),
            const SizedBox(width: 9),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(title, style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w600)),
                  const SizedBox(height: 1),
                  Text(detail, style: const TextStyle(fontSize: 11.5, color: Palette.textMuted, height: 1.4)),
                ],
              ),
            ),
          ],
        ),
      );
    }

    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            const Icon(Icons.delete_forever_outlined, size: 19, color: Palette.danger),
            const SizedBox(width: 8),
            Text('Uninstall Flautima?', style: Theme.of(context).textTheme.titleMedium),
          ],
        ),
        const SizedBox(height: 10),
        const Text(
          'This removes everything Flautima stored on this Mac. It cannot be undone. '
          'Your Flutter projects and their files are never modified.',
          style: TextStyle(fontSize: 13, color: Palette.textSecondary, height: 1.45),
        ),
        const SizedBox(height: 18),
        item(
          Icons.schedule,
          'Scheduled jobs & LaunchAgents',
          jobs == 0
              ? 'Any leftover ~/Library/LaunchAgents/com.flautima.job.*.plist (booted out first).'
              : '$jobs scheduled job${jobs == 1 ? '' : 's'} plus any leftover '
                  '~/Library/LaunchAgents/com.flautima.job.*.plist, booted out first.',
        ),
        item(
          Icons.key,
          'Keychain credentials',
          projects == 0
              ? 'Default keystore password entries (com.flautima.signing.*).'
              : 'Google Play and Firebase service account JSON, App Store Connect key and keystore passwords '
                  'for $projects project${projects == 1 ? '' : 's'} '
                  '(com.flautima.play.*, com.flautima.asc.*, com.flautima.firebase.*, com.flautima.signing.*).',
        ),
        item(Icons.folder_delete_outlined, 'State & locks', '~/Library/Application Support/Flautima'),
        item(Icons.description_outlined, 'Logs', '~/Library/Logs/Flautima'),
        item(
          Icons.cleaning_services_outlined,
          'Caches & preferences',
          '~/Library/Caches/com.flautima.app, ~/Library/Preferences/com.flautima.app.plist and saved state.',
        ),
        const SizedBox(height: 6),
        if (bundlePath != null) ...[
          ToggleRow(
            title: 'Also move Flautima.app to the Trash',
            subtitle: bundlePath,
            value: _moveApp,
            onChanged: (value) => setState(() => _moveApp = value),
          ),
          const SizedBox(height: 6),
        ],
        const SizedBox(height: 10),
        Row(
          mainAxisAlignment: MainAxisAlignment.end,
          children: [
            OutlinedButton(
              onPressed: () => Navigator.of(context).pop(),
              child: const Text('Cancel'),
            ),
            const SizedBox(width: 10),
            FilledButton(
              style: FilledButton.styleFrom(
                backgroundColor: Palette.danger,
                foregroundColor: const Color(0xFF2A0808),
              ),
              onPressed: _start,
              child: const Text('Uninstall everything'),
            ),
          ],
        ),
      ],
    );
  }

  // ----------------------------------------------------------------- progress

  Widget _progressBody(BuildContext context) {
    final pending = UninstallService.stepTitles
        .where((title) => !_steps.any((step) => step.title == title))
        .toList();
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            const SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2)),
            const SizedBox(width: 10),
            Text('Uninstalling Flautima…', style: Theme.of(context).textTheme.titleMedium),
          ],
        ),
        const SizedBox(height: 16),
        for (final step in _steps) _StepRow(title: step.title, step: step),
        for (final title in pending) _StepRow(title: title),
        const SizedBox(height: 6),
        const Text(
          'Cleaning up LaunchAgents, Keychain records, state and logs.',
          style: TextStyle(fontSize: 11.5, color: Palette.textMuted),
        ),
      ],
    );
  }

  // ------------------------------------------------------------------- result

  Widget _resultBody(BuildContext context) {
    final report = _report;
    final ok = report?.ok ?? false;
    final removed = report?.removedCount ?? 0;
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            Icon(
              ok ? Icons.check_circle_outline : Icons.error_outline,
              size: 19,
              color: ok ? Palette.success : Palette.warning,
            ),
            const SizedBox(width: 8),
            Text(
              ok ? 'Flautima was uninstalled' : 'Uninstall finished with problems',
              style: Theme.of(context).textTheme.titleMedium,
            ),
          ],
        ),
        const SizedBox(height: 8),
        Text(
          ok
              ? 'Removed $removed item${removed == 1 ? '' : 's'}. Flautima is back to a fresh install — '
                  'your projects were not touched.'
              : 'Some items could not be removed — see the steps below. Everything else was cleaned up.',
          style: const TextStyle(fontSize: 12.5, color: Palette.textSecondary, height: 1.45),
        ),
        const SizedBox(height: 16),
        for (final step in _steps) _StepRow(title: step.title, step: step),
        const SizedBox(height: 14),
        const Text(
          'You can quit Flautima now, or stay and start onboarding again from scratch.',
          style: TextStyle(fontSize: 11.5, color: Palette.textMuted),
        ),
        const SizedBox(height: 14),
        Row(
          mainAxisAlignment: MainAxisAlignment.end,
          children: [
            FilledButton(
              onPressed: () => Navigator.of(context).pop(),
              child: const Text('Close'),
            ),
          ],
        ),
      ],
    );
  }
}

class _StepRow extends StatelessWidget {
  const _StepRow({required this.title, this.step});

  final String title;
  final UninstallStep? step;

  @override
  Widget build(BuildContext context) {
    final current = step;
    final Widget icon;
    if (current == null) {
      icon = const SizedBox(
        width: 14,
        height: 14,
        child: CircularProgressIndicator(strokeWidth: 1.6, color: Palette.textMuted),
      );
    } else if (current.ok) {
      icon = const Icon(Icons.check_circle, size: 15, color: Palette.success);
    } else {
      icon = const Icon(Icons.error, size: 15, color: Palette.danger);
    }
    return Padding(
      padding: const EdgeInsets.only(bottom: 10),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Padding(padding: const EdgeInsets.only(top: 1.5), child: icon),
          const SizedBox(width: 9),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  title,
                  style: TextStyle(
                    fontSize: 12.5,
                    fontWeight: FontWeight.w600,
                    color: current == null ? Palette.textMuted : Palette.text,
                  ),
                ),
                if (current != null && current.detail.isNotEmpty)
                  Padding(
                    padding: const EdgeInsets.only(top: 2),
                    child: Text(
                      current.detail,
                      style: const TextStyle(fontSize: 11.5, color: Palette.textMuted, height: 1.4),
                    ),
                  ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
