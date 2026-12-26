import 'package:flutter/material.dart';

import '../../app.dart';
import '../../models/models.dart';
import '../theme.dart';
import 'codebase_step.dart';
import 'fvm_step.dart';
import 'git_step.dart';
import 'intro_step.dart';
import 'preflight_step.dart';

/// ONB: first-run and add-project wizard driven by `state.onboardingStep`.
class OnboardingPage extends StatelessWidget {
  const OnboardingPage({super.key, this.onDone});

  final VoidCallback? onDone;

  @override
  Widget build(BuildContext context) {
    final controller = AppScope.of(context);
    final step = controller.state.onboardingStep;
    final adding = controller.addProjectFlow;

    final Widget body = switch (step) {
      OnboardingStep.intro => const IntroStep(),
      OnboardingStep.codebase => const CodebaseStep(),
      OnboardingStep.fvm => const FvmStep(),
      OnboardingStep.git => const GitStep(),
      _ => PreflightStep(onDone: onDone),
    };

    return Scaffold(
      body: Row(
        children: [
          _StepRail(step: step, adding: adding),
          Expanded(
            child: Container(
              color: Palette.bg,
              child: Center(
                child: ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 760),
                  child: SingleChildScrollView(
                    padding: const EdgeInsets.fromLTRB(36, 36, 36, 40),
                    child: body,
                  ),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _StepRail extends StatelessWidget {
  const _StepRail({required this.step, required this.adding});

  final String step;
  final bool adding;

  @override
  Widget build(BuildContext context) {
    final controller = AppScope.of(context);
    final currentIndex = OnboardingStep.indexOf(step);
    final project = controller.activeProject;
    final hasProject = project != null && step != OnboardingStep.codebase;

    return Container(
      width: 264,
      decoration: const BoxDecoration(
        color: Palette.surface,
        border: Border(right: BorderSide(color: Palette.border)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(22, 26, 22, 6),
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
          Padding(
            padding: const EdgeInsets.fromLTRB(22, 10, 22, 18),
            child: Text(
              adding ? 'Add another project' : 'Set up in a few steps',
              style: const TextStyle(fontSize: 12.5, color: Palette.textMuted),
            ),
          ),
          for (var i = 0; i < OnboardingStep.ordered.length; i++)
            _RailStep(
              index: i,
              label: OnboardingStep.label(OnboardingStep.ordered[i]),
              active: i == currentIndex,
              done: i < currentIndex,
              enabled: i <= currentIndex && (i <= 1 || hasProject),
              onTap: () => controller.setOnboardingStep(OnboardingStep.ordered[i]),
            ),
          const Spacer(),
          if (project != null && hasProject)
            Padding(
              padding: const EdgeInsets.fromLTRB(22, 0, 22, 14),
              child: Row(
                children: [
                  const Icon(Icons.flutter_dash, size: 15, color: Palette.accent),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          project.name,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(fontSize: 12.5, fontWeight: FontWeight.w700),
                        ),
                        Text(
                          project.path,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(fontSize: 11, color: Palette.textMuted),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          if (adding)
            Padding(
              padding: const EdgeInsets.fromLTRB(14, 0, 14, 18),
              child: OutlinedButton(
                onPressed: controller.cancelAddProjectFlow,
                child: const Text('Cancel'),
              ),
            )
          else
            const Padding(
              padding: EdgeInsets.fromLTRB(22, 0, 22, 20),
              child: Text(
                'Progress is saved as you go — closing the app keeps your place.',
                style: TextStyle(fontSize: 11, color: Palette.textMuted, height: 1.4),
              ),
            ),
        ],
      ),
    );
  }
}

class _RailStep extends StatelessWidget {
  const _RailStep({
    required this.index,
    required this.label,
    required this.active,
    required this.done,
    required this.enabled,
    required this.onTap,
  });

  final int index;
  final String label;
  final bool active;
  final bool done;
  final bool enabled;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final color = active
        ? Palette.accent
        : done
            ? Palette.success
            : Palette.textMuted;
    final icon = active
        ? Icons.radio_button_checked
        : done
            ? Icons.check_circle
            : Icons.radio_button_unchecked;

    return InkWell(
      onTap: enabled && !active ? onTap : null,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 22, vertical: 9),
        child: Row(
          children: [
            Icon(icon, size: 16, color: color),
            const SizedBox(width: 10),
            Expanded(
              child: Text(
                '${index + 1}. $label',
                style: TextStyle(
                  fontSize: 13,
                  fontWeight: active ? FontWeight.w700 : FontWeight.w500,
                  color: active ? Palette.text : (done ? Palette.textSecondary : Palette.textMuted),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}
