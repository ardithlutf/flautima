import 'package:flutter/material.dart';

import '../../app.dart';
import '../../core/app_paths.dart';
import '../../models/models.dart';
import '../../services/skill_export_service.dart';
import '../theme.dart';
import '../widgets/common.dart';

/// ONB-1: welcome screen with a skippable tour.
class IntroStep extends StatelessWidget {
  const IntroStep({super.key});

  Widget _feature(IconData icon, String title, String body) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 14),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Container(
            width: 32,
            height: 32,
            decoration: BoxDecoration(
              color: Palette.surface,
              borderRadius: BorderRadius.circular(AppRadius.md),
              border: Border.all(color: Palette.border),
            ),
            child: Icon(icon, size: 17, color: Palette.accent),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(title, style: const TextStyle(fontSize: AppText.strong, fontWeight: FontWeight.w700)),
                const SizedBox(height: 2),
                Text(
                  body,
                  style: const TextStyle(fontSize: AppText.body, color: Palette.textSecondary, height: 1.45),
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
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const Text(
          'Welcome to Flautima',
          style: TextStyle(fontSize: AppText.display, fontWeight: FontWeight.w800, letterSpacing: -0.4),
        ),
        const SizedBox(height: 10),
        const Text(
          'The macOS control room for your Flutter releases: build APKs, ship to Google Play and TestFlight, and keep scheduled builds running with launchd — without leaving the desktop.',
          style: TextStyle(fontSize: AppText.strong, color: Palette.textSecondary, height: 1.5),
        ),
        const SizedBox(height: 24),
        _feature(
          Icons.folder_open,
          'Point at a Flutter project',
          'Flautima reads pubspec.yaml, .fvmrc and git status. It only edits your files when you change the app version.',
        ),
        _feature(
          Icons.rocket_launch_outlined,
          'Build & upload in one click',
          'APK, AAB → Play tracks, IPA → TestFlight, with live logs and clear error hints.',
        ),
        _feature(
          Icons.schedule,
          'Scheduled builds that survive',
          'launchd agents run headless even when Flautima is quit.',
        ),
        _feature(
          Icons.key,
          'Secrets stay in Keychain',
          'Play JSON, App Store Connect keys and keystore passwords never touch the state file.',
        ),
        const SizedBox(height: 12),
        const _SetupSkillCard(),
        const SizedBox(height: 26),
        Row(
          children: [
            FilledButton.icon(
              onPressed: () => controller.setOnboardingStep(OnboardingStep.codebase),
              icon: const Icon(Icons.arrow_forward, size: 16),
              label: const Text('Get started'),
            ),
            const SizedBox(width: 12),
            TextButton(onPressed: controller.skipTutorial, child: const Text('Skip the tour')),
          ],
        ),
      ],
    );
  }
}

/// Download of the skill an AI agent follows to prepare the user's project.
class _SetupSkillCard extends StatefulWidget {
  const _SetupSkillCard();

  @override
  State<_SetupSkillCard> createState() => _SetupSkillCardState();
}

class _SetupSkillCardState extends State<_SetupSkillCard> {
  String? _savedPath;
  String? _error;

  Future<void> _download() async {
    String? path;
    String? error;
    try {
      path = await SkillExportService.saveToDownloads();
    } catch (failure) {
      error = 'Could not save the file: $failure';
    }
    if (!mounted) return;
    setState(() {
      _savedPath = path;
      _error = error;
    });
  }

  @override
  Widget build(BuildContext context) {
    final saved = _savedPath;
    return SectionCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Text(
            'First, prepare your Flutter project',
            style: TextStyle(fontSize: AppText.strong, fontWeight: FontWeight.w700),
          ),
          const SizedBox(height: 4),
          const Text(
            'Download this skill and give it to your AI coding agent inside your project. It checks '
            'and refactors the project (app IDs, environments, signing) to match what Flautima expects.',
            style: TextStyle(fontSize: AppText.body, color: Palette.textSecondary, height: 1.45),
          ),
          const SizedBox(height: 12),
          Wrap(
            spacing: 10,
            runSpacing: 10,
            children: [
              OutlinedButton.icon(
                onPressed: _download,
                icon: const Icon(Icons.download_rounded, size: 16),
                label: const Text('Download setup skill (.md)'),
              ),
              if (saved != null)
                TextButton(
                  onPressed: () => AppScope.read(context).revealPath(saved),
                  child: const Text('Show in Finder'),
                ),
            ],
          ),
          if (saved != null || _error != null) ...[
            const SizedBox(height: 8),
            Text(
              _error ?? 'Saved to ${AppPaths.pretty(saved!)}',
              style: TextStyle(fontSize: AppText.small, color: _error == null ? Palette.success : Palette.danger),
            ),
          ],
        ],
      ),
    );
  }
}
