import 'package:flutter/material.dart';

import '../../app.dart';
import '../../core/app_controller.dart';
import '../../models/build_options.dart';
import '../../models/build_record.dart';
import '../../models/firebase_release.dart';
import '../../models/models.dart';
import '../scheduler/job_dialog.dart';
import '../theme.dart';
import '../widgets/common.dart';
import '../widgets/dialogs.dart';
import '../widgets/form_widgets.dart';
import '../widgets/segment_bar.dart';
import 'firebase_dialog.dart';

/// AUT-1 / AUT-2 / AUT-3 / AUT-4 quick actions on the dashboard.
class QuickActions extends StatefulWidget {
  const QuickActions({super.key});

  @override
  State<QuickActions> createState() => _QuickActionsState();
}

class _QuickActionsState extends State<QuickActions> {
  BuildOptions? _options;
  String? _track;
  String? _trackEnvId;
  String? _firebasePlatform;
  String? _firebaseEnvId;

  BuildOptions _currentOptions(AppController controller) => _options ?? controller.lastBuildOptions;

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

  Future<void> _startFirebase(AppController controller, String platform) async {
    await controller.syncDetected();
    final project = controller.activeProject;
    final env = controller.activeEnvironment;
    if (project == null || env == null) return;
    final blockers = await controller.preflight.blockersForFirebase(project, env, platform);
    if (blockers.isNotEmpty) {
      if (mounted) await _showBlockers('Cannot distribute through Firebase yet', blockers);
      return;
    }
    if (!mounted) return;
    final release = await showFirebaseDialog(
      context,
      project: project,
      env: env,
      initial: controller.firebaseDraft.copyWith(platform: platform),
      usesStoredKey: controller.hasFirebaseJson,
    );
    if (release == null || !mounted) return;
    await controller.startFirebaseDistribution(
      release: release,
      options: _currentOptions(controller),
    );
  }

  Future<void> _editOptions(AppController controller) async {
    final result = await showAppDialog<BuildOptions>(
      context,
      child: ApkOptionsDialog(initial: _currentOptions(controller)),
    );
    if (result != null) setState(() => _options = result);
  }

  Future<void> _showBlockers(String title, List<String> blockers) {
    return showAppDialog<void>(
      context,
      width: 460,
      child: _BlockersBody(title: title, blockers: blockers),
    );
  }

  Future<void> _startApk(AppController controller, BuildOptions options) async {
    await controller.syncDetected();
    await controller.startApkBuild(options);
  }

  Future<void> _startAndroid(AppController controller) async {
    await controller.syncDetected();
    final project = controller.activeProject;
    final env = controller.activeEnvironment;
    if (project == null || env == null) return;
    final blockers = await controller.preflight.blockersForAndroidUpload(project, env);
    if (blockers.isNotEmpty) {
      if (mounted) await _showBlockers('Cannot upload to Google Play yet', blockers);
      return;
    }
    if (!mounted) return;
    final track = _currentTrack(controller);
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
      if (!ok) return;
    }
    await controller.startAndroidUpload(
      trackSelection: track,
      options: _currentOptions(controller),
    );
  }

  Future<void> _startIos(AppController controller) async {
    await controller.syncDetected();
    final project = controller.activeProject;
    final env = controller.activeEnvironment;
    if (project == null || env == null) return;
    final blockers = await controller.preflight.blockersForIosUpload(project, env);
    if (blockers.isNotEmpty) {
      if (mounted) await _showBlockers('Cannot upload to TestFlight yet', blockers);
      return;
    }
    if (!mounted) return;
    await controller.startIosUpload(options: _currentOptions(controller));
  }

  Future<void> _schedule(AppController controller) async {
    final project = controller.activeProject;
    if (project == null) return;
    final result = await showJobDialog(context);
    if (result == null) return;
    final error = await controller.createJob(
      environmentId: result.environmentId,
      scheduleType: result.scheduleType,
      spec: result.spec,
      buildOptions: result.buildOptions,
      enabled: result.enabled,
    );
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(
      content: Text(
        error == null
            ? 'Scheduled job created and loaded into launchd.'
            : 'Job saved, but launchd could not load it: $error',
      ),
    ));
  }

  @override
  Widget build(BuildContext context) {
    final controller = AppScope.of(context);
    final project = controller.activeProject;
    final env = controller.activeEnvironment;
    if (project == null || env == null) return const SizedBox.shrink();

    final options = _currentOptions(controller);
    final track = _currentTrack(controller);
    final firebasePlatform = _currentFirebasePlatform(controller);
    final blocking = controller.environmentHasBlockingIssues(env, project);
    // Other builds queue or run alongside; only the identical one is blocked.
    bool canRun(String kind, {String variant = ''}) =>
        !blocking && !controller.isPending(project.id, env.id, kind, variant: variant);
    final activeJobs = controller.state.jobsFor(project.id).where((job) => job.enabled).length;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (blocking)
          Padding(
            padding: const EdgeInsets.only(bottom: 12),
            child: ErrorCard(
              headline: 'Environment "${env.label}" has blocking issues',
              suggestion: controller
                  .validateEnvironment(env, project)
                  .where((issue) => issue.blocking)
                  .map((issue) => issue.message)
                  .join('\n'),
            ),
          ),
        LayoutBuilder(
          builder: (context, constraints) {
            final cardWidth = (constraints.maxWidth - 14) / 2;
            return Wrap(
              spacing: 14,
              runSpacing: 14,
              children: [
                SizedBox(
                  width: cardWidth,
                  child: _ActionCard(
                    icon: Icons.android,
                    title: 'Build APK',
                    subtitle: 'flutter build apk · ${options.summary}',
                    children: [
                      Row(
                        children: [
                          Expanded(
                            child: FilledButton.icon(
                              onPressed: canRun(RunKind.apk) ? () => _startApk(controller, options) : null,
                              icon: const Icon(Icons.download_rounded, size: 16),
                              label: const Text('Build APK'),
                            ),
                          ),
                          const SizedBox(width: 8),
                          OutlinedButton.icon(
                            onPressed: () => _editOptions(controller),
                            icon: const Icon(Icons.tune, size: 15),
                            label: const Text('Options'),
                          ),
                        ],
                      ),
                    ],
                  ),
                ),
                SizedBox(
                  width: cardWidth,
                  child: _ActionCard(
                    icon: Icons.cloud_upload_outlined,
                    title: 'Build & Upload Android',
                    subtitle: 'flutter build appbundle → fastlane supply',
                    children: [
                      const FieldLabel('Play track'),
                      AppDropdown<String>(
                        value: track,
                        items: [
                          for (final value in PlayTrack.selectable)
                            DropdownMenuItem(value: value, child: Text(PlayTrack.label(value))),
                        ],
                        onChanged: (value) {
                          if (value == null) return;
                          setState(() {
                            _track = value;
                            _trackEnvId = controller.activeEnvironment?.id;
                          });
                        },
                      ),
                      const SizedBox(height: 10),
                      SizedBox(
                        width: double.infinity,
                        child: FilledButton.icon(
                          onPressed: canRun(RunKind.androidUpload) ? () => _startAndroid(controller) : null,
                          icon: const Icon(Icons.rocket_launch_outlined, size: 16),
                          label: Text('Upload to ${PlayTrack.label(track)}'),
                        ),
                      ),
                    ],
                  ),
                ),
                SizedBox(
                  width: cardWidth,
                  child: _ActionCard(
                    icon: Icons.flight_takeoff,
                    title: 'Build & Upload iOS',
                    subtitle: 'flutter build ipa → fastlane pilot (TestFlight)',
                    children: [
                      SizedBox(
                        width: double.infinity,
                        child: FilledButton.icon(
                          onPressed: canRun(RunKind.iosUpload) ? () => _startIos(controller) : null,
                          icon: const Icon(Icons.upload_outlined, size: 16),
                          label: const Text('Upload to TestFlight'),
                        ),
                      ),
                    ],
                  ),
                ),
                SizedBox(
                  width: cardWidth,
                  child: _ActionCard(
                    icon: Icons.local_fire_department_outlined,
                    title: 'Firebase App Distribution',
                    subtitle: 'flutter build → firebase appdistribution:distribute',
                    children: [
                      SegmentBar<String>(
                        value: firebasePlatform,
                        onChanged: (value) => setState(() {
                          _firebasePlatform = value;
                          _firebaseEnvId = env.id;
                        }),
                        options: const [
                          SegmentOption(value: FirebaseRelease.android, label: 'Android'),
                          SegmentOption(value: FirebaseRelease.ios, label: 'iOS'),
                        ],
                      ),
                      const SizedBox(height: 10),
                      SizedBox(
                        width: double.infinity,
                        child: FilledButton.icon(
                          onPressed:
                              canRun(RunKind.firebaseUpload, variant: firebasePlatform)
                                  ? () => _startFirebase(controller, firebasePlatform)
                                  : null,
                          icon: const Icon(Icons.send_outlined, size: 16),
                          label: const Text('Distribute to testers…'),
                        ),
                      ),
                    ],
                  ),
                ),
                SizedBox(
                  width: cardWidth,
                  child: _ActionCard(
                    icon: Icons.schedule_outlined,
                    title: 'Scheduled APK jobs',
                    subtitle: 'launchd agents run even when Flautima is closed',
                    children: [
                      Row(
                        children: [
                          Expanded(
                            child: OutlinedButton.icon(
                              onPressed: () => _schedule(controller),
                              icon: const Icon(Icons.add_alarm, size: 16),
                              label: const Text('Schedule APK build'),
                            ),
                          ),
                          const SizedBox(width: 10),
                          StatusChip(
                            label: '$activeJobs active',
                            color: activeJobs > 0 ? Palette.accent : Palette.textMuted,
                            icon: Icons.schedule,
                          ),
                        ],
                      ),
                    ],
                  ),
                ),
              ],
            );
          },
        ),
      ],
    );
  }
}

class _ActionCard extends StatelessWidget {
  const _ActionCard({
    required this.icon,
    required this.title,
    required this.subtitle,
    required this.children,
  });

  final IconData icon;
  final String title;
  final String subtitle;
  final List<Widget> children;

  @override
  Widget build(BuildContext context) {
    return SectionCard(
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Container(
                width: 32,
                height: 32,
                decoration: BoxDecoration(
                  color: Palette.accent.withValues(alpha: 0.12),
                  borderRadius: BorderRadius.circular(9),
                ),
                child: Icon(icon, size: 18, color: Palette.accent),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(title, style: const TextStyle(fontSize: 13.5, fontWeight: FontWeight.w700)),
                    Text(
                      subtitle,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(fontSize: 11.5, color: Palette.textMuted),
                    ),
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: 14),
          ...children,
        ],
      ),
    );
  }
}

class _BlockersBody extends StatelessWidget {
  const _BlockersBody({required this.title, required this.blockers});

  final String title;
  final List<String> blockers;

  @override
  Widget build(BuildContext context) {
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            const Icon(Icons.report_problem_outlined, color: Palette.warning, size: 20),
            const SizedBox(width: 8),
            Expanded(child: Text(title, style: Theme.of(context).textTheme.titleMedium)),
          ],
        ),
        const SizedBox(height: 12),
        for (final blocker in blockers)
          Padding(
            padding: const EdgeInsets.only(bottom: 8),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Padding(
                  padding: EdgeInsets.only(top: 6),
                  child: Icon(Icons.circle, size: 5, color: Palette.warning),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    blocker,
                    style: const TextStyle(fontSize: 13, color: Palette.text, height: 1.4),
                  ),
                ),
              ],
            ),
          ),
        const SizedBox(height: 12),
        Align(
          alignment: Alignment.centerRight,
          child: FilledButton(
            onPressed: () => Navigator.of(context).pop(),
            child: const Text('Got it'),
          ),
        ),
      ],
    );
  }
}
