import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../app.dart';
import '../../core/app_controller.dart';
import '../../models/app_state.dart';
import '../../models/build_options.dart';
import '../../models/build_record.dart';
import '../../models/environment_profile.dart';
import '../../models/firebase_release.dart';
import '../../models/models.dart';
import '../../models/project_config.dart';
import '../shell_nav.dart';
import '../theme.dart';
import '../widgets/common.dart';
import '../widgets/dialogs.dart';
import '../widgets/form_widgets.dart';
import '../widgets/key_bindings.dart';
import '../widgets/pressable.dart';
import '../widgets/segment_bar.dart';
import 'firebase_dialog.dart';

/// Where a build goes.
enum Destination {
  apk('APK file', 'On this Mac', Icons.android),
  play('Google Play', 'Testing or production', Icons.cloud_upload_outlined),
  testFlight('TestFlight', 'iOS testers', Icons.flight_takeoff),
  firebase('Firebase', 'App Distribution', Icons.local_fire_department_outlined);

  const Destination(this.label, this.hint, this.icon);

  final String label;
  final String hint;
  final IconData icon;
}

/// The dashboard's main task: pick an environment and a destination, then
/// build (AUT-1 / AUT-2 / AUT-3, DSH-2, DSH-4). Key it by project.
class ShipCard extends StatefulWidget {
  const ShipCard({super.key});

  @override
  State<ShipCard> createState() => _ShipCardState();
}

class _ShipCardState extends State<ShipCard> {
  BuildOptions? _options;
  String? _track;
  String? _trackEnvId;
  String? _firebasePlatform;
  String? _firebaseEnvId;
  bool _details = false;

  /// Checking whether the upload can work, before anything is built.
  bool _checking = false;

  /// What stopped the last attempt, until the choice changes.
  List<String> _blockers = const [];

  BuildOptions _currentOptions(AppController controller) => _options ?? controller.lastBuildOptions;

  Destination _destination(AppController controller, ProjectConfig project) {
    final saved = controller.state.settings[SettingKeys.destination(project.id)];
    return Destination.values.where((d) => d.name == saved).firstOrNull ?? Destination.apk;
  }

  String _currentTrack(AppController controller) {
    final env = controller.activeEnvironment;
    if (_track != null && _trackEnvId == env?.id) return _track!;
    final fallback = env?.androidTrackDefault ?? PlayTrack.internal;
    return PlayTrack.selectable.contains(fallback) ? fallback : PlayTrack.internal;
  }

  String _currentFirebasePlatform(AppController controller) {
    if (_firebasePlatform != null && _firebaseEnvId == controller.activeEnvironment?.id) {
      return _firebasePlatform!;
    }
    return controller.firebaseDraft.platform;
  }

  Future<void> _editOptions(AppController controller) async {
    final result = await showAppDialog<BuildOptions>(
      context,
      child: ApkOptionsDialog(initial: _currentOptions(controller)),
    );
    if (result != null && mounted) setState(() => _options = result);
  }

  /// Runs [find] and shows what it reports. True when the build may start:
  /// nothing blocks it and the user has not switched environment meanwhile.
  Future<bool> _clear(
    AppController controller,
    Future<List<String>> Function(ProjectConfig project, EnvironmentProfile env) find,
  ) async {
    await controller.syncDetected();
    final project = controller.activeProject;
    final env = controller.activeEnvironment;
    if (project == null || env == null) return false;
    final blockers = await find(project, env);
    if (!mounted ||
        controller.activeProject?.id != project.id ||
        controller.activeEnvironment?.id != env.id) {
      return false;
    }
    setState(() => _blockers = blockers);
    return blockers.isEmpty;
  }

  Future<void> _start(AppController controller, Destination destination) async {
    if (_checking) return;
    setState(() {
      _checking = true;
      _blockers = const [];
    });
    // Ends before the build itself, which reports its own progress.
    Future<void> Function()? launch;
    try {
      launch = switch (destination) {
        Destination.apk => await _prepareApk(controller),
        Destination.play => await _preparePlay(controller),
        Destination.testFlight => await _prepareTestFlight(controller),
        Destination.firebase => await _prepareFirebase(controller),
      };
    } finally {
      if (mounted) setState(() => _checking = false);
    }
    await launch?.call();
  }

  Future<Future<void> Function()?> _prepareApk(AppController controller) async {
    final options = _currentOptions(controller);
    if (!await _clear(controller, (_, _) async => const [])) return null;
    return () => controller.startApkBuild(options);
  }

  Future<Future<void> Function()?> _preparePlay(AppController controller) async {
    final track = _currentTrack(controller);
    if (!await _clear(controller, controller.preflight.blockersForAndroidUpload)) return null;
    if (!mounted) return null;
    if (track == PlayTrack.production || track == PlayTrack.all) {
      final ok = await confirmAction(
        context,
        title: 'Upload to production?',
        message: track == PlayTrack.all
            ? 'One AAB is built and published to internal, beta and PRODUCTION. Production releases go live to all users once reviewed by Google.'
            : 'This publishes the new AAB to the PRODUCTION track. Production releases go live to all users once reviewed by Google.',
        confirmLabel: 'Upload to production',
        danger: true,
      );
      if (!ok) return null;
    }
    return () => controller.startAndroidUpload(trackSelection: track, options: _currentOptions(controller));
  }

  Future<Future<void> Function()?> _prepareTestFlight(AppController controller) async {
    if (!await _clear(controller, controller.preflight.blockersForIosUpload)) return null;
    return () => controller.startIosUpload(options: _currentOptions(controller));
  }

  Future<Future<void> Function()?> _prepareFirebase(AppController controller) async {
    final platform = _currentFirebasePlatform(controller);
    final clear = await _clear(
      controller,
      (project, env) => controller.preflight.blockersForFirebase(project, env, platform),
    );
    final project = controller.activeProject;
    final env = controller.activeEnvironment;
    if (!clear || !mounted || project == null || env == null) return null;
    final release = await showFirebaseDialog(
      context,
      project: project,
      env: env,
      initial: controller.firebaseDraft.copyWith(platform: platform),
      usesStoredKey: controller.hasFirebaseJson,
    );
    if (release == null) return null;
    return () => controller.startFirebaseDistribution(release: release, options: _currentOptions(controller));
  }

  @override
  Widget build(BuildContext context) {
    final controller = AppScope.of(context);
    final project = controller.activeProject;
    final env = controller.activeEnvironment;
    if (project == null || env == null) return const SizedBox.shrink();

    final destination = _destination(controller, project);
    final options = _currentOptions(controller);
    final track = _currentTrack(controller);
    final platform = _currentFirebasePlatform(controller);
    final issues = controller.validateEnvironment(env, project);
    final blocked = issues.any((issue) => issue.blocking);
    // Other builds queue or run alongside; only the identical one is blocked.
    final duplicate = switch (destination) {
      Destination.apk => controller.isPending(project.id, env.id, RunKind.apk),
      Destination.play => controller.isPending(project.id, env.id, RunKind.androidUpload),
      Destination.testFlight => controller.isPending(project.id, env.id, RunKind.iosUpload),
      Destination.firebase => controller.isPending(
        project.id,
        env.id,
        RunKind.firebaseUpload,
        variant: platform,
      ),
    };
    final start = blocked || duplicate || _checking ? null : () => _start(controller, destination);
    final live = destination == Destination.play && (track == PlayTrack.production || track == PlayTrack.all);

    return KeyBindings(
      bindings: {
        const SingleActivator(LogicalKeyboardKey.enter, meta: true, includeRepeats: false): () =>
            start?.call(),
      },
      child: SectionCard(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            _environmentRow(controller, project, env, issues),
            if (_details) ...[const SizedBox(height: AppSpace.md), _environmentDetails(env)],
            if (issues.isNotEmpty) ...[
              const SizedBox(height: AppSpace.md),
              _IssueList(
                issues: [for (final issue in issues) (issue.message, issue.blocking)],
                section: SettingsSection.environments,
              ),
            ],
            const SizedBox(height: AppSpace.lg),
            Semantics(
              label: 'Destination',
              container: true,
              explicitChildNodes: true,
              child: Row(
                children: [
                  for (final option in Destination.values) ...[
                    if (option != Destination.values.first) const SizedBox(width: AppSpace.sm),
                    Expanded(
                      child: _DestinationTile(
                        destination: option,
                        selected: option == destination,
                        onTap: () {
                          setState(() => _blockers = const []);
                          controller.setSetting(SettingKeys.destination(project.id), option.name);
                        },
                      ),
                    ),
                  ],
                ],
              ),
            ),
            const SizedBox(height: AppSpace.lg),
            Row(
              crossAxisAlignment: CrossAxisAlignment.end,
              children: [
                if (destination == Destination.play) ...[
                  SizedBox(
                    width: 200,
                    child: LabeledField(
                      label: 'Play track',
                      child: AppDropdown<String>(
                        value: track,
                        items: [
                          for (final value in PlayTrack.selectable)
                            DropdownMenuItem(value: value, child: Text(PlayTrack.label(value))),
                        ],
                        onChanged: (value) {
                          if (value == null) return;
                          setState(() {
                            _track = value;
                            _trackEnvId = env.id;
                          });
                        },
                      ),
                    ),
                  ),
                  const SizedBox(width: AppSpace.lg),
                ],
                if (destination == Destination.firebase) ...[
                  Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      const FieldLabel('Platform'),
                      SegmentBar<String>(
                        value: platform,
                        onChanged: (value) => setState(() {
                          _firebasePlatform = value;
                          _firebaseEnvId = env.id;
                          _blockers = const [];
                        }),
                        options: const [
                          SegmentOption(value: FirebaseRelease.android, label: 'Android'),
                          SegmentOption(value: FirebaseRelease.ios, label: 'iOS'),
                        ],
                      ),
                    ],
                  ),
                  const SizedBox(width: AppSpace.lg),
                ],
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      const FieldLabel('Build options'),
                      Row(
                        children: [
                          Flexible(
                            child: Text(
                              options.summary,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(fontSize: AppText.body),
                            ),
                          ),
                          TextButton(onPressed: () => _editOptions(controller), child: const Text('Change')),
                        ],
                      ),
                    ],
                  ),
                ),
                const SizedBox(width: AppSpace.lg),
                Tooltip(
                  message: duplicate
                      ? 'This build is already queued or running'
                      : blocked
                      ? 'Fix the environment first'
                      : '⌘↩',
                  child: FilledButton.icon(
                    style: live ? dangerButtonStyle : null,
                    onPressed: start,
                    icon: Icon(_checking || duplicate ? Icons.hourglass_empty : destination.icon, size: 16),
                    label: Text(
                      _checking
                          ? 'Checking setup…'
                          : duplicate
                          ? 'Already building'
                          : switch (destination) {
                              Destination.apk => 'Build APK',
                              Destination.play => 'Upload to ${PlayTrack.label(track)}',
                              Destination.testFlight => 'Upload to TestFlight',
                              Destination.firebase => 'Distribute to testers…',
                            },
                    ),
                  ),
                ),
              ],
            ),
            if (_blockers.isNotEmpty) ...[
              const SizedBox(height: AppSpace.md),
              _IssueList(
                title: 'Not started. Fix this first:',
                issues: [for (final blocker in _blockers) (blocker, true)],
                section: SettingsSection.credentials,
              ),
            ],
          ],
        ),
      ),
    );
  }

  Widget _environmentRow(
    AppController controller,
    ProjectConfig project,
    EnvironmentProfile env,
    List<EnvIssue> issues,
  ) {
    return Row(
      children: [
        Expanded(
          child: Align(
            alignment: Alignment.centerLeft,
            child: SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              child: SegmentBar<String>(
                value: env.id,
                onChanged: (id) {
                  setState(() => _blockers = const []);
                  controller.selectEnvironment(id);
                },
                options: [
                  for (final option in project.environments)
                    SegmentOption(value: option.id, label: option.label),
                ],
              ),
            ),
          ),
        ),
        const SizedBox(width: AppSpace.md),
        if (issues.isEmpty)
          const StatusChip(label: 'Ready', color: Palette.success, icon: Icons.check)
        else
          StatusChip(
            label: '${issues.length} issue${issues.length == 1 ? '' : 's'}',
            color: issues.any((issue) => issue.blocking) ? Palette.danger : Palette.warning,
            icon: Icons.warning_amber_rounded,
          ),
        const SizedBox(width: AppSpace.sm),
        Pressable(
          expanded: _details,
          onTap: () => setState(() => _details = !_details),
          child: Padding(
            padding: const EdgeInsets.all(AppSpace.sm),
            child: Row(
              children: [
                const Text(
                  'Details',
                  style: TextStyle(fontSize: AppText.small, color: Palette.textSecondary),
                ),
                Icon(
                  _details ? Icons.expand_less : Icons.expand_more,
                  size: 16,
                  color: Palette.textSecondary,
                ),
              ],
            ),
          ),
        ),
      ],
    );
  }

  Widget _environmentDetails(EnvironmentProfile env) {
    final defines = [
      if (env.dartDefineFile.isNotEmpty) env.dartDefineFile,
      for (final entry in env.dartDefines.entries) '${entry.key}=${entry.value}',
    ];
    return Wrap(
      spacing: AppSpace.sm,
      runSpacing: AppSpace.sm,
      children: [
        for (final (key, value) in [
          ('Flavor', env.flavor.isEmpty ? '—' : env.flavor),
          ('Entry point', env.target.isEmpty ? '—' : env.target),
          ('Dart defines', defines.isEmpty ? '—' : defines.join(' · ')),
          ('Android package', env.androidPackageName.isEmpty ? 'not detected' : env.androidPackageName),
          ('iOS bundle', env.iosBundleId.isEmpty ? 'not detected' : env.iosBundleId),
        ])
          Container(
            padding: const EdgeInsets.symmetric(horizontal: AppSpace.sm, vertical: AppSpace.xs),
            decoration: BoxDecoration(
              color: Palette.bg,
              borderRadius: BorderRadius.circular(AppRadius.sm),
              border: Border.all(color: Palette.border),
            ),
            child: Text.rich(
              TextSpan(
                text: '$key  ',
                style: const TextStyle(fontSize: AppText.small, color: Palette.textMuted),
                children: [
                  TextSpan(
                    text: value,
                    style: const TextStyle(fontFamily: Palette.monoFamily, color: Palette.text),
                  ),
                ],
              ),
            ),
          ),
      ],
    );
  }
}

class _DestinationTile extends StatelessWidget {
  const _DestinationTile({required this.destination, required this.selected, required this.onTap});

  final Destination destination;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Pressable(
      exclusive: true,
      selected: selected,
      radius: AppRadius.lg,
      color: selected ? Palette.accent.withValues(alpha: 0.12) : Palette.surfaceHigh,
      onTap: onTap,
      child: Container(
        padding: const EdgeInsets.all(AppSpace.md),
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(AppRadius.lg),
          border: Border.all(color: selected ? Palette.accent : Palette.controlBorder),
        ),
        child: Row(
          children: [
            Icon(
              selected ? Icons.check_circle : destination.icon,
              size: 20,
              color: selected ? Palette.accent : Palette.textSecondary,
            ),
            const SizedBox(width: AppSpace.sm),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    destination.label,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(fontSize: AppText.body, fontWeight: FontWeight.w700),
                  ),
                  Text(
                    destination.hint,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(fontSize: AppText.small, color: Palette.textSecondary),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// Problems next to the button they block, with the way to fix them.
class _IssueList extends StatelessWidget {
  const _IssueList({required this.issues, required this.section, this.title});

  /// Message, and whether it blocks the build.
  final List<(String, bool)> issues;
  final SettingsSection section;
  final String? title;

  @override
  Widget build(BuildContext context) {
    final color = issues.any((issue) => issue.$2) ? Palette.danger : Palette.warning;
    return Semantics(
      liveRegion: true,
      child: Container(
        padding: const EdgeInsets.all(AppSpace.md),
        decoration: BoxDecoration(
          color: color.withValues(alpha: 0.08),
          borderRadius: BorderRadius.circular(AppRadius.lg),
          border: Border.all(color: color.withValues(alpha: 0.35)),
        ),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  if (title != null)
                    Text(
                      title!,
                      style: TextStyle(fontSize: AppText.body, fontWeight: FontWeight.w700, color: color),
                    ),
                  for (final (message, blocking) in issues)
                    Padding(
                      padding: const EdgeInsets.symmetric(vertical: 2),
                      child: Row(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Icon(
                            blocking ? Icons.error_outline : Icons.info_outline,
                            size: 16,
                            color: blocking ? Palette.danger : Palette.warning,
                          ),
                          const SizedBox(width: AppSpace.sm),
                          Expanded(
                            child: SelectableText(message, style: const TextStyle(fontSize: AppText.body)),
                          ),
                        ],
                      ),
                    ),
                ],
              ),
            ),
            const SizedBox(width: AppSpace.md),
            OutlinedButton(
              onPressed: () => ShellNav.maybeOf(context)?.open(ShellPage.settings, section: section),
              child: const Text('Open Settings'),
            ),
          ],
        ),
      ),
    );
  }
}
