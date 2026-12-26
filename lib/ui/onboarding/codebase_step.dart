import 'dart:io';

import 'package:flutter/material.dart';

import '../../app.dart';
import '../../core/app_paths.dart';
import '../../models/models.dart';
import '../../services/native_bridge.dart';
import '../../services/project_inspector.dart';
import '../theme.dart';
import '../widgets/common.dart';
import '../widgets/form_widgets.dart';
import 'step_heading.dart';

/// ONB-2/ONB-3: pick a Flutter project folder (validated, not modified).
class CodebaseStep extends StatefulWidget {
  const CodebaseStep({super.key});

  @override
  State<CodebaseStep> createState() => _CodebaseStepState();
}

class _CodebaseStepState extends State<CodebaseStep> {
  final TextEditingController _path = TextEditingController();
  bool _checking = false;
  String? _error;
  List<String> _candidates = const [];

  @override
  void initState() {
    super.initState();
    final controller = AppScope.read(context);
    if (!controller.addProjectFlow) {
      _path.text = controller.activeProject?.path ?? '';
    }
  }

  @override
  void dispose() {
    _path.dispose();
    super.dispose();
  }

  String _baseName(String path) {
    final parts = path.split('/').where((part) => part.isNotEmpty).toList();
    return parts.isEmpty ? path : parts.last;
  }

  List<String> _scanForProjects(String path) {
    final results = <String>[];
    void scan(Directory dir, int depth) {
      try {
        for (final entity in dir.listSync(followLinks: false)) {
          if (entity is! Directory) continue;
          final name = entity.path.split('/').last;
          if (name.startsWith('.') || name == 'build' || name == 'node_modules') continue;
          if (File(AppPaths.join(entity.path, 'pubspec.yaml')).existsSync() &&
              Directory(AppPaths.join(entity.path, 'lib')).existsSync()) {
            results.add(entity.path);
          } else if (depth > 0) {
            scan(entity, depth - 1);
          }
        }
      } catch (_) {}
    }

    final dir = Directory(path);
    if (dir.existsSync()) scan(dir, 1);
    return results;
  }

  Future<void> _pick() async {
    final picked = await NativeBridge.pickDirectory(message: 'Choose a Flutter project folder');
    if (picked == null) return;
    _path.text = picked;
    await _submit(picked);
  }

  Future<void> _submit(String rawPath) async {
    final path = rawPath.trim();
    if (path.isEmpty) {
      setState(() => _error = 'Choose or paste the path to a Flutter project.');
      return;
    }
    setState(() {
      _checking = true;
      _error = null;
      _candidates = const [];
    });
    try {
      final valid = await ProjectInspector.isValidFlutterProject(path);
      if (!valid) {
        final candidates = _scanForProjects(path);
        if (!mounted) return;
        setState(() {
          _checking = false;
          _candidates = candidates;
          _error = candidates.isEmpty
              ? 'No pubspec.yaml and lib/ folder found in that directory.'
              : 'That folder is not a Flutter project root, but these subfolders look like one:';
        });
        return;
      }
      if (!mounted) return;
      final controller = AppScope.read(context);
      final pubspec = await ProjectInspector.readPubspec(path);
      final pinned = await ProjectInspector.readPinnedVersion(path);
      if (!mounted) return;
      await controller.registerProject(
        path: path,
        name: pubspec?.name ?? _baseName(path),
        pinnedFlutterVersion: pinned,
      );
      await controller.refreshInspection();
      await controller.setOnboardingStep(OnboardingStep.preflight);
    } finally {
      if (mounted) setState(() => _checking = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const StepHeading(
          title: 'Choose your codebase',
          subtitle:
              'Select the root folder of a Flutter app — the one containing pubspec.yaml and lib/.',
        ),
        const SizedBox(height: 20),
        Row(
          children: [
            Expanded(
              child: TextField(
                controller: _path,
                style: monoText,
                onSubmitted: _submit,
                decoration: const InputDecoration(hintText: '/Users/you/Projects/my_app'),
              ),
            ),
            const SizedBox(width: 10),
            OutlinedButton.icon(
              onPressed: _checking ? null : _pick,
              icon: const Icon(Icons.folder_open_outlined, size: 16),
              label: const Text('Browse…'),
            ),
            const SizedBox(width: 10),
            FilledButton(
              onPressed: _checking ? null : () => _submit(_path.text),
              child: _checking
                  ? const SizedBox(
                      width: 14,
                      height: 14,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    )
                  : const Text('Use this folder'),
            ),
          ],
        ),
        if (_error != null) ...[
          const SizedBox(height: 14),
          ErrorCard(
            headline: _error!,
            suggestion: _candidates.isEmpty
                ? 'Flautima needs a Flutter project root containing pubspec.yaml and lib/.'
                : null,
          ),
        ],
        if (_candidates.isNotEmpty) ...[
          const SizedBox(height: 10),
          for (final candidate in _candidates.take(6))
            Padding(
              padding: const EdgeInsets.only(bottom: 8),
              child: SizedBox(
                width: double.infinity,
                child: OutlinedButton(
                  onPressed: _checking
                      ? null
                      : () {
                          _path.text = candidate;
                          _submit(candidate);
                        },
                  child: Row(
                    children: [
                      const Icon(Icons.flutter_dash, size: 15, color: Palette.accent),
                      const SizedBox(width: 9),
                      Expanded(
                        child: Text(candidate, overflow: TextOverflow.ellipsis, style: monoText),
                      ),
                    ],
                  ),
                ),
              ),
            ),
        ],
        const SizedBox(height: 22),
        const Text(
          'Flautima leaves your project files alone, except when you change the app version on the dashboard.',
          style: TextStyle(fontSize: AppText.small, color: Palette.textMuted, height: 1.45),
        ),
      ],
    );
  }
}
