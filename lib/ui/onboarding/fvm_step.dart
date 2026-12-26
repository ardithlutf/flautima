import 'package:flutter/material.dart';

import '../../app.dart';
import '../../models/models.dart';
import '../../services/command_builder.dart';
import '../../services/process_runner.dart';
import '../../services/project_inspector.dart';
import '../theme.dart';
import '../widgets/common.dart';
import '../widgets/log_view.dart';
import 'step_heading.dart';

/// ONB-4: detect / install FVM and link the pinned Flutter SDK.
class FvmStep extends StatefulWidget {
  const FvmStep({super.key});

  @override
  State<FvmStep> createState() => _FvmStepState();
}

class _FvmStepState extends State<FvmStep> {
  FvmInfo? _info;
  bool _loading = false;
  bool _busy = false;
  final List<LogLine> _lines = [];

  @override
  void initState() {
    super.initState();
    _refresh();
  }

  Future<void> _refresh() async {
    final controller = AppScope.read(context);
    final project = controller.activeProject;
    if (project == null) return;
    setState(() => _loading = true);
    final info = await ProjectInspector.inspectFvm(project.path);
    if (!mounted) return;
    setState(() {
      _info = info;
      _loading = false;
    });
    controller.refreshInspection(force: true);
  }

  Future<void> _run(CommandSpec spec, String label) async {
    setState(() {
      _busy = true;
      _lines.add(LogLine('\$ ${spec.display}', stream: 'system'));
    });
    final outcome = await ProcessRunner.run(
      spec.executable,
      spec.arguments,
      workingDirectory: spec.workingDirectory,
      onLine: (line) {
        if (mounted) setState(() => _lines.add(line));
      },
      timeout: const Duration(minutes: 15),
    );
    if (!mounted) return;
    setState(() {
      _busy = false;
      _lines.add(LogLine(
        outcome.success ? '✓ $label finished' : '✗ $label failed (exit ${outcome.exitCode})',
        stream: outcome.success ? 'stdout' : 'stderr',
      ));
    });
    await _refresh();
  }

  Widget _row({
    required IconData icon,
    required String label,
    required String value,
    required Color color,
  }) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 6),
      child: Row(
        children: [
          Icon(icon, size: 16, color: Palette.textSecondary),
          const SizedBox(width: 10),
          SizedBox(
            width: 170,
            child: Text(label, style: const TextStyle(fontSize: 12.5, color: Palette.textSecondary)),
          ),
          Expanded(
            child: Row(
              children: [
                Icon(
                  color == Palette.success
                      ? Icons.check_circle
                      : color == Palette.warning
                          ? Icons.warning_amber_rounded
                          : Icons.remove_circle_outline,
                  size: 14,
                  color: color,
                ),
                const SizedBox(width: 7),
                Expanded(
                  child: Text(
                    value,
                    style: const TextStyle(fontSize: 12.5, fontWeight: FontWeight.w600),
                  ),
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
    if (project == null) return const SizedBox.shrink();
    final info = _info;
    final pinned = info?.pinnedVersion;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const StepHeading(
          title: 'Flutter version manager (FVM)',
          subtitle:
              'If this project pins a Flutter version in .fvmrc, Flautima runs every build through FVM. Otherwise it uses the system Flutter SDK.',
        ),
        const SizedBox(height: 18),
        SectionCard(
          child: Column(
            children: [
              _row(
                icon: Icons.memory,
                label: 'FVM CLI',
                value: info == null
                    ? (_loading ? 'checking…' : 'unknown')
                    : info.fvmInstalled
                        ? 'installed${info.fvmVersion != null ? ' · v${info.fvmVersion}' : ''}'
                        : 'not found on PATH',
                color: info?.fvmInstalled == true ? Palette.success : Palette.textMuted,
              ),
              _row(
                icon: Icons.push_pin_outlined,
                label: 'Pinned version',
                value: pinned ?? 'not pinned (no .fvmrc)',
                color: pinned != null ? Palette.success : Palette.textMuted,
              ),
              _row(
                icon: Icons.link,
                label: 'Project SDK link',
                value: info == null
                    ? 'checking…'
                    : info.projectLinked
                        ? 'linked · .fvm/flutter_sdk'
                        : (pinned != null ? 'not linked — run fvm use' : 'not linked'),
                color: info?.projectLinked == true ? Palette.success : Palette.textMuted,
              ),
              _row(
                icon: Icons.flutter_dash,
                label: 'Resolved Flutter SDK',
                value: info == null
                    ? 'checking…'
                    : info.resolvedFlutterVersion ??
                        (pinned != null ? 'not resolved' : 'system Flutter SDK'),
                color: info?.drift == true
                    ? Palette.warning
                    : (info?.resolvedFlutterVersion != null ? Palette.success : Palette.textMuted),
              ),
              if (info?.drift == true)
                const Padding(
                  padding: EdgeInsets.only(top: 8),
                  child: ErrorCard(
                    headline: 'FVM drift detected',
                    suggestion:
                        'The pinned version and the resolved SDK differ. Run `fvm use` to relink the project.',
                  ),
                ),
            ],
          ),
        ),
        const SizedBox(height: 14),
        Wrap(
          spacing: 10,
          runSpacing: 10,
          children: [
            if (info != null && !info.fvmInstalled)
              FilledButton.icon(
                onPressed: _busy ? null : () => _run(CommandBuilder.fvmInstall(), 'brew install fvm'),
                icon: const Icon(Icons.download_rounded, size: 16),
                label: const Text('Install FVM (Homebrew)'),
              ),
            if (info != null && !info.fvmInstalled)
              OutlinedButton.icon(
                onPressed: _busy
                    ? null
                    : () => _run(
                          CommandBuilder.fvmInstall(preferBrew: false),
                          'dart pub global activate fvm',
                        ),
                icon: const Icon(Icons.terminal, size: 16),
                label: const Text('Install via dart pub'),
              ),
            if (info != null && info.fvmInstalled && pinned != null)
              FilledButton.icon(
                onPressed: _busy
                    ? null
                    : () => _run(
                          CommandBuilder.fvmInstallSdk(projectPath: project.path, version: pinned),
                          'fvm install $pinned',
                        ),
                icon: const Icon(Icons.download_rounded, size: 16),
                label: Text('Install pinned SDK ($pinned)'),
              ),
            if (info != null && info.fvmInstalled && pinned != null)
              OutlinedButton.icon(
                onPressed: _busy
                    ? null
                    : () => _run(
                          CommandBuilder.fvmUse(projectPath: project.path, version: pinned),
                          'fvm use $pinned',
                        ),
                icon: const Icon(Icons.link, size: 16),
                label: const Text('Link project (fvm use)'),
              ),
            OutlinedButton.icon(
              onPressed: _busy || _loading ? null : _refresh,
              icon: const Icon(Icons.refresh, size: 16),
              label: const Text('Re-check'),
            ),
          ],
        ),
        if (_lines.isNotEmpty)
          Padding(
            padding: const EdgeInsets.only(top: 14),
            child: Container(
              height: 210,
              decoration: BoxDecoration(
                color: Palette.surface,
                borderRadius: BorderRadius.circular(12),
                border: Border.all(color: Palette.border),
              ),
              clipBehavior: Clip.antiAlias,
              child: LogView(lines: _lines, autoScroll: true),
            ),
          ),
        const SizedBox(height: 20),
        Row(
          children: [
            FilledButton.icon(
              onPressed: _busy ? null : () => controller.setOnboardingStep(OnboardingStep.git),
              icon: const Icon(Icons.arrow_forward, size: 16),
              label: const Text('Continue'),
            ),
            const SizedBox(width: 12),
            const Text(
              'FVM is optional — you can continue without it.',
              style: TextStyle(fontSize: 12, color: Palette.textMuted),
            ),
          ],
        ),
      ],
    );
  }
}
