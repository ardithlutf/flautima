import 'package:flutter/material.dart';

import '../../models/environment_profile.dart';
import '../../models/firebase_release.dart';
import '../../models/project_config.dart';
import '../../services/firebase_config.dart';
import '../theme.dart';
import '../widgets/dialogs.dart';
import '../widgets/form_widgets.dart';
import '../widgets/segment_bar.dart';

/// Shows exactly what will be sent and to whom; returns null when cancelled.
Future<FirebaseRelease?> showFirebaseDialog(
  BuildContext context, {
  required ProjectConfig project,
  required EnvironmentProfile env,
  required FirebaseRelease initial,
  required bool usesStoredKey,
}) {
  final appId = initial.isIos
      ? FirebaseConfig.iosAppId(project.path, env.iosBundleId, flavor: env.flavor)
      : FirebaseConfig.androidAppId(project.path, env.androidPackageName, flavor: env.flavor);
  return showAppDialog<FirebaseRelease>(
    context,
    width: 540,
    child: _FirebaseDialog(
      env: env,
      initial: initial,
      appId: appId ?? 'Not detected',
      usesStoredKey: usesStoredKey,
    ),
  );
}

class _FirebaseDialog extends StatefulWidget {
  const _FirebaseDialog({
    required this.env,
    required this.initial,
    required this.appId,
    required this.usesStoredKey,
  });

  final EnvironmentProfile env;
  final FirebaseRelease initial;
  final String appId;
  final bool usesStoredKey;

  @override
  State<_FirebaseDialog> createState() => _FirebaseDialogState();
}

class _FirebaseDialogState extends State<_FirebaseDialog> {
  late String _artifact = widget.initial.androidArtifact;
  late String _method = widget.initial.iosExportMethod;
  late final TextEditingController _groups =
      TextEditingController(text: widget.initial.groups.join(', '));
  late final TextEditingController _testers =
      TextEditingController(text: widget.initial.testers.join(', '));
  final TextEditingController _notes = TextEditingController();
  String? _error;

  @override
  void dispose() {
    _groups.dispose();
    _testers.dispose();
    _notes.dispose();
    super.dispose();
  }

  void _submit() {
    final groups = FirebaseRelease.parseList(_groups.text);
    final testers = FirebaseRelease.parseList(_testers.text);
    final problem = FirebaseRelease.validate(groups: groups, testers: testers);
    if (problem != null) {
      setState(() => _error = problem);
      return;
    }
    Navigator.of(context).pop(widget.initial.copyWith(
      androidArtifact: _artifact,
      iosExportMethod: _method,
      groups: groups,
      testers: testers,
      releaseNotes: _notes.text.trim(),
    ));
  }

  Widget _field(String label, TextEditingController controller, String hint, {int lines = 1}) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          FieldLabel(label),
          TextField(
            controller: controller,
            minLines: lines,
            maxLines: lines == 1 ? 1 : 6,
            onChanged: (_) => setState(() => _error = null),
            decoration: InputDecoration(hintText: hint),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final isIos = widget.initial.isIos;
    final noRecipients = FirebaseRelease.parseList(_groups.text).isEmpty &&
        FirebaseRelease.parseList(_testers.text).isEmpty;
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          'Distribute ${widget.env.label} · ${widget.initial.platformLabel}',
          style: Theme.of(context).textTheme.titleMedium,
        ),
        const SizedBox(height: 4),
        Text(
          'Firebase app ${widget.appId}\n'
          'Signing in with ${widget.usesStoredKey ? 'the stored service account' : 'your Firebase CLI account'}',
          style: const TextStyle(fontSize: AppText.small, color: Palette.textMuted, height: 1.5),
        ),
        const SizedBox(height: 16),
        FieldLabel(isIos ? 'Signing' : 'File type'),
        if (isIos)
          SegmentBar<String>(
            value: _method,
            onChanged: (value) => setState(() => _method = value),
            options: const [
              SegmentOption(value: 'ad-hoc', label: 'Ad hoc'),
              SegmentOption(value: 'development', label: 'Development'),
              SegmentOption(value: 'enterprise', label: 'Enterprise'),
            ],
          )
        else
          SegmentBar<String>(
            value: _artifact,
            onChanged: (value) => setState(() => _artifact = value),
            options: const [
              SegmentOption(value: FirebaseRelease.apk, label: 'APK'),
              SegmentOption(value: FirebaseRelease.aab, label: 'AAB'),
            ],
          ),
        if (isIos || _artifact == FirebaseRelease.aab)
          Padding(
            padding: const EdgeInsets.only(top: 6),
            child: Text(
              isIos
                  ? 'Ad hoc and development builds install only on devices registered to your Apple team.'
                  : 'AAB needs the Firebase project to be linked to Google Play.',
              style: const TextStyle(fontSize: AppText.small, color: Palette.textMuted),
            ),
          ),
        const SizedBox(height: 14),
        _field('Tester groups', _groups, 'qa-team, internal'),
        _field('Tester emails', _testers, 'name@example.com, other@example.com'),
        _field('Release notes', _notes, 'What should testers check?', lines: 3),
        if (noRecipients)
          const Text(
            'No groups or emails: the build is uploaded, but no one is notified.',
            style: TextStyle(fontSize: AppText.small, color: Palette.warning),
          ),
        if (_error != null)
          Text(_error!, style: const TextStyle(fontSize: AppText.small, color: Palette.danger)),
        const SizedBox(height: 18),
        Row(
          mainAxisAlignment: MainAxisAlignment.end,
          children: [
            OutlinedButton(onPressed: () => Navigator.of(context).pop(), child: const Text('Cancel')),
            const SizedBox(width: 10),
            FilledButton(
              onPressed: _submit,
              child: Text(noRecipients ? 'Build & upload' : 'Build & send'),
            ),
          ],
        ),
      ],
    );
  }
}
