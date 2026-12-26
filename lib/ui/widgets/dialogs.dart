import 'package:flutter/material.dart';

import '../../models/build_options.dart';
import '../theme.dart';
import 'form_widgets.dart';
import 'segment_bar.dart';

/// Standard modal shell used across Flautima (dark surface, rounded border).
Future<T?> showAppDialog<T>(
  BuildContext context, {
  required Widget child,
  double width = 540,
}) {
  return showDialog<T>(
    context: context,
    barrierColor: Colors.black.withValues(alpha: 0.55),
    builder: (context) => Dialog(
      backgroundColor: Palette.surfaceHigh,
      surfaceTintColor: Colors.transparent,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(16),
        side: const BorderSide(color: Palette.border),
      ),
      child: ConstrainedBox(
        constraints: BoxConstraints(maxWidth: width, maxHeight: 720),
        child: SingleChildScrollView(padding: const EdgeInsets.all(22), child: child),
      ),
    ),
  );
}

/// Confirmation dialog; resolves to true only when the user confirms.
Future<bool> confirmAction(
  BuildContext context, {
  required String title,
  required String message,
  String confirmLabel = 'Confirm',
  bool danger = false,
}) async {
  final result = await showAppDialog<bool>(
    context,
    width: 440,
    child: _ConfirmBody(
      title: title,
      message: message,
      confirmLabel: confirmLabel,
      danger: danger,
    ),
  );
  return result ?? false;
}

class _ConfirmBody extends StatelessWidget {
  const _ConfirmBody({
    required this.title,
    required this.message,
    required this.confirmLabel,
    required this.danger,
  });

  final String title;
  final String message;
  final String confirmLabel;
  final bool danger;

  @override
  Widget build(BuildContext context) {
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(title, style: Theme.of(context).textTheme.titleMedium),
        const SizedBox(height: 10),
        Text(message, style: const TextStyle(fontSize: 13, color: Palette.textSecondary, height: 1.45)),
        const SizedBox(height: 20),
        Row(
          mainAxisAlignment: MainAxisAlignment.end,
          children: [
            OutlinedButton(
              onPressed: () => Navigator.of(context).pop(false),
              child: const Text('Cancel'),
            ),
            const SizedBox(width: 10),
            FilledButton(
              style: danger
                  ? FilledButton.styleFrom(
                      backgroundColor: Palette.danger,
                      foregroundColor: const Color(0xFF2A0808),
                    )
                  : null,
              onPressed: () => Navigator.of(context).pop(true),
              child: Text(confirmLabel),
            ),
          ],
        ),
      ],
    );
  }
}

/// Build options editor shared by quick actions, job scheduling and dialogs.
class ApkOptionsDialog extends StatefulWidget {
  const ApkOptionsDialog({super.key, required this.initial, this.title = 'Build options'});

  final BuildOptions initial;
  final String title;

  @override
  State<ApkOptionsDialog> createState() => _ApkOptionsDialogState();
}

class _ApkOptionsDialogState extends State<ApkOptionsDialog> {
  late String _mode;
  late bool _splitPerAbi;
  late bool _obfuscate;
  late final TextEditingController _debugInfo;
  late final TextEditingController _defines;
  String? _error;

  @override
  void initState() {
    super.initState();
    _mode = widget.initial.mode;
    _splitPerAbi = widget.initial.splitPerAbi;
    _obfuscate = widget.initial.obfuscate;
    _debugInfo = TextEditingController(text: widget.initial.splitDebugInfoPath);
    _defines = TextEditingController(
      text: widget.initial.dartDefineOverrides.entries.map((e) => '${e.key}=${e.value}').join('\n'),
    );
  }

  @override
  void dispose() {
    _debugInfo.dispose();
    _defines.dispose();
    super.dispose();
  }

  void _save() {
    final overrides = <String, String>{};
    for (final raw in _defines.text.split('\n')) {
      final line = raw.trim();
      if (line.isEmpty) continue;
      final index = line.indexOf('=');
      if (index <= 0) {
        setState(() => _error = 'Each dart-define line must look like KEY=VALUE.');
        return;
      }
      overrides[line.substring(0, index).trim()] = line.substring(index + 1).trim();
    }
    Navigator.of(context).pop(BuildOptions(
      mode: _mode,
      splitPerAbi: _splitPerAbi,
      obfuscate: _obfuscate,
      splitDebugInfoPath: _debugInfo.text.trim().isEmpty ? 'build/symbols' : _debugInfo.text.trim(),
      dartDefineOverrides: overrides,
    ));
  }

  @override
  Widget build(BuildContext context) {
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(widget.title, style: Theme.of(context).textTheme.titleMedium),
        const SizedBox(height: 4),
        const Text(
          'Applies to the next APK, AAB or scheduled build.',
          style: TextStyle(fontSize: 12, color: Palette.textMuted),
        ),
        const SizedBox(height: 18),
        const FieldLabel('Build mode'),
        SegmentBar<String>(
          value: _mode,
          onChanged: (value) => setState(() => _mode = value),
          options: [
            for (final mode in BuildOptions.modes)
              SegmentOption(value: mode, label: mode[0].toUpperCase() + mode.substring(1)),
          ],
        ),
        const SizedBox(height: 14),
        ToggleRow(
          title: 'Split per ABI',
          subtitle: 'APK only · produces one APK per CPU architecture',
          value: _splitPerAbi,
          onChanged: (value) => setState(() => _splitPerAbi = value),
        ),
        ToggleRow(
          title: 'Obfuscate Dart code',
          subtitle: 'Adds --obfuscate and --split-debug-info',
          value: _obfuscate,
          onChanged: (value) => setState(() => _obfuscate = value),
        ),
        if (_obfuscate) ...[
          const SizedBox(height: 10),
          const FieldLabel('Debug symbols directory'),
          TextField(
            controller: _debugInfo,
            style: monoText,
            decoration: const InputDecoration(hintText: 'build/symbols'),
          ),
        ],
        const SizedBox(height: 16),
        const FieldLabel('Dart defines (KEY=VALUE, one per line)'),
        TextField(
          controller: _defines,
          minLines: 3,
          maxLines: 6,
          style: monoText,
          decoration: const InputDecoration(hintText: 'API_BASE_URL=https://example.com'),
        ),
        if (_error != null) ...[
          const SizedBox(height: 10),
          Text(_error!, style: const TextStyle(color: Palette.danger, fontSize: 12)),
        ],
        const SizedBox(height: 20),
        Row(
          mainAxisAlignment: MainAxisAlignment.end,
          children: [
            OutlinedButton(onPressed: () => Navigator.of(context).pop(), child: const Text('Cancel')),
            const SizedBox(width: 10),
            FilledButton(onPressed: _save, child: const Text('Apply options')),
          ],
        ),
      ],
    );
  }
}
