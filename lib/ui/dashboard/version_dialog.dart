import 'dart:io';

import 'package:flutter/material.dart';

import '../../app.dart';
import '../../core/app_paths.dart';
import '../../services/project_inspector.dart';
import '../../services/version_service.dart';
import '../theme.dart';
import '../widgets/dialogs.dart';
import '../widgets/form_widgets.dart';

String? _readVersion(String projectPath) {
  try {
    final yaml = File(AppPaths.join(projectPath, 'pubspec.yaml')).readAsStringSync();
    return ProjectInspector.parsePubspec(yaml)?.rawVersion;
  } catch (_) {
    return null;
  }
}

/// Edits the app version, listing every value that will be rewritten first.
Future<void> showVersionDialog(BuildContext context, {required String projectPath, required String current}) {
  // Read now: the pubspec may have been edited since the dashboard last looked.
  current = _readVersion(projectPath) ?? current;
  return showAppDialog<void>(
    context,
    width: 520,
    child: VersionDialog(projectPath: projectPath, current: current),
  );
}

class VersionDialog extends StatefulWidget {
  const VersionDialog({super.key, required this.projectPath, required this.current});

  final String projectPath;

  /// The pubspec's version, such as `1.4.4+147`.
  final String current;

  @override
  State<VersionDialog> createState() => _VersionDialogState();
}

class _VersionDialogState extends State<VersionDialog> {
  late final TextEditingController _name;
  late final TextEditingController _build;
  late int _oldBuild;

  /// The pubspec version the fields were last filled from.
  late String _loaded;
  bool _saving = false;
  String? _failure;

  @override
  void initState() {
    super.initState();
    _name = TextEditingController();
    _build = TextEditingController();
    _fill(widget.current);
  }

  void _fill(String version) {
    final parts = version.split('+');
    _loaded = version;
    _oldBuild = parts.length > 1 ? int.tryParse(parts[1]) ?? 0 : 0;
    _name.text = parts.first;
    _build.text = '${_oldBuild > 0 ? _oldBuild : 1}';
  }

  /// Follows an edit made to the pubspec while the dialog is open, unless the
  /// user has started typing.
  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    AppScope.of(context);
    final latest = _readVersion(widget.projectPath);
    final parts = _loaded.split('+');
    final untouched = _name.text == parts.first &&
        _build.text == '${_oldBuild > 0 ? _oldBuild : 1}';
    if (latest != null && latest != _loaded && untouched) _fill(latest);
  }

  @override
  void dispose() {
    _name.dispose();
    _build.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    setState(() => _saving = true);
    final error = await AppScope.read(context)
        .setAppVersion(_name.text.trim(), int.parse(_build.text.trim()));
    if (!mounted) return;
    if (error == null) {
      Navigator.of(context).pop();
    } else {
      setState(() {
        _saving = false;
        _failure = error;
      });
    }
  }

  Widget _field(String label, TextEditingController controller) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        FieldLabel(label),
        TextField(controller: controller, style: monoText, onChanged: (_) => setState(() => _failure = null)),
      ],
    );
  }

  Widget _note(String text, Color color) => Padding(
        padding: const EdgeInsets.only(top: 8),
        child: Text(text, style: TextStyle(fontSize: AppText.small, color: color, height: 1.4)),
      );

  @override
  Widget build(BuildContext context) {
    final name = _name.text.trim();
    final build = _build.text.trim();
    var problem = VersionService.validate(name, build);
    VersionPlan? plan;
    if (problem == null) {
      try {
        plan = VersionService.plan(widget.projectPath, name, int.parse(build));
      } catch (error) {
        problem = 'Could not read the project files: $error';
      }
    }
    final edits = plan?.edits ?? const <VersionEdit>[];

    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text('App version', style: Theme.of(context).textTheme.titleMedium),
        const SizedBox(height: 14),
        Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Expanded(child: _field('Version name', _name)),
            const SizedBox(width: 12),
            Expanded(child: _field('Build number', _build)),
          ],
        ),
        const SizedBox(height: 14),
        if (edits.isNotEmpty) const FieldLabel('Will be written to your project'),
        for (final edit in edits)
          Padding(
            padding: const EdgeInsets.only(bottom: 4),
            child: Text(
              '${edit.file} · ${edit.name}: ${edit.from.isEmpty ? '(none)' : edit.from} → ${edit.to}',
              style: monoText.copyWith(fontSize: AppText.small),
            ),
          ),
        if (problem != null) _note(problem, Palette.danger),
        if (problem == null && edits.isEmpty) _note('No changes.', Palette.textMuted),
        if (edits.isNotEmpty && edits.every((edit) => edit.file == 'pubspec.yaml'))
          _note('No version constant in app_config.dart needs changing.', Palette.textMuted),
        if (problem == null && edits.isNotEmpty && _oldBuild > 0 && int.parse(build) <= _oldBuild)
          _note(
            'The build number is not higher than $_oldBuild. The stores reject a build number they '
            'have already received.',
            Palette.warning,
          ),
        if (_failure != null) _note(_failure!, Palette.danger),
        const SizedBox(height: 18),
        Row(
          mainAxisAlignment: MainAxisAlignment.end,
          children: [
            OutlinedButton(
              onPressed: _saving ? null : () => Navigator.of(context).pop(),
              child: const Text('Cancel'),
            ),
            const SizedBox(width: 10),
            FilledButton(
              onPressed: _saving || edits.isEmpty ? null : _save,
              child: const Text('Save version'),
            ),
          ],
        ),
      ],
    );
  }
}
