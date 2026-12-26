import 'dart:io';

import 'package:flutter/material.dart';

import '../../app.dart';
import '../../services/asc_verifier.dart';
import '../../services/credential_service.dart';
import '../../services/native_bridge.dart';
import '../theme.dart';
import '../widgets/common.dart';
import '../widgets/dialogs.dart';
import '../widgets/form_widgets.dart';
import '../widgets/notice.dart';

/// SET-2: Google Play service account JSON stored in Keychain.
class PlayCredentialsCard extends StatelessWidget {
  const PlayCredentialsCard({super.key});

  @override
  Widget build(BuildContext context) {
    final controller = AppScope.of(context);
    return _ServiceAccountCard(
      icon: Icons.android,
      title: 'Google Play service account',
      description:
          'Paste the service account JSON (type: service_account) or import the file. It is stored in the macOS Keychain as com.flautima.play.<projectId> and never written to state.json.',
      stored: controller.hasPlayJson,
      pickMessage: 'Choose a Play service account JSON file',
      savedMessage: 'Google Play service account stored in Keychain.',
      removeTitle: 'Remove Play credentials?',
      removeMessage:
          'The service account JSON is deleted from your macOS Keychain. Android uploads stay blocked until you add it again.',
      removedMessage: 'Play credentials removed from Keychain.',
      onSave: controller.savePlayJson,
      onRemove: controller.removePlayJson,
    );
  }
}

/// Optional service account for Firebase App Distribution.
class FirebaseCredentialsCard extends StatelessWidget {
  const FirebaseCredentialsCard({super.key});

  @override
  Widget build(BuildContext context) {
    final controller = AppScope.of(context);
    return _ServiceAccountCard(
      icon: Icons.local_fire_department_outlined,
      title: 'Firebase service account (optional)',
      description:
          'Without one, uploads use the account from `firebase login`. A key needs the Firebase App Distribution Admin role and is stored in the macOS Keychain as com.flautima.firebase.<projectId>.',
      stored: controller.hasFirebaseJson,
      emptyLabel: 'using CLI sign-in',
      pickMessage: 'Choose a Firebase service account JSON file',
      savedMessage: 'Firebase service account stored in Keychain.',
      removeTitle: 'Remove Firebase service account?',
      removeMessage:
          'The key is deleted from your macOS Keychain. Uploads will use your `firebase login` account instead.',
      removedMessage: 'Firebase service account removed from Keychain.',
      onSave: controller.saveFirebaseJson,
      onRemove: controller.removeFirebaseJson,
    );
  }
}

class _ServiceAccountCard extends StatefulWidget {
  const _ServiceAccountCard({
    required this.icon,
    required this.title,
    required this.description,
    required this.stored,
    required this.pickMessage,
    required this.savedMessage,
    required this.removeTitle,
    required this.removeMessage,
    required this.removedMessage,
    required this.onSave,
    required this.onRemove,
    this.emptyLabel = 'not set',
  });

  final IconData icon;
  final String title;
  final String description;
  final bool stored;
  final String emptyLabel;
  final String pickMessage;
  final String savedMessage;
  final String removeTitle;
  final String removeMessage;
  final String removedMessage;
  final Future<String?> Function(String json) onSave;
  final Future<String?> Function() onRemove;

  @override
  State<_ServiceAccountCard> createState() => _ServiceAccountCardState();
}

class _ServiceAccountCardState extends State<_ServiceAccountCard> {
  final TextEditingController _json = TextEditingController();
  bool _busy = false;

  /// The form shows only on request; a stored key needs no fields.
  bool _editing = false;
  String? _error;

  @override
  void dispose() {
    _json.dispose();
    super.dispose();
  }

  void _snack(String message, {bool error = false}) {
    if (mounted) showNotice(context, message, error: error);
  }

  Future<void> _import() async {
    final path = await NativeBridge.pickFile(message: widget.pickMessage);
    if (path == null) return;
    try {
      _json.text = await File(path).readAsString();
      if (mounted) setState(() {});
      await _save();
    } catch (error) {
      if (mounted) setState(() => _error = 'Could not read file: $error');
    }
  }

  Future<void> _save() async {
    setState(() {
      _busy = true;
      _error = null;
    });
    final error = await widget.onSave(_json.text);
    if (!mounted) return;
    setState(() => _busy = false);
    if (error == null) {
      _json.clear();
      setState(() => _editing = false);
      _snack(widget.savedMessage);
    } else {
      setState(() => _error = error);
    }
  }

  Future<void> _remove() async {
    final ok = await confirmAction(
      context,
      title: widget.removeTitle,
      message: widget.removeMessage,
      confirmLabel: 'Remove',
      danger: true,
    );
    if (!ok) return;
    final error = await widget.onRemove();
    _snack(error ?? widget.removedMessage, error: error != null);
  }

  List<Widget> _headerActions(bool has) => [
    const SizedBox(width: AppSpace.sm),
    TextButton(
      onPressed: _busy ? null : () => setState(() => _editing = !_editing),
      child: Text(
        _editing
            ? 'Cancel'
            : has
            ? 'Replace'
            : 'Add',
      ),
    ),
    if (has)
      TextButton(
        style: TextButton.styleFrom(foregroundColor: Palette.danger),
        onPressed: _busy ? null : _remove,
        child: const Text('Remove'),
      ),
  ];

  @override
  Widget build(BuildContext context) {
    final has = widget.stored;
    final problem = _json.text.trim().isEmpty ? null : CredentialService.validatePlayJson(_json.text);

    return SectionCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(widget.icon, size: 18, color: Palette.accent),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  widget.title,
                  style: const TextStyle(fontSize: AppText.strong, fontWeight: FontWeight.w700),
                ),
              ),
              StatusChip(
                label: has ? 'stored in Keychain' : widget.emptyLabel,
                color: has ? Palette.success : Palette.textMuted,
                icon: has ? Icons.verified_outlined : Icons.key_off_outlined,
              ),
              ..._headerActions(has),
            ],
          ),
          if (_editing) ...[
            const SizedBox(height: 6),
            Text(
              widget.description,
              style: const TextStyle(fontSize: AppText.small, color: Palette.textMuted, height: 1.45),
            ),
            const SizedBox(height: 12),
            const FieldLabel('Service account JSON'),
            TextField(
              controller: _json,
              minLines: 4,
              maxLines: 8,
              style: monoText,
              onChanged: (_) => setState(() {}),
              decoration: const InputDecoration(hintText: '{ "type": "service_account", ... }'),
            ),
            if (_json.text.trim().isNotEmpty) ...[
              const SizedBox(height: 8),
              Text(
                problem ?? '✓ JSON looks like a valid service account key.',
                style: TextStyle(
                  fontSize: AppText.small,
                  color: problem == null ? Palette.success : Palette.danger,
                ),
              ),
            ],
            if (_error != null) ...[
              const SizedBox(height: AppSpace.sm),
              Semantics(
                liveRegion: true,
                child: Text(
                  _error!,
                  style: const TextStyle(fontSize: AppText.small, color: Palette.danger),
                ),
              ),
            ],
            const SizedBox(height: 12),
            Row(
              children: [
                FilledButton.icon(
                  onPressed: _busy || _json.text.trim().isEmpty ? null : _save,
                  icon: const Icon(Icons.key, size: 16),
                  label: const Text('Save to Keychain'),
                ),
                const SizedBox(width: 8),
                OutlinedButton.icon(
                  onPressed: _busy ? null : _import,
                  icon: const Icon(Icons.file_open_outlined, size: 16),
                  label: const Text('Import file…'),
                ),
              ],
            ),
          ],
        ],
      ),
    );
  }
}

/// SET-2: App Store Connect API key stored in Keychain.
class AscCredentialsCard extends StatefulWidget {
  const AscCredentialsCard({super.key});

  @override
  State<AscCredentialsCard> createState() => _AscCredentialsCardState();
}

class _AscCredentialsCardState extends State<AscCredentialsCard> {
  final TextEditingController _keyId = TextEditingController();
  final TextEditingController _issuerId = TextEditingController();
  final TextEditingController _p8 = TextEditingController();
  bool _busy = false;

  /// The form shows only on request; a stored key needs no fields.
  bool _editing = false;
  String? _error;
  String? _verdict;
  bool? _verdictOk;

  @override
  void dispose() {
    _keyId.dispose();
    _issuerId.dispose();
    _p8.dispose();
    super.dispose();
  }

  void _snack(String message, {bool error = false}) {
    if (mounted) showNotice(context, message, error: error);
  }

  Future<void> _pickP8() async {
    final path = await NativeBridge.pickFile(message: 'Choose the App Store Connect AuthKey .p8 file');
    if (path == null) return;
    try {
      final content = await File(path).readAsString();
      if (!mounted) return;
      setState(() {
        _p8.text = content;
        if (_keyId.text.trim().isEmpty) {
          final match = RegExp(r'AuthKey_([A-Za-z0-9]+)\.p8').firstMatch(path.split('/').last);
          if (match != null) _keyId.text = match.group(1)!;
        }
      });
    } catch (error) {
      if (mounted) setState(() => _error = 'Could not read file: $error');
    }
  }

  /// Signs a token with the key and asks Apple whether it is accepted, so a
  /// revoked key or a mismatched Issuer ID is caught before the next archive.
  Future<void> _verify() async {
    final controller = AppScope.read(context);
    final typed = AscCredentials(
      keyId: _keyId.text.trim(),
      issuerId: _issuerId.text.trim(),
      p8Content: _p8.text,
    );
    final hasTyped = typed.keyId.isNotEmpty || typed.issuerId.isNotEmpty || typed.p8Content.trim().isNotEmpty;
    setState(() => _busy = true);
    final verdict = hasTyped ? await AscVerifier.verify(typed) : await controller.verifyStoredAscKey();
    if (!mounted) return;
    setState(() {
      _busy = false;
      _verdict = verdict == null
          ? 'No key stored yet — fill in the fields, then verify.'
          : (verdict.ok ? '✓ ${verdict.detail}' : verdict.message);
      _verdictOk = verdict?.ok;
    });
    if (verdict != null && verdict.ok) _snack(verdict.detail);
  }

  Future<void> _save() async {
    final problem = CredentialService.validateAsc(
      keyId: _keyId.text,
      issuerId: _issuerId.text,
      p8Content: _p8.text,
    );
    if (problem != null) {
      setState(() => _error = problem);
      return;
    }
    final controller = AppScope.read(context);
    setState(() {
      _busy = true;
      _error = null;
    });
    final error = await controller.saveAscKey(
      keyId: _keyId.text.trim(),
      issuerId: _issuerId.text.trim(),
      p8Content: _p8.text,
    );
    if (!mounted) return;
    setState(() {
      _busy = false;
      _verdict = null;
      _verdictOk = null;
    });
    if (error == null) {
      _keyId.clear();
      _issuerId.clear();
      _p8.clear();
      setState(() => _editing = false);
      _snack('App Store Connect API key stored in Keychain.');
    } else {
      setState(() => _error = error);
    }
  }

  Future<void> _remove() async {
    final controller = AppScope.read(context);
    final ok = await confirmAction(
      context,
      title: 'Remove App Store Connect key?',
      message:
          'The API key is deleted from your macOS Keychain. TestFlight uploads stay blocked until you add it again.',
      confirmLabel: 'Remove',
      danger: true,
    );
    if (!ok) return;
    final error = await controller.removeAscKey();
    if (mounted && error == null) {
      setState(() {
        _verdict = null;
        _verdictOk = null;
      });
    }
    _snack(error ?? 'App Store Connect key removed from Keychain.', error: error != null);
  }

  List<Widget> _headerActions(bool has) => [
    const SizedBox(width: AppSpace.sm),
    TextButton(
      onPressed: _busy ? null : () => setState(() => _editing = !_editing),
      child: Text(
        _editing
            ? 'Cancel'
            : has
            ? 'Replace'
            : 'Add',
      ),
    ),
    if (has)
      TextButton(
        style: TextButton.styleFrom(foregroundColor: Palette.danger),
        onPressed: _busy ? null : _remove,
        child: const Text('Remove'),
      ),
  ];

  @override
  Widget build(BuildContext context) {
    final controller = AppScope.of(context);
    final has = controller.hasAscKey;

    return SectionCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              const Icon(Icons.flight_takeoff, size: 18, color: Palette.accent),
              const SizedBox(width: 8),
              const Expanded(
                child: Text(
                  'App Store Connect API key',
                  style: TextStyle(fontSize: AppText.strong, fontWeight: FontWeight.w700),
                ),
              ),
              StatusChip(
                label: has ? 'stored in Keychain' : 'not set',
                color: has ? Palette.success : Palette.textMuted,
                icon: has ? Icons.verified_outlined : Icons.key_off_outlined,
              ),
              ..._headerActions(has),
            ],
          ),
          if (_editing) ...[
            const SizedBox(height: 6),
            const Text(
              'Used for TestFlight uploads (fastlane pilot or xcrun altool). Stored in the macOS Keychain as com.flautima.asc.<projectId>.',
              style: TextStyle(fontSize: AppText.small, color: Palette.textMuted, height: 1.45),
            ),
            const SizedBox(height: 12),
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      const FieldLabel('Key ID'),
                      TextField(
                        controller: _keyId,
                        style: monoText,
                        decoration: const InputDecoration(hintText: 'ABC123DEFG'),
                      ),
                    ],
                  ),
                ),
                const SizedBox(width: 14),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      const FieldLabel('Issuer ID'),
                      TextField(
                        controller: _issuerId,
                        style: monoText,
                        decoration: const InputDecoration(hintText: '57246542-96fe-1a63-e053-0824d011072a'),
                      ),
                    ],
                  ),
                ),
              ],
            ),
            const SizedBox(height: 12),
            const FieldLabel('Private key (.p8) content'),
            TextField(
              controller: _p8,
              minLines: 3,
              maxLines: 6,
              style: monoText,
              decoration: const InputDecoration(hintText: '-----BEGIN PRIVATE KEY-----…'),
            ),
            if (_error != null) ...[
              const SizedBox(height: AppSpace.sm),
              Semantics(
                liveRegion: true,
                child: Text(
                  _error!,
                  style: const TextStyle(fontSize: AppText.small, color: Palette.danger),
                ),
              ),
            ],
            const SizedBox(height: 12),
            Row(
              children: [
                FilledButton.icon(
                  onPressed: _busy ? null : _save,
                  icon: const Icon(Icons.key, size: 16),
                  label: const Text('Save to Keychain'),
                ),
                const SizedBox(width: 8),
                OutlinedButton.icon(
                  onPressed: _busy ? null : _pickP8,
                  icon: const Icon(Icons.file_open_outlined, size: 16),
                  label: const Text('Choose .p8 file…'),
                ),
              ],
            ),
          ],
          if (has || _editing) ...[
            const SizedBox(height: 12),
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                OutlinedButton.icon(
                  onPressed: _busy ? null : _verify,
                  icon: const Icon(Icons.verified_user_outlined, size: 16),
                  label: const Text('Verify with Apple'),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: Text(
                    _verdict ?? 'Signs a token with the key and checks it against the App Store Connect API.',
                    style: TextStyle(
                      fontSize: AppText.small,
                      height: 1.4,
                      color: _verdictOk == null
                          ? Palette.textMuted
                          : (_verdictOk! ? Palette.success : Palette.danger),
                    ),
                  ),
                ),
              ],
            ),
          ],
        ],
      ),
    );
  }
}
