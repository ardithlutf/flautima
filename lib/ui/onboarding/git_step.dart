import 'package:flutter/material.dart';

import '../../app.dart';
import '../../models/models.dart';
import '../../services/git_service.dart';
import '../theme.dart';
import '../widgets/common.dart';
import '../widgets/form_widgets.dart';
import 'step_heading.dart';

/// ONB-5: git repository / remote validation (init + add origin helpers).
class GitStep extends StatefulWidget {
  const GitStep({super.key});

  @override
  State<GitStep> createState() => _GitStepState();
}

class _GitStepState extends State<GitStep> {
  final TextEditingController _remote = TextEditingController();
  GitStatusInfo? _status;
  bool _loading = false;
  bool _busy = false;
  String? _message;
  bool? _messageOk;

  @override
  void initState() {
    super.initState();
    _refresh();
  }

  @override
  void dispose() {
    _remote.dispose();
    super.dispose();
  }

  Future<void> _refresh() async {
    final controller = AppScope.read(context);
    final project = controller.activeProject;
    if (project == null) return;
    setState(() => _loading = true);
    final status = await GitService.inspect(project.path);
    if (!mounted) return;
    setState(() {
      _status = status;
      _loading = false;
    });
    controller.refreshInspection();
  }

  Future<void> _initRepo() async {
    final project = AppScope.read(context).activeProject;
    if (project == null) return;
    setState(() {
      _busy = true;
      _message = null;
    });
    final outcome = await GitService.init(project.path);
    if (!mounted) return;
    setState(() {
      _busy = false;
      _messageOk = outcome.success;
      _message = outcome.success
          ? 'Initialized an empty git repository. Make your first commit from your IDE or terminal.'
          : 'git init failed: ${outcome.output.split('\n').first}';
    });
    await _refresh();
  }

  Future<void> _addRemote() async {
    final project = AppScope.read(context).activeProject;
    if (project == null) return;
    final url = _remote.text.trim();
    if (url.isEmpty) {
      setState(() {
        _messageOk = false;
        _message = 'Enter a remote URL such as git@github.com:org/repo.git';
      });
      return;
    }
    setState(() {
      _busy = true;
      _message = null;
    });
    final outcome = await GitService.addRemote(project.path, url);
    if (!mounted) return;
    setState(() {
      _busy = false;
      _messageOk = outcome.success;
      _message = outcome.success ? 'Added origin → $url' : 'git remote add failed: ${outcome.output.split('\n').first}';
    });
    await _refresh();
  }

  Future<void> _testRemote() async {
    final project = AppScope.read(context).activeProject;
    if (project == null) return;
    setState(() {
      _busy = true;
      _message = null;
    });
    final outcome = await GitService.lsRemote(project.path);
    if (!mounted) return;
    final heads = outcome.stdout.split('\n').where((line) => line.trim().isNotEmpty).length;
    setState(() {
      _busy = false;
      _messageOk = outcome.success;
      _message = outcome.success
          ? 'Remote reachable — $heads branch${heads == 1 ? '' : 'es'} visible.'
          : 'Remote not reachable: ${outcome.output.split('\n').first}';
    });
  }

  Widget _row(IconData icon, String label, Widget value) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 7),
      child: Row(
        children: [
          Icon(icon, size: 16, color: Palette.textSecondary),
          const SizedBox(width: 10),
          SizedBox(
            width: 140,
            child: Text(label, style: const TextStyle(fontSize: 12.5, color: Palette.textSecondary)),
          ),
          Expanded(child: value),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final controller = AppScope.of(context);
    final status = _status;
    final isRepo = status?.isRepo ?? false;
    final dirtyCount = status?.dirtyCount ?? 0;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const StepHeading(
          title: 'Git repository',
          subtitle:
              'Flautima reads git status for the dashboard and validates remote access. It never commits or pushes for you.',
        ),
        const SizedBox(height: 18),
        SectionCard(
          child: Column(
            children: [
              _row(
                Icons.folder_outlined,
                'Repository',
                status == null
                    ? const Text('checking…', style: TextStyle(fontSize: 12.5))
                    : StatusChip(
                        label: isRepo ? 'git repository' : 'not a git repository',
                        color: isRepo ? Palette.success : Palette.warning,
                        icon: isRepo ? Icons.check_circle_outline : Icons.info_outline,
                      ),
              ),
              _row(
                Icons.call_split,
                'Branch',
                Text(
                  (status?.branch ?? '').isEmpty ? '—' : status!.branch!,
                  style: const TextStyle(fontSize: 12.5, fontWeight: FontWeight.w600),
                ),
              ),
              _row(
                Icons.cloud_outlined,
                'Origin remote',
                Text(
                  status?.hasRemote == true ? status!.remoteUrl! : 'not configured',
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 12.5,
                    fontWeight: FontWeight.w600,
                    color: status?.hasRemote == true ? Palette.text : Palette.textMuted,
                  ),
                ),
              ),
              _row(
                Icons.edit_outlined,
                'Working tree',
                Text(
                  !isRepo
                      ? '—'
                      : dirtyCount == 0
                          ? 'clean'
                          : '$dirtyCount uncommitted change${dirtyCount == 1 ? '' : 's'}',
                  style: TextStyle(
                    fontSize: 12.5,
                    fontWeight: FontWeight.w600,
                    color: !isRepo
                        ? Palette.textMuted
                        : dirtyCount == 0
                            ? Palette.success
                            : Palette.warning,
                  ),
                ),
              ),
              _row(
                Icons.vpn_key_outlined,
                'Auth hints',
                Text(
                  status?.hasAuthHint == true
                      ? [
                          if (status!.hasSshKeys) 'SSH keys detected',
                          if ((status.credentialHelper ?? '').isNotEmpty)
                            'credential.helper=${status.credentialHelper}',
                        ].join(' · ')
                      : 'no SSH keys or credential helper found',
                  style: const TextStyle(fontSize: 12.5, color: Palette.textSecondary),
                ),
              ),
            ],
          ),
        ),
        const SizedBox(height: 14),
        if (status != null && !isRepo)
          const Padding(
            padding: EdgeInsets.only(bottom: 12),
            child: ErrorCard(
              headline: 'This folder is not a git repository yet',
              suggestion:
                  'Run `git init` below (or in Terminal) so Flautima can show branches, dirty state and history.',
            ),
          ),
        if (status != null && isRepo && !status.hasRemote) ...[
          const FieldLabel('Add an origin remote'),
          Row(
            children: [
              Expanded(
                child: TextField(
                  controller: _remote,
                  style: monoText,
                  onSubmitted: (_) => _addRemote(),
                  decoration: const InputDecoration(hintText: 'git@github.com:org/repo.git'),
                ),
              ),
              const SizedBox(width: 10),
              FilledButton(
                onPressed: _busy ? null : _addRemote,
                child: const Text('Add origin'),
              ),
            ],
          ),
          const SizedBox(height: 12),
        ],
        Wrap(
          spacing: 10,
          runSpacing: 10,
          children: [
            if (status != null && !isRepo)
              FilledButton.icon(
                onPressed: _busy ? null : _initRepo,
                icon: const Icon(Icons.create_new_folder_outlined, size: 16),
                label: const Text('git init'),
              ),
            if (isRepo && status!.hasRemote)
              OutlinedButton.icon(
                onPressed: _busy ? null : _testRemote,
                icon: const Icon(Icons.wifi_tethering, size: 16),
                label: const Text('Test remote'),
              ),
            OutlinedButton.icon(
              onPressed: _busy || _loading ? null : _refresh,
              icon: const Icon(Icons.refresh, size: 16),
              label: const Text('Re-check'),
            ),
          ],
        ),
        if (_message != null)
          Padding(
            padding: const EdgeInsets.only(top: 12),
            child: Text(
              _message!,
              style: TextStyle(
                fontSize: 12.5,
                color: _messageOk == true ? Palette.success : Palette.danger,
              ),
            ),
          ),
        const SizedBox(height: 20),
        Row(
          children: [
            FilledButton.icon(
              onPressed: _busy ? null : () => controller.setOnboardingStep(OnboardingStep.preflight),
              icon: const Icon(Icons.arrow_forward, size: 16),
              label: const Text('Continue to connection test'),
            ),
          ],
        ),
      ],
    );
  }
}
