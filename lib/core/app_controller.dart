import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';

import '../models/app_state.dart';
import '../models/build_options.dart';
import '../models/build_record.dart';
import '../models/environment_profile.dart';
import '../models/firebase_release.dart';
import '../models/models.dart';
import '../models/preflight.dart';
import '../models/project_config.dart';
import '../models/scheduled_job.dart';
import '../services/asc_verifier.dart';
import '../services/build_scheduler.dart';
import '../services/build_service.dart';
import '../services/build_workspace.dart';
import '../services/credential_service.dart';
import '../services/firebase_config.dart';
import '../services/git_service.dart';
import '../services/job_runner.dart';
import '../services/keep_awake.dart';
import '../services/keychain_service.dart';
import '../services/launchd_service.dart';
import '../services/log_service.dart';
import '../services/native_bridge.dart';
import '../services/notification_service.dart';
import '../services/preflight_service.dart';
import '../services/process_runner.dart';
import '../services/project_detector.dart';
import '../services/project_inspector.dart';
import '../services/project_watcher.dart';
import '../services/shell_env.dart';
import '../services/state_store.dart';
import '../services/uninstall_service.dart';
import '../services/version_service.dart';
import '../util/format.dart';
import '../util/mutex.dart';
import 'analysis_controller.dart';
import 'app_paths.dart';
import 'log_buffer.dart';

class EnvIssue {
  final String message;
  final bool blocking;
  const EnvIssue(this.message, {this.blocking = false});
}

/// A run shown in the log drawer: queued, running, finished or read from disk.
class ActiveRun {
  ActiveRun({
    required this.id,
    required this.title,
    required this.kind,
    required this.status,
    required this.startedAt,
    this.environmentLabel = '',
    this.projectId = '',
    this.projectName = '',
    this.environmentId = '',
    this.variant = '',
    this.jobId,
  });

  final String id;
  final String title;
  final String kind;
  String status;

  /// When it was queued, then when it actually started.
  DateTime startedAt;
  DateTime? finishedAt;
  String environmentLabel;
  final String projectId;
  final String projectName;
  final String environmentId;

  /// Tells apart runs of one kind that may run together (Firebase platform).
  final String variant;

  /// The scheduled job behind a "Run Now".
  final String? jobId;

  final LogBuffer log = LogBuffer();
  List<LogLine> get lines => log.lines;
  final List<String> artifacts = [];
  String? errorHeadline;
  String? errorSuggestion;
  int? exitCode;
  File? logFile;
  RunControl? control;
  bool fromHistory = false;

  bool get isQueued => status == RunStatus.queued;
  bool get isRunning => status == RunStatus.running;

  /// Queued or running.
  bool get isPending => isQueued || isRunning;

  Duration get duration => (finishedAt ?? DateTime.now()).difference(startedAt);
}

class AppController extends ChangeNotifier {
  AppController({
    StateStore? store,
    KeychainBackend? keychain,
    BuildService? buildService,
    BuildScheduler? scheduler,
    KeepAwake? keepAwake,
    Future<FvmInfo> Function(String projectPath)? inspectFvm,
    Future<void> Function(String title, String body)? notifier,
    AnalysisController? analysis,
  })  : analysis = analysis ?? AnalysisController(),
        store = store ?? StateStore(),
        scheduler = scheduler ?? BuildScheduler(),
        keepAwake = keepAwake ?? KeepAwake.shared,
        _inspectFvm = inspectFvm ?? ProjectInspector.inspectFvm,
        _notifier = notifier ?? NotificationService.notify {
    credentials = CredentialService(keychain: keychain);
    preflight = PreflightService(credentials: credentials);
    this.buildService = buildService ?? BuildService(credentials: credentials);
  }

  /// The Analyze page's state; it notifies on its own.
  final AnalysisController analysis;

  final BuildScheduler scheduler;
  final KeepAwake keepAwake;
  final Future<FvmInfo> Function(String projectPath) _inspectFvm;
  final Future<void> Function(String title, String body) _notifier;

  final StateStore store;
  late final CredentialService credentials;
  late final PreflightService preflight;
  late final BuildService buildService;

  AppState state = AppState();
  bool ready = false;

  ProjectInspection? inspection;
  bool inspecting = false;

  /// What the active project's own files say (ids, flavors, define keys).
  ProjectDetection? detection;

  /// Queued, running and recently finished runs of this session.
  final List<ActiveRun> runs = [];
  static const int _keptFinishedRuns = 6;

  /// The run shown in the log drawer: one of [runs], or a stored log.
  ActiveRun? activeRun;
  bool logDrawerOpen = false;
  Timer? _notifyTimer;

  bool addProjectFlow = false;
  List<PreflightCheck> preflightChecks = const [];

  final Map<String, bool> jobLoaded = {};
  final Map<String, String> jobErrors = {};

  bool hasPlayJson = false;
  bool hasAscKey = false;
  bool hasFirebaseJson = false;
  final Set<String> keystorePasswordEnvs = {};

  bool get hasPendingRuns => runs.any((run) => run.isPending);

  bool hasPendingRunFor(String projectId) =>
      runs.any((run) => run.isPending && run.projectId == projectId);

  /// Whether this very build is already queued or running.
  bool isPending(String projectId, String environmentId, String kind, {String variant = ''}) =>
      runs.any((run) =>
          run.isPending &&
          run.projectId == projectId &&
          run.environmentId == environmentId &&
          run.kind == kind &&
          run.variant == variant);

  bool isJobPending(String jobId) => runs.any((run) => run.isPending && run.jobId == jobId);

  ProjectConfig? get activeProject => state.activeProject;

  EnvironmentProfile? get activeEnvironment {
    final project = activeProject;
    if (project == null) return null;
    final envId = state.environmentIdFor(project.id);
    return project.environmentById(envId) ??
        (project.environments.isNotEmpty ? project.environments.first : null);
  }

  BuildOptions get lastBuildOptions {
    final project = activeProject;
    if (project == null) return const BuildOptions();
    final raw = state.settings[SettingKeys.lastBuildOptions(project.id)];
    if (raw != null) {
      try {
        final decoded = jsonDecode(raw);
        if (decoded is Map) return BuildOptions.fromJson(Map<String, dynamic>.from(decoded));
      } catch (_) {}
    }
    return const BuildOptions();
  }

  // ---------------------------------------------------------------- lifecycle

  Future<void> initialize() async {
    state = await store.load();
    ready = true;
    notifyListeners();
    unawaited(_startupTasks());
  }

  Future<void> _startupTasks() async {
    await BuildWorkspace.sweep();
    await refreshCredentialPresence();
    if (activeProject != null) {
      await refreshInspection();
    }
    await reconcileOneOffJobs();
    await syncScheduledJobs();
  }

  Future<void> _save() async {
    try {
      await store.save(state);
    } catch (_) {}
  }

  /// Throttles listener notifications while log lines stream in.
  void _notifySoon() {
    if (_notifyTimer != null) return;
    _notifyTimer = Timer(const Duration(milliseconds: 80), () {
      _notifyTimer = null;
      notifyListeners();
    });
  }

  void _notifyNow() {
    _notifyTimer?.cancel();
    _notifyTimer = null;
    notifyListeners();
  }

  /// Reloads state written by background jobs and refreshes the dashboard.
  Future<void> syncFromDisk() async {
    state = await store.load();
    _issues.clear();
    await refreshCredentialPresence();
    if (activeProject != null) await refreshInspection();
    _notifyNow();
  }

  // --------------------------------------------------------------- onboarding

  Future<void> setOnboardingStep(String step) async {
    state.onboardingStep = step;
    await _save();
    _notifyNow();
  }

  Future<void> skipTutorial() async {
    state.tutorialSeen = true;
    if (state.onboardingStep == OnboardingStep.intro) {
      state.onboardingStep = OnboardingStep.codebase;
    }
    await _save();
    _notifyNow();
  }

  Future<void> completeOnboarding() async {
    state.tutorialSeen = true;
    state.onboardingComplete = true;
    state.onboardingStep = OnboardingStep.done;
    addProjectFlow = false;
    await _save();
    _notifyNow();
  }

  void beginAddProjectFlow() {
    addProjectFlow = true;
    state.onboardingStep = OnboardingStep.codebase;
    _notifyNow();
  }

  void cancelAddProjectFlow() {
    addProjectFlow = false;
    state.onboardingStep = OnboardingStep.done;
    _notifyNow();
  }

  // ----------------------------------------------------------------- projects

  Future<ProjectConfig> registerProject({
    required String path,
    required String name,
    String? pinnedFlutterVersion,
  }) async {
    for (final project in state.projects) {
      if (project.path == path) {
        state.selectProject(project.id);
        await _save();
        _notifyNow();
        return project;
      }
    }
    final project = ProjectConfig.create(
      name: name,
      path: path,
      pinnedFlutterVersion: pinnedFlutterVersion,
    );
    state.projects.add(project);
    state.activeProjectId = project.id;
    state.selectedEnvironment[project.id] = project.environments.first.id;
    await _save();
    _notifyNow();
    return project;
  }

  Future<void> updateActiveProject(ProjectConfig updated) async {
    final index = state.projects.indexWhere((p) => p.id == updated.id);
    if (index < 0) return;
    state.projects[index] = updated;
    await _save();
    _notifyNow();
  }

  Future<void> selectProject(String projectId) async {
    state.selectProject(projectId);
    await _save();
    inspection = null;
    analysis.reset();
    _notifyNow();
    await refreshCredentialPresence();
    await refreshInspection();
  }

  Future<void> selectEnvironment(String envId) async {
    final project = activeProject;
    if (project == null) return;
    state.selectedEnvironment[project.id] = envId;
    await _save();
    _notifyNow();
  }

  Future<void> saveEnvironmentProfile(EnvironmentProfile updated) async {
    final project = activeProject;
    if (project == null) return;
    final found = detection;
    final resolved =
        found != null && found.projectPath == project.path ? found.apply(updated) : updated;
    final envs = project.environments
        .map((env) => env.id == resolved.id ? resolved : env)
        .toList();
    final index = state.projects.indexWhere((p) => p.id == project.id);
    state.projects[index] = project.copyWith(environments: envs);
    await _save();
    await refreshCredentialPresence();
    _notifyNow();
  }

  Future<void> setSetting(String key, String value) async {
    state.settings[key] = value;
    await _save();
    _notifyNow();
  }

  String get ideCommand {
    final raw = state.settings[SettingKeys.ideCommand]?.trim() ?? '';
    return raw.isEmpty ? 'code' : raw;
  }

  // --------------------------------------------------------------- inspection

  // ------------------------------------------------------------ live refresh

  ProjectWatcher? _watcher;
  final Set<String> _changedFiles = {};
  bool _applyingChanges = false;

  void _watchActiveProject() {
    final path = activeProject?.path;
    if (path == _watcher?.root) return;
    _stopWatching();
    if (path == null || !Directory(path).existsSync()) return;
    _watcher = ProjectWatcher(path, onChanged: (paths) => unawaited(_onFilesChanged(paths)))
      ..start();
  }

  void _stopWatching() {
    _watcher?.dispose();
    _watcher = null;
    _changedFiles.clear();
  }

  Future<void> _onFilesChanged(Set<String> paths) async {
    _changedFiles.addAll(paths);
    // One update at a time, so an older read never lands after a newer one.
    if (_applyingChanges) return;
    _applyingChanges = true;
    try {
      while (_changedFiles.isNotEmpty) {
        final batch = {..._changedFiles};
        _changedFiles.clear();
        await _applyChanges(batch);
      }
    } catch (_) {
      // A file vanished mid-read; the next change brings it up to date.
    } finally {
      _applyingChanges = false;
    }
  }

  /// Re-reads only what [paths] can have changed: saving a source file must not
  /// start the slow Flutter version checks.
  Future<void> _applyChanges(Set<String> paths) async {
    final project = activeProject;
    if (project == null || project.path != _watcher?.root) return;
    while (inspecting) {
      await Future<void>.delayed(const Duration(milliseconds: 100));
    }
    _issues.clear();
    if (paths.any(ProjectWatcher.affectsAnalysis)) analysis.markSourcesStale();
    if (paths.any(ProjectWatcher.affectsFvm)) _fvmCache.remove(project.path);
    if (paths.any(ProjectWatcher.affectsDetection)) await syncDetected();
    final current = inspection;
    if (current == null || current.projectPath != project.path) {
      await refreshInspection();
      return;
    }
    final fvm = paths.any(ProjectWatcher.affectsFvm) ? await _fvm(project.path) : current.fvm;
    final pubspec = await ProjectInspector.readPubspec(project.path);
    final git = await GitService.inspect(project.path);
    final limit = state.settingInt(SettingKeys.gitGraphLimit, fallback: 40);
    final graph = paths.any(ProjectWatcher.affectsGitHistory)
        ? await GitService.graph(project.path, limit: limit.clamp(10, 100))
        : current.graph;
    if (activeProject?.id != project.id) return;
    inspection = ProjectInspection(
      projectPath: project.path,
      pubspec: pubspec,
      fvm: fvm,
      git: git,
      graph: graph,
      inspectedAt: DateTime.now(),
    );
    _notifyNow();
  }

  @override
  void dispose() {
    _stopWatching();
    _notifyTimer?.cancel();
    for (final run in runs) {
      run.log.cancel();
    }
    analysis.dispose();
    super.dispose();
  }

  // --------------------------------------------------------------- refresh

  final Map<String, FvmInfo> _fvmCache = {};

  /// Asking FVM for the Flutter version takes seconds, so the answer is kept
  /// until an FVM file changes or the user presses Refresh.
  Future<FvmInfo> _fvm(String path) async {
    final cached = _fvmCache[path];
    if (cached != null && cached.pinnedVersion == await ProjectInspector.readPinnedVersion(path)) {
      return cached;
    }
    final info = await _inspectFvm(path);
    final failed = info.fvmInstalled && info.pinnedVersion != null && info.resolvedFlutterVersion == null;
    if (!failed) _fvmCache[path] = info;
    return info;
  }

  /// [force] also asks FVM again.
  Future<void> refreshInspection({bool force = false}) async {
    if (force) _fvmCache.remove(activeProject?.path);
    _issues.clear();
    _watchActiveProject();
    await syncDetected();
    final project = activeProject;
    if (project == null || inspecting) return;
    inspecting = true;
    _notifySoon();
    try {
      final limit = state.settingInt(SettingKeys.gitGraphLimit, fallback: 40);
      inspection = await ProjectInspector.inspect(
        project,
        graphLimit: limit.clamp(10, 100),
        fvm: _fvm(project.path),
      );
    } catch (_) {
      inspection = null;
    } finally {
      inspecting = false;
      _notifyNow();
    }
  }

  /// Writes the app version to the project; returns an error message or null.
  Future<String?> setAppVersion(String versionName, int buildNumber) async {
    final project = activeProject;
    if (project == null) return 'No active project.';
    if (hasPendingRunFor(project.id)) return 'Wait for the running build or upload to finish.';
    try {
      VersionService.write(
        project.path,
        VersionService.plan(project.path, versionName, buildNumber),
      );
    } catch (error) {
      return 'Could not write the version: $error';
    }
    // Show it at once: a refresh already under way may have read the old value.
    final current = inspection;
    if (current != null && current.projectPath == project.path) {
      inspection = ProjectInspection(
        projectPath: current.projectPath,
        pubspec: await ProjectInspector.readPubspec(project.path),
        fvm: current.fvm,
        git: current.git,
        graph: current.graph,
        inspectedAt: current.inspectedAt,
      );
      _notifyNow();
    }
    unawaited(refreshInspection());
    return null;
  }

  /// Re-reads bundle identifiers, the dart define file and the FVM pin from the
  /// active project and stores them, so builds and uploads use current values.
  Future<void> syncDetected() async {
    final project = activeProject;
    // An unreachable folder (e.g. an unmounted drive) must not wipe saved values.
    if (project == null ||
        !File(AppPaths.join(project.path, 'pubspec.yaml')).existsSync()) {
      return;
    }
    try {
      final found = await ProjectDetector.detect(project.path);
      final pinned = await ProjectInspector.readPinnedVersion(project.path);
      final index = state.projects.indexWhere((p) => p.id == project.id);
      if (index < 0) return;
      final current = state.projects[index];
      final updated = current.copyWith(
        environments: current.environments.map(found.apply).toList(),
        pinnedFlutterVersion: pinned,
        clearPinnedVersion: pinned == null,
      );
      detection = found;
      _issues.clear();
      if (jsonEncode(updated.toJson()) != jsonEncode(current.toJson())) {
        state.projects[index] = updated;
        await _save();
      }
      _notifyNow();
    } catch (_) {
      // Unreadable project files: keep what is already stored.
    }
  }

  /// Checked on every rebuild, so the file lookups are remembered until the
  /// project is read again.
  final Map<(EnvironmentProfile, ProjectDetection?, String), List<EnvIssue>> _issues = {};

  /// Validates environment mappings before enabling build buttons (DSH-4).
  List<EnvIssue> validateEnvironment(EnvironmentProfile env, ProjectConfig project) {
    // The environment editor checks a new draft on every keystroke.
    if (_issues.length > 32) _issues.clear();
    return _issues.putIfAbsent((env, detection, project.path), () => _validate(env, project));
  }

  List<EnvIssue> _validate(EnvironmentProfile env, ProjectConfig project) {
    final issues = <EnvIssue>[];
    final flavor = env.flavor.trim();
    if (flavor.isNotEmpty && !RegExp(r'^[a-zA-Z0-9_]+$').hasMatch(flavor)) {
      issues.add(const EnvIssue('Flavor names may only contain letters, numbers and underscores.', blocking: true));
    }
    if (env.target.trim().isNotEmpty &&
        !File(AppPaths.join(project.path, env.target.trim())).existsSync()) {
      issues.add(EnvIssue('Target entry point ${env.target.trim()} was not found.'));
    }
    if (env.dartDefineFile.trim().isNotEmpty &&
        !File(AppPaths.join(project.path, env.dartDefineFile.trim())).existsSync()) {
      issues.add(EnvIssue('Dart define file ${env.dartDefineFile.trim()} was not found.'));
    }
    final found = detection;
    if (found != null && found.projectPath == project.path) {
      if (flavor.isNotEmpty &&
          !found.flavors.any((name) => name.toLowerCase() == flavor.toLowerCase())) {
        issues.add(EnvIssue(
          'No "$flavor" flavor found in the Android or iOS project, so --flavor=$flavor is likely '
          'to fail. Clear the Flavor field or add the flavor.',
        ));
      }
      final unset = env.dartDefineFile.trim().isEmpty
          ? (found.stringKeys.difference(env.dartDefines.keys.toSet()).toList()..sort())
          : const <String>[];
      for (final key in unset) {
        final handled = found.selectorValues[key];
        issues.add(EnvIssue(
          '${env.label} has no value for $key, so the default in code is used. Add $key=… under '
          'Dart defines${handled == null ? '' : ' (the code handles ${handled.join(', ')})'}.',
        ));
      }
    }
    if (env.androidTrackDefault.trim().isNotEmpty &&
        !PlayTrack.selectable.contains(env.androidTrackDefault.trim())) {
      issues.add(const EnvIssue('Default Android track is not a known Play track.'));
    }
    return issues;
  }

  bool environmentHasBlockingIssues(EnvironmentProfile env, ProjectConfig project) =>
      validateEnvironment(env, project).any((issue) => issue.blocking);

  // -------------------------------------------------------------- credentials

  Future<void> refreshCredentialPresence() async {
    final project = activeProject;
    if (project == null) {
      hasPlayJson = false;
      hasAscKey = false;
      hasFirebaseJson = false;
      keystorePasswordEnvs.clear();
      return;
    }
    try {
      hasPlayJson = await credentials.hasPlayJson(project.id);
      hasAscKey = await credentials.hasAsc(project.id);
      hasFirebaseJson = await credentials.hasFirebaseJson(project.id);
      keystorePasswordEnvs.clear();
      for (final env in project.environments) {
        if (await credentials.hasKeystorePassword(env)) {
          keystorePasswordEnvs.add(env.id);
        }
      }
    } catch (_) {
      // Keychain unavailable (e.g. locked): treat as absent.
    }
    _notifySoon();
  }

  Future<String?> savePlayJson(String json) async {
    final project = activeProject;
    if (project == null) return 'No active project.';
    try {
      await credentials.savePlayJson(project.id, json);
    } on KeychainException catch (error) {
      return error.message;
    } catch (error) {
      return error.toString();
    }
    await refreshCredentialPresence();
    _notifyNow();
    return null;
  }

  Future<String?> removePlayJson() async {
    final project = activeProject;
    if (project == null) return 'No active project.';
    try {
      await credentials.deletePlayJson(project.id);
    } catch (error) {
      return error.toString();
    }
    await refreshCredentialPresence();
    _notifyNow();
    return null;
  }

  Future<String?> saveAscKey({
    required String keyId,
    required String issuerId,
    required String p8Content,
  }) async {
    final project = activeProject;
    if (project == null) return 'No active project.';
    try {
      await credentials.saveAsc(
        project.id,
        AscCredentials(keyId: keyId, issuerId: issuerId, p8Content: p8Content),
      );
    } on KeychainException catch (error) {
      return error.message;
    } catch (error) {
      return error.toString();
    }
    await refreshCredentialPresence();
    _notifyNow();
    return null;
  }

  Future<String?> removeAscKey() async {
    final project = activeProject;
    if (project == null) return 'No active project.';
    try {
      await credentials.deleteAsc(project.id);
    } catch (error) {
      return error.toString();
    }
    await refreshCredentialPresence();
    _notifyNow();
    return null;
  }

  /// Live App Store Connect check for the key currently stored in the Keychain.
  /// Returns null when no key is stored.
  Future<AscVerification?> verifyStoredAscKey() async {
    final project = activeProject;
    if (project == null) return null;
    final asc = await credentials.loadAsc(project.id);
    if (asc == null) return null;
    return AscVerifier.verify(asc);
  }

  Future<String?> saveFirebaseJson(String json) async {
    final project = activeProject;
    if (project == null) return 'No active project.';
    try {
      await credentials.saveFirebaseJson(project.id, json);
    } on KeychainException catch (error) {
      return error.message;
    } catch (error) {
      return error.toString();
    }
    await refreshCredentialPresence();
    _notifyNow();
    return null;
  }

  Future<String?> removeFirebaseJson() async {
    final project = activeProject;
    if (project == null) return 'No active project.';
    try {
      await credentials.deleteFirebaseJson(project.id);
    } catch (error) {
      return error.toString();
    }
    await refreshCredentialPresence();
    _notifyNow();
    return null;
  }

  Future<String?> saveKeystorePassword(EnvironmentProfile env, String password) async {
    if (password.isEmpty) return 'Keystore password is empty.';
    try {
      await credentials.saveKeystorePassword(env, password);
    } catch (error) {
      return error.toString();
    }
    await refreshCredentialPresence();
    _notifyNow();
    return null;
  }

  // ------------------------------------------------------------- build runs

  void _appendLine(ActiveRun run, String text, {String stream = 'system'}) {
    run.log.add(LogLine(text, stream: stream));
  }

  /// Adds a queued run and brings it into view.
  ActiveRun _prepareRun({
    required String title,
    required String kind,
    required ProjectConfig project,
    required EnvironmentProfile env,
    String variant = '',
    String? jobId,
  }) {
    final run = ActiveRun(
      id: newId(),
      title: title,
      kind: kind,
      status: RunStatus.queued,
      startedAt: DateTime.now(),
      environmentLabel: env.label,
      projectId: project.id,
      projectName: project.name,
      environmentId: env.id,
      variant: variant,
      jobId: jobId,
    );
    run.control = RunControl();
    // Each finished run holds thousands of lines, so only a few are kept.
    final finished = runs.where((r) => !r.isPending).toList();
    for (var i = 0; i < finished.length - _keptFinishedRuns + 1; i++) {
      runs.remove(finished[i]);
    }
    runs.add(run);
    activeRun = run;
    logDrawerOpen = true;
    return run;
  }

  void _markRunning(ActiveRun run) {
    run.status = RunStatus.running;
    run.startedAt = DateTime.now();
    _notifyNow();
  }

  Future<void> _recordRunStart(ActiveRun run, ProjectConfig project, EnvironmentProfile env) async {
    state.history.insert(
      0,
      BuildRecord(
        id: run.id,
        projectId: project.id,
        environmentId: env.id,
        kind: run.kind,
        title: run.title,
        status: RunStatus.running,
        startedAt: run.startedAt.toUtc().toIso8601String(),
        logPath: run.logFile?.path,
      ),
    );
    if (state.history.length > 200) state.history.removeRange(200, state.history.length);
    // Show it before the disk write, which may wait behind other runs.
    _notifyNow();
    await _save();
  }

  void _finishRun(ActiveRun run, RunOutcome? outcome) {
    run.status = outcome?.status ?? RunStatus.failed;
    run.finishedAt = DateTime.now();
    run.exitCode = outcome?.exitCode;
    run.artifacts
      ..clear()
      ..addAll(outcome?.artifacts ?? const []);
    run.errorHeadline = outcome?.errorHeadline;
    run.errorSuggestion = outcome?.errorSuggestion;
    run.log.flush();
  }

  Future<void> _recordRunFinish(ActiveRun run) async {
    final index = state.history.indexWhere((r) => r.id == run.id);
    if (index >= 0) {
      final record = state.history[index];
      state.history[index] = record.copyWith(
        status: run.status,
        finishedAt: isoNow(),
        exitCode: run.exitCode,
        artifacts: run.artifacts,
        logPath: run.logFile?.path,
        meta: {
          ...record.meta,
          if (run.errorHeadline != null && run.errorHeadline!.isNotEmpty) 'error': run.errorHeadline!,
          if (run.errorSuggestion != null && run.errorSuggestion!.isNotEmpty)
            'suggestion': run.errorSuggestion!,
        },
      );
    }
    _notifyNow();
    await _save();
  }

  Future<void> _notifyRunFinished(ActiveRun run) async {
    final succeeded = run.status == RunStatus.success;
    final title = succeeded
        ? '${run.title} succeeded'
        : (run.status == RunStatus.cancelled ? '${run.title} cancelled' : '${run.title} failed');
    final body = succeeded
        ? 'Completed in ${formatDuration(run.duration)}'
        : (run.errorHeadline ?? 'Exit code ${run.exitCode ?? '?'}');
    await _notifier(title, body);
  }

  Future<void> Function()? _holdAwake() {
    if (!state.settingBool(SettingKeys.keepAwakeDuringJobs, fallback: true)) return null;
    return keepAwake.hold();
  }

  int get parallelBuilds => state
      .settingInt(SettingKeys.maxParallelBuilds, fallback: BuildScheduler.defaultLimit)
      .clamp(1, BuildScheduler.maxSlots);

  bool get oneBuildOnBattery => state.settingBool(SettingKeys.oneBuildOnBattery, fallback: true);

  /// Run logs are made one at a time, so runs reach the build queue in the
  /// order they were started.
  final Mutex _logOrder = Mutex();

  Future<void> _launchRun({
    required ProjectConfig project,
    required EnvironmentProfile env,
    required String title,
    required String kind,
    required String lockOwner,
    required BuildOptions options,
    String variant = '',
    required Future<RunOutcome> Function(LogSession session, ActiveRun run, ProjectConfig project)
        execute,
  }) async {
    // Added before the first await, so a second click sees it.
    final run = _prepareRun(title: title, kind: kind, project: project, env: env, variant: variant);
    _notifyNow();
    final LogSession session;
    try {
      session = await _logOrder.run(() => LogService.createBuildLog(run.id));
    } catch (error) {
      _finishRun(run, null);
      run.errorHeadline = 'Could not create the log file';
      run.errorSuggestion = error.toString();
      _notifyNow();
      return;
    }
    run.logFile = session.file;

    void note(String text) {
      session.write(text);
      _appendLine(run, text);
    }

    var recorded = false;
    BuildLease? lease;
    Future<void> Function()? allowSleep;
    RunOutcome? outcome;
    try {
      lease = await scheduler.acquire(
        project: project,
        owner: lockOwner,
        limit: () => parallelBuilds,
        oneOnBattery: () => oneBuildOnBattery,
        control: run.control,
        onMessage: note,
      );
      _markRunning(run);
      recorded = true;
      await _recordRunStart(run, project, env);
      allowSleep = _holdAwake();
      outcome = await execute(session, run, lease.project);
      outcome = await lease.collect(outcome, runId: run.id, options: options, log: note);
    } on BuildCancelled {
      note('⏹ Cancelled before it started.');
      outcome = RunOutcome(success: false, cancelled: true, exitCode: -1, duration: Duration.zero);
    } catch (error) {
      note('✗ Unexpected error: $error');
      outcome = RunOutcome(
        success: false,
        cancelled: false,
        exitCode: 1,
        errorHeadline: 'Unexpected error',
        errorSuggestion: error.toString(),
        duration: run.duration,
      );
    } finally {
      await allowSleep?.call();
      // Frees the slot for the next queued run.
      await lease?.release();
    }

    await session.close();
    _finishRun(run, outcome);
    // A run cancelled while queued never started, so it has no history.
    if (!recorded && run.status != RunStatus.cancelled) {
      recorded = true;
      await _recordRunStart(run, project, env);
    }
    if (recorded) {
      await _recordRunFinish(run);
      analysis.markBuildsStale();
      await _notifyRunFinished(run);
      if (activeProject?.id == project.id) await refreshInspection();
    } else {
      _notifyNow();
    }
  }

  /// AUT-1
  Future<void> startApkBuild(BuildOptions options) async {
    final project = activeProject;
    final env = activeEnvironment;
    if (project == null || env == null || isPending(project.id, env.id, RunKind.apk)) return;
    state.settings[SettingKeys.lastBuildOptions(project.id)] = jsonEncode(options.toJson());
    await _launchRun(
      project: project,
      env: env,
      title: 'Build APK · ${env.label}',
      kind: RunKind.apk,
      lockOwner: 'Build APK (${env.label})',
      options: options,
      execute: (session, run, project) => buildService.buildApk(
        project: project,
        env: env,
        options: options,
        log: session,
        onLine: (line) => _appendLine(run, line.text, stream: line.stream),
        control: run.control,
      ),
    );
  }

  /// AUT-2
  Future<void> startAndroidUpload({
    required String trackSelection,
    required BuildOptions options,
  }) async {
    final project = activeProject;
    final env = activeEnvironment;
    if (project == null || env == null || isPending(project.id, env.id, RunKind.androidUpload)) {
      return;
    }
    final tracks = PlayTrack.expand(trackSelection);
    state.settings[SettingKeys.lastBuildOptions(project.id)] = jsonEncode(options.toJson());
    await _launchRun(
      project: project,
      env: env,
      title: 'Build & Upload Android · ${env.label} → ${tracks.join(', ')}',
      kind: RunKind.androidUpload,
      lockOwner: 'Android upload (${env.label})',
      options: options,
      execute: (session, run, project) => buildService.androidBuildAndUpload(
        project: project,
        env: env,
        options: options,
        tracks: tracks,
        log: session,
        onLine: (line) => _appendLine(run, line.text, stream: line.stream),
        control: run.control,
      ),
    );
  }

  /// AUT-3
  Future<void> startIosUpload({required BuildOptions options}) async {
    final project = activeProject;
    final env = activeEnvironment;
    if (project == null || env == null || isPending(project.id, env.id, RunKind.iosUpload)) return;
    state.settings[SettingKeys.lastBuildOptions(project.id)] = jsonEncode(options.toJson());
    await _launchRun(
      project: project,
      env: env,
      title: 'Build & Upload iOS · ${env.label} → TestFlight',
      kind: RunKind.iosUpload,
      lockOwner: 'iOS upload (${env.label})',
      options: options,
      execute: (session, run, project) => buildService.iosBuildAndUpload(
        project: project,
        env: env,
        options: options,
        log: session,
        onLine: (line) => _appendLine(run, line.text, stream: line.stream),
        control: run.control,
      ),
    );
  }

  /// The last platform and recipients used for the active environment. The
  /// first time, recipients come from the project's `.env` when it lists them.
  FirebaseRelease get firebaseDraft {
    final project = activeProject;
    final env = activeEnvironment;
    if (project == null || env == null) return const FirebaseRelease();
    final raw = state.settings[SettingKeys.firebaseRelease(project.id, env.id)];
    if (raw != null) {
      try {
        final decoded = jsonDecode(raw);
        if (decoded is Map) return FirebaseRelease.fromJson(Map<String, dynamic>.from(decoded));
      } catch (_) {}
    }
    final fromEnv = FirebaseConfig.envRecipients(project.path);
    return FirebaseRelease(
      groups: FirebaseRelease.parseList(fromEnv.groups),
      testers: FirebaseRelease.parseList(fromEnv.testers),
    );
  }

  /// Build and send to Firebase App Distribution.
  Future<void> startFirebaseDistribution({
    required FirebaseRelease release,
    required BuildOptions options,
  }) async {
    final project = activeProject;
    final env = activeEnvironment;
    if (project == null ||
        env == null ||
        isPending(project.id, env.id, RunKind.firebaseUpload, variant: release.platform)) {
      return;
    }
    state.settings[SettingKeys.firebaseRelease(project.id, env.id)] = jsonEncode(release.toJson());
    state.settings[SettingKeys.lastBuildOptions(project.id)] = jsonEncode(options.toJson());
    await _launchRun(
      project: project,
      env: env,
      title: 'Firebase distribution · ${env.label} · ${release.platformLabel}',
      kind: RunKind.firebaseUpload,
      lockOwner: 'Firebase distribution (${env.label})',
      options: options,
      variant: release.platform,
      execute: (session, run, project) => buildService.firebaseBuildAndDistribute(
        project: project,
        env: env,
        options: options,
        release: release,
        log: session,
        onLine: (line) => _appendLine(run, line.text, stream: line.stream),
        control: run.control,
      ),
    );
  }

  void cancelRun(ActiveRun run) {
    if (!run.isPending) return;
    if (run.isRunning) {
      _appendLine(run, '⏹ Cancelling — SIGTERM sent (SIGKILL in 5s if still running)');
    }
    run.control?.cancel();
    _notifyNow();
  }

  void selectRun(ActiveRun run) {
    activeRun = run;
    logDrawerOpen = true;
    _notifyNow();
  }

  Future<void> openHistoryRecord(BuildRecord record) async {
    for (final run in runs) {
      if (run.id == record.id) return selectRun(run);
    }
    final envLabel =
        activeProject?.environmentById(record.environmentId)?.label ?? record.environmentId;
    final run = ActiveRun(
      id: record.id,
      title: record.title,
      kind: record.kind,
      status: record.status,
      startedAt: record.startedAtLocal ?? DateTime.now(),
      environmentLabel: envLabel,
      projectId: record.projectId,
    )
      ..finishedAt = record.finishedAtLocal
      ..fromHistory = true
      ..exitCode = record.exitCode
      ..errorHeadline = record.meta['error']
      ..errorSuggestion = record.meta['suggestion'];
    run.artifacts.addAll(record.artifacts);
    final path = record.logPath;
    await _showStoredLog(run, path == null ? null : File(path));
  }

  /// Opens the drawer at once and fills it when the file has been read.
  Future<void> _showStoredLog(ActiveRun run, File? file) async {
    run.logFile = file;
    run.log.loading = file != null;
    selectRun(run);
    if (file == null) return;
    var lines = const <String>[];
    try {
      if (await file.exists()) lines = await LogService.readLogLines(file.path);
    } catch (_) {}
    // Each stored log has its own buffer, so a slow read cannot land in another.
    run.log.load(lines);
  }

  void toggleLogDrawer() {
    logDrawerOpen = !logDrawerOpen;
    _notifyNow();
  }

  /// Opens a standalone log file (e.g. the last log of a scheduled job).
  Future<void> openLogFile(String path, {String title = 'Log', String kind = RunKind.scheduledJob}) async {
    for (final run in runs) {
      if (run.isPending && run.logFile?.path == path) return selectRun(run);
    }
    final run = ActiveRun(
      id: newId(),
      title: title,
      kind: kind,
      status: 'log',
      startedAt: DateTime.now(),
    )
      ..finishedAt = DateTime.now()
      ..fromHistory = true;
    await _showStoredLog(run, File(path));
  }

  /// Closes the drawer and its finished runs; unavailable while any is pending.
  void closeLogDrawer() {
    if (hasPendingRuns) return;
    runs.clear();
    logDrawerOpen = false;
    activeRun = null;
    _notifyNow();
  }

  // ---------------------------------------------------------------- scheduler

  Future<String?> createJob({
    required String environmentId,
    required String scheduleType,
    required Map<String, int> spec,
    required BuildOptions buildOptions,
    bool enabled = true,
  }) async {
    final project = activeProject;
    if (project == null) return 'No active project.';
    final job = ScheduledJob.create(
      projectId: project.id,
      environmentId: environmentId,
      scheduleType: scheduleType,
      spec: spec,
      buildOptions: buildOptions,
    ).copyWith(enabled: enabled);
    state.jobs.add(job);
    await _save();
    return _applyLaunchd(job);
  }

  Future<String?> updateJob(ScheduledJob updated) async {
    final index = state.jobs.indexWhere((j) => j.id == updated.id);
    if (index < 0) return 'Job not found.';
    state.jobs[index] = updated;
    await _save();
    return _applyLaunchd(updated);
  }

  Future<String?> setJobEnabled(ScheduledJob job, bool enabled) =>
      updateJob(job.copyWith(enabled: enabled));

  Future<String?> _applyLaunchd(ScheduledJob job) async {
    try {
      if (job.enabled) {
        await LaunchdService.install(job);
        jobLoaded[job.id] = true;
      } else {
        await LaunchdService.uninstall(job);
        jobLoaded[job.id] = false;
      }
      jobErrors.remove(job.id);
      _notifyNow();
      return null;
    } catch (error) {
      jobErrors[job.id] = error.toString();
      jobLoaded[job.id] = false;
      _notifyNow();
      return error.toString();
    }
  }

  Future<void> deleteJob(ScheduledJob job) async {
    try {
      await LaunchdService.uninstall(job);
    } catch (_) {}
    state.jobs.removeWhere((j) => j.id == job.id);
    jobLoaded.remove(job.id);
    jobErrors.remove(job.id);
    await _save();
    _notifyNow();
  }

  /// Puts back a job removed with [deleteJob].
  Future<String?> restoreJob(ScheduledJob job) async {
    if (state.jobs.any((j) => j.id == job.id)) return null;
    state.jobs.add(job);
    await _save();
    return _applyLaunchd(job);
  }

  Future<void> syncScheduledJobs() async {
    for (final job in List<ScheduledJob>.from(state.jobs)) {
      try {
        if (job.enabled) {
          await LaunchdService.install(job);
          jobLoaded[job.id] = true;
          jobErrors.remove(job.id);
        } else {
          await LaunchdService.uninstall(job);
          jobLoaded[job.id] = false;
        }
      } catch (error) {
        jobErrors[job.id] = error.toString();
        jobLoaded[job.id] = false;
      }
      _notifySoon();
    }
    _notifyNow();
  }

  Future<void> refreshLaunchdStatus() async {
    for (final job in state.jobs) {
      try {
        jobLoaded[job.id] = await LaunchdService.isLoaded(job.launchAgentLabel);
      } catch (_) {}
    }
    _notifyNow();
  }

  Future<void> reconcileOneOffJobs() async {
    var changed = false;
    final now = DateTime.now();
    for (var i = 0; i < state.jobs.length; i++) {
      final job = state.jobs[i];
      if (job.scheduleType != ScheduleType.oneoff || !job.enabled) continue;
      if (job.nextRunAfter(now) == null) {
        final updated = job.copyWith(
          enabled: false,
          lastStatus: job.lastStatus == JobStatus.success ? JobStatus.success : JobStatus.missed,
        );
        state.jobs[i] = updated;
        try {
          await LaunchdService.uninstall(updated);
        } catch (_) {}
        changed = true;
      }
    }
    if (changed) {
      await _save();
      _notifyNow();
    }
  }

  Future<void> runJobNow(ScheduledJob job) async {
    if (isJobPending(job.id)) return;
    ProjectConfig? project;
    for (final candidate in state.projects) {
      if (candidate.id == job.projectId) {
        project = candidate;
        break;
      }
    }
    if (project == null) return;
    final env = project.environmentById(job.environmentId) ??
        (project.environments.isNotEmpty
            ? project.environments.first
            : EnvironmentProfile.defaults().first);
    final run = _prepareRun(
      title: 'Scheduled build · ${env.label}',
      kind: RunKind.scheduledJob,
      project: project,
      env: env,
      jobId: job.id,
    );
    _appendLine(run, '▸ Running ${job.launchAgentLabel} now (${job.describeSchedule()})');
    _notifyNow();
    try {
      final outcome = await JobRunner.run(
        job.id,
        store: store,
        recordId: run.id,
        onLine: (line) => _appendLine(run, line.text, stream: line.stream),
        control: run.control,
        notify: true,
        force: true,
        scheduler: scheduler,
        buildService: buildService,
        keepAwake: keepAwake,
        settings: () => state,
        mutate: (change) async {
          change(state);
          _notifyNow();
          await _save();
        },
        onStarted: (logPath) {
          run.logFile = File(logPath);
          _markRunning(run);
        },
      );
      for (final candidate in state.jobs) {
        if (candidate.id == job.id && candidate.lastLogPath != null) {
          run.logFile = File(candidate.lastLogPath!);
        }
      }
      _finishRun(run, outcome);
      _notifyNow();
      analysis.markBuildsStale();
      if (activeProject?.id == project.id) await refreshInspection();
    } catch (error) {
      _appendLine(run, '✗ Unexpected error: $error');
      _finishRun(run, null);
      run.errorHeadline = 'Unexpected error';
      run.errorSuggestion = error.toString();
      _notifyNow();
    }
  }

  // ------------------------------------------------------------- misc actions

  Future<void> revealPath(String path) async {
    if (Platform.isMacOS) await NativeBridge.revealInFinder(path);
  }

  /// Opens the project, and [file] inside it when given.
  Future<String?> openProjectInIde({String? file}) async {
    final project = activeProject;
    if (project == null) return 'No active project.';
    final command = ideCommand;
    try {
      final resolved = await ShellEnvironment.findExecutable(command) ?? command;
      await Process.start(
        resolved,
        [project.path, ?file],
        mode: ProcessStartMode.detached,
      );
      return null;
    } catch (error) {
      return 'Could not launch "$command" — set a valid IDE command in Settings. ($error)';
    }
  }

  Future<void> runPreflight(ProjectConfig project) async {
    preflightChecks = PreflightService.initialChecks();
    _notifyNow();
    final results = await preflight.runAll(project, onCheck: (check) {
      final index = preflightChecks.indexWhere((c) => c.id == check.id);
      final next = List<PreflightCheck>.from(preflightChecks);
      if (index >= 0) {
        next[index] = check;
      } else {
        next.add(check);
      }
      preflightChecks = next;
      _notifySoon();
    });
    preflightChecks = results;
    _notifyNow();
  }

  // ---------------------------------------------------------------- uninstall

  /// Removes every Flautima artifact from this Mac (LaunchAgents, Keychain
  /// secrets, state, logs, caches and — optionally — the app bundle) and resets
  /// the in-memory state so the app behaves like a fresh install.
  ///
  /// Nothing is written back to `state.json` afterwards: the state folder is
  /// only recreated if the user starts using the app again.
  Future<UninstallReport> uninstallFlautima({
    bool moveAppBundleToTrash = false,
    String? appBundlePath,
    Future<bool> Function(String path)? trash,
    void Function(UninstallStep step)? onStep,
  }) async {
    if (hasPendingRuns) {
      return const UninstallReport([
        UninstallStep(
          title: 'Uninstall',
          ok: false,
          detail: 'A build or upload is still running — cancel it first.',
        ),
      ]);
    }
    final report = await UninstallService.run(
      state: state,
      keychain: credentials.keychain,
      moveAppBundleToTrash: moveAppBundleToTrash,
      appBundlePath: appBundlePath,
      trash: trash,
      onStep: onStep,
    );
    _stopWatching();
    analysis.reset();
    state = AppState();
    inspection = null;
    detection = null;
    runs.clear();
    activeRun = null;
    logDrawerOpen = false;
    _fvmCache.clear();
    _issues.clear();
    preflightChecks = const [];
    jobLoaded.clear();
    jobErrors.clear();
    hasPlayJson = false;
    hasAscKey = false;
    hasFirebaseJson = false;
    keystorePasswordEnvs.clear();
    _notifyNow();
    return report;
  }
}
