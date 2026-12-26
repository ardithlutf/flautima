import 'package:flutter/material.dart';

import '../../app.dart';
import '../theme.dart';
import '../widgets/common.dart';
import 'uninstall_dialog.dart';

/// Settings "danger zone" card: starts the full uninstall flow.
class UninstallCard extends StatelessWidget {
  const UninstallCard({super.key});

  @override
  Widget build(BuildContext context) {
    final controller = AppScope.of(context);
    final projects = controller.state.projects.length;
    final jobs = controller.state.jobs.length;
    final running = controller.hasPendingRuns;

    Widget bullet(String text) {
      return Padding(
        padding: const EdgeInsets.only(bottom: 5),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Padding(
              padding: EdgeInsets.only(top: 5),
              child: Icon(Icons.circle, size: 4, color: Palette.danger),
            ),
            const SizedBox(width: 8),
            Expanded(
              child: Text(
                text,
                style: const TextStyle(fontSize: 12, color: Palette.textSecondary, height: 1.45),
              ),
            ),
          ],
        ),
      );
    }

    return SectionCard(
      color: Palette.danger.withValues(alpha: 0.06),
      borderColor: Palette.danger.withValues(alpha: 0.35),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              const Icon(Icons.delete_forever_outlined, size: 18, color: Palette.danger),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  'Uninstall Flautima',
                  style: Theme.of(context).textTheme.titleMedium?.copyWith(color: Palette.danger),
                ),
              ),
            ],
          ),
          const SizedBox(height: 8),
          const Text(
            'Removes Flautima and everything it stored on this Mac. This cannot be undone, '
            'and your Flutter projects are never touched.',
            style: TextStyle(fontSize: 12.5, color: Palette.textSecondary, height: 1.45),
          ),
          const SizedBox(height: 12),
          bullet(
            jobs == 0
                ? 'Scheduled jobs: no jobs configured; leftover LaunchAgents under ~/Library/LaunchAgents are removed.'
                : 'Scheduled jobs: $jobs job${jobs == 1 ? '' : 's'} '
                    '(booted out of launchd and their ~/Library/LaunchAgents/com.flautima.job.*.plist deleted).',
          ),
          bullet(
            projects == 0
                ? 'Keychain credentials: default keystore password entries (com.flautima.signing.*).'
                : 'Keychain credentials: Google Play JSON, Firebase key, App Store Connect key and keystore passwords '
                    'for $projects project${projects == 1 ? '' : 's'}.',
          ),
          bullet('State & locks: ~/Library/Application Support/Flautima'),
          bullet('Logs: ~/Library/Logs/Flautima'),
          bullet('Caches, preferences and saved state for com.flautima.app'),
          bullet('Optionally the Flautima.app bundle itself (moved to the Trash)'),
          const SizedBox(height: 8),
          Row(
            children: [
              FilledButton.icon(
                style: FilledButton.styleFrom(
                  backgroundColor: Palette.danger,
                  foregroundColor: const Color(0xFF2A0808),
                ),
                onPressed: running ? null : () => showUninstallDialog(context),
                icon: const Icon(Icons.delete_forever_outlined, size: 17),
                label: const Text('Uninstall Flautima…'),
              ),
              if (running) ...[
                const SizedBox(width: 12),
                const Expanded(
                  child: Text(
                    'Cancel the running build or upload first.',
                    style: TextStyle(fontSize: 11.5, color: Palette.warning),
                  ),
                ),
              ],
            ],
          ),
        ],
      ),
    );
  }
}
