import 'dart:convert';

import 'package:flutter/material.dart';

import '../../app.dart';
import '../../models/environment_profile.dart';
import '../../models/models.dart';
import '../../models/project_config.dart';
import '../theme.dart';
import '../widgets/common.dart';
import '../widgets/form_widgets.dart';
import '../widgets/notice.dart';

/// Editable environment mapping (SET-1) with live validation (DSH-4).
class EnvEditorCard extends StatefulWidget {
  const EnvEditorCard({super.key, required this.env, required this.project});

  final EnvironmentProfile env;
  final ProjectConfig project;

  @override
  State<EnvEditorCard> createState() => _EnvEditorCardState();
}

class _EnvEditorCardState extends State<EnvEditorCard> {
  late final TextEditingController _label;
  late final TextEditingController _flavor;
  late final TextEditingController _target;
  late final TextEditingController _defines;
  late final TextEditingController _values;
  late final TextEditingController _keychainRef;
  late final TextEditingController _keystore;
  late String _track;
  String? _valuesError;
  bool _saving = false;

  @override
  void initState() {
    super.initState();
    final env = widget.env;
    _label = TextEditingController(text: env.label);
    _flavor = TextEditingController(text: env.flavor);
    _target = TextEditingController(text: env.target);
    _defines = TextEditingController(text: env.dartDefineFile);
    _values = TextEditingController(text: _lines(env.dartDefines));
    _keychainRef = TextEditingController(text: env.keychainCredentialRef);
    _keystore = TextEditingController();
    _track = PlayTrack.selectable.contains(env.androidTrackDefault)
        ? env.androidTrackDefault
        : PlayTrack.internal;
  }

  @override
  void didUpdateWidget(EnvEditorCard oldWidget) {
    super.didUpdateWidget(oldWidget);
    // Follow auto-detection, but keep whatever the user is in the middle of typing.
    void follow(TextEditingController field, String before, String after) {
      if (before != after && field.text.trim() == before) field.text = after;
    }

    final old = oldWidget.env;
    follow(_flavor, old.flavor, widget.env.flavor);
    follow(_target, old.target, widget.env.target);
    follow(_defines, old.dartDefineFile, widget.env.dartDefineFile);
    follow(_values, _lines(old.dartDefines), _lines(widget.env.dartDefines));
  }

  static String _lines(Map<String, String> values) =>
      values.entries.map((e) => '${e.key}=${e.value}').join('\n');

  /// `KEY=VALUE` per line; lines without a key and `=` are left out.
  Map<String, String> _parsedValues() {
    final result = <String, String>{};
    for (final line in _values.text.split('\n')) {
      final split = line.indexOf('=');
      if (split <= 0) continue;
      final key = line.substring(0, split).trim();
      if (key.isNotEmpty) result[key] = line.substring(split + 1).trim();
    }
    return result;
  }

  @override
  void dispose() {
    _label.dispose();
    _flavor.dispose();
    _target.dispose();
    _defines.dispose();
    _values.dispose();
    _keychainRef.dispose();
    _keystore.dispose();
    super.dispose();
  }

  EnvironmentProfile _draft() {
    final label = _label.text.trim();
    return widget.env.copyWith(
      label: label.isEmpty ? widget.env.label : label,
      flavor: _flavor.text.trim(),
      target: _target.text.trim(),
      dartDefineFile: _defines.text.trim(),
      dartDefines: _parsedValues(),
      androidTrackDefault: _track,
      keychainCredentialRef: _keychainRef.text.trim(),
    );
  }

  Future<void> _save() async {
    final invalid = _values.text.split('\n').any((line) => line.trim().isNotEmpty && line.indexOf('=') <= 0);
    if (invalid) {
      setState(() => _valuesError = 'Each line must look like KEY=VALUE.');
      return;
    }
    setState(() => _saving = true);
    await AppScope.read(context).saveEnvironmentProfile(_draft());
    if (!mounted) return;
    setState(() => _saving = false);
    showNotice(context, '${_draft().label} environment saved.');
  }

  Future<void> _saveKeystore() async {
    final controller = AppScope.read(context);
    final draft = _draft();
    final error = await controller.saveKeystorePassword(draft, _keystore.text);
    if (!mounted) return;
    showNotice(
      context,
      error ?? 'Keystore password stored in Keychain for ${draft.label}.',
      error: error != null,
    );
    if (error == null) _keystore.clear();
  }

  Widget _field(String label, TextEditingController controller, {String? hint}) {
    return LabeledField(
      label: label,
      child: TextField(
        controller: controller,
        style: monoText,
        onChanged: (_) => setState(() {}),
        decoration: InputDecoration(hintText: hint),
      ),
    );
  }

  /// A value read from the project files; selectable but not editable.
  Widget _detected(String label, String value, String source) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        FieldLabel(label),
        TextFormField(
          key: ValueKey('$label:$value'),
          initialValue: value.isEmpty ? 'Not detected' : value,
          readOnly: true,
          style: monoText.copyWith(color: Palette.textSecondary),
          decoration: InputDecoration(
            suffixIcon: const Icon(Icons.lock_outline, size: 14, color: Palette.textMuted),
            helperText: value.isEmpty ? 'Not found in $source' : 'Auto-detected from $source',
          ),
        ),
      ],
    );
  }

  Widget _pair(Widget left, Widget right) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 12),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Expanded(child: left),
          const SizedBox(width: 14),
          Expanded(child: right),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final controller = AppScope.of(context);
    final draft = _draft();
    final issues = controller.validateEnvironment(draft, widget.project);
    // Compares the text too: a half-typed line is not part of the draft yet.
    final dirty =
        jsonEncode(draft.toJson()) != jsonEncode(widget.env.toJson()) ||
        _values.text.trim() != _lines(widget.env.dartDefines);
    final hasKeystore = controller.keystorePasswordEnvs.contains(widget.env.id);

    return SectionCard(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (hasKeystore || issues.isNotEmpty) ...[
            Wrap(
              spacing: AppSpace.sm,
              runSpacing: AppSpace.sm,
              children: [
                if (hasKeystore)
                  const StatusChip(
                    label: 'Keystore password stored',
                    color: Palette.success,
                    icon: Icons.key,
                  ),
                if (issues.isNotEmpty)
                  StatusChip(
                    label: '${issues.length} issue${issues.length == 1 ? '' : 's'}, listed below',
                    color: issues.any((issue) => issue.blocking) ? Palette.danger : Palette.warning,
                    icon: Icons.warning_amber_rounded,
                  ),
              ],
            ),
            const SizedBox(height: AppSpace.md),
          ],
          _pair(
            _field('Label', _label),
            _field('Flavor (--flavor)', _flavor, hint: 'Leave empty to auto-detect'),
          ),
          _pair(
            _field('Target entry point (--target)', _target, hint: 'lib/main.dart'),
            _field('Dart define file', _defines, hint: 'Leave empty to auto-search'),
          ),
          _pair(
            _detected('Android package name', widget.env.androidPackageName, 'android/app Gradle files'),
            _detected('iOS bundle identifier', widget.env.iosBundleId, 'the Xcode Runner target'),
          ),
          const FieldLabel('Dart defines (KEY=VALUE, one per line)'),
          TextField(
            controller: _values,
            style: monoText,
            minLines: 1,
            maxLines: 4,
            onChanged: (_) => setState(() => _valuesError = null),
            decoration: InputDecoration(hintText: 'APP_ENV=staging', errorText: _valuesError),
          ),
          const SizedBox(height: 12),
          const FieldLabel('Default Play track'),
          AppDropdown<String>(
            value: _track,
            items: [
              for (final track in PlayTrack.selectable)
                DropdownMenuItem(value: track, child: Text(PlayTrack.label(track))),
            ],
            onChanged: (value) {
              if (value != null) setState(() => _track = value);
            },
          ),
          const SizedBox(height: 12),
          _field(
            'Keychain credential reference',
            _keychainRef,
            hint: EnvironmentProfile.defaultKeychainRef(widget.env.id),
          ),
          const SizedBox(height: 14),
          const Divider(height: 1),
          const SizedBox(height: 14),
          const FieldLabel('Android keystore password'),
          Row(
            children: [
              Expanded(
                child: TextField(
                  controller: _keystore,
                  obscureText: true,
                  style: monoText,
                  decoration: InputDecoration(
                    hintText: hasKeystore ? '•••••••• (stored in Keychain)' : 'Store password in Keychain',
                  ),
                ),
              ),
              const SizedBox(width: 10),
              OutlinedButton.icon(
                onPressed: _saveKeystore,
                icon: const Icon(Icons.key, size: 15),
                label: const Text('Save to Keychain'),
              ),
            ],
          ),
          if (issues.isNotEmpty) ...[
            const SizedBox(height: 12),
            for (final issue in issues)
              Padding(
                padding: const EdgeInsets.only(bottom: 4),
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Icon(
                      issue.blocking ? Icons.error_outline : Icons.info_outline,
                      size: 14,
                      color: issue.blocking ? Palette.danger : Palette.warning,
                    ),
                    const SizedBox(width: 6),
                    Expanded(
                      child: Text(
                        issue.message,
                        style: TextStyle(
                          fontSize: AppText.small,
                          color: issue.blocking ? Palette.danger : Palette.warning,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
          ],
          const SizedBox(height: 16),
          Row(
            mainAxisAlignment: MainAxisAlignment.end,
            children: [
              Text(
                dirty ? 'Unsaved changes' : 'All changes saved',
                style: TextStyle(fontSize: AppText.small, color: dirty ? Palette.warning : Palette.textMuted),
              ),
              const SizedBox(width: AppSpace.md),
              FilledButton.icon(
                onPressed: _saving || !dirty ? null : _save,
                icon: const Icon(Icons.save_outlined, size: 16),
                label: const Text('Save environment'),
              ),
            ],
          ),
        ],
      ),
    );
  }
}
