import 'build_record.dart';
import 'models.dart';
import 'project_config.dart';
import 'scheduled_job.dart';

/// Well-known keys for [AppState.settings].
class SettingKeys {
  static const String ideCommand = 'ideCommand';
  static const String keepAwakeDuringJobs = 'keepAwakeDuringJobs';
  static const String gitGraphLimit = 'gitGraphLimit';
  static const String maxParallelBuilds = 'maxParallelBuilds';
  static const String oneBuildOnBattery = 'oneBuildOnBattery';
  static const String logPanelHeight = 'logPanelHeight';

  static String lastBuildOptions(String projectId) => 'lastBuildOptions.$projectId';

  /// Where the dashboard last sent a build of this project.
  static String destination(String projectId) => 'destination.$projectId';
  static String firebaseRelease(String projectId, String envId) =>
      'firebaseRelease.$projectId.$envId';
}

/// Root persisted document stored in
/// `~/Library/Application Support/Flautima/state.json`.
class AppState {
  static const int schemaVersion = 1;

  bool tutorialSeen;
  bool onboardingComplete;
  String onboardingStep;
  List<ProjectConfig> projects;
  String? activeProjectId;

  /// projectId -> environmentId selected in the dashboard.
  Map<String, String> selectedEnvironment;
  List<ScheduledJob> jobs;
  List<BuildRecord> history;
  Map<String, String> settings;

  AppState({
    this.tutorialSeen = false,
    this.onboardingComplete = false,
    this.onboardingStep = OnboardingStep.intro,
    List<ProjectConfig>? projects,
    this.activeProjectId,
    Map<String, String>? selectedEnvironment,
    List<ScheduledJob>? jobs,
    List<BuildRecord>? history,
    Map<String, String>? settings,
  })  : projects = projects ?? <ProjectConfig>[],
        selectedEnvironment = selectedEnvironment ?? <String, String>{},
        jobs = jobs ?? <ScheduledJob>[],
        history = history ?? <BuildRecord>[],
        settings = settings ?? <String, String>{};

  factory AppState.fromJson(Map<String, dynamic> json) {
    final projects = (json['projects'] as List?)
            ?.whereType<Map>()
            .map((e) => ProjectConfig.fromJson(Map<String, dynamic>.from(e)))
            .toList() ??
        <ProjectConfig>[];
    final jobs = (json['scheduledJobs'] as List?)
            ?.whereType<Map>()
            .map((e) => ScheduledJob.fromJson(Map<String, dynamic>.from(e)))
            .toList() ??
        <ScheduledJob>[];
    final history = (json['history'] as List?)
            ?.whereType<Map>()
            .map((e) => BuildRecord.fromJson(Map<String, dynamic>.from(e)))
            .toList() ??
        <BuildRecord>[];
    return AppState(
      tutorialSeen: json['tutorialSeen'] == true,
      onboardingComplete: json['onboardingComplete'] == true,
      onboardingStep: OnboardingStep.current(
        asString(json['onboardingStep'], fallback: OnboardingStep.intro),
      ),
      projects: projects,
      activeProjectId: json['activeProjectId'] as String?,
      selectedEnvironment: stringMap(json['selectedEnvironment']),
      jobs: jobs,
      history: history,
      settings: stringMap(json['settings']),
    );
  }

  Map<String, dynamic> toJson() => {
        'schemaVersion': schemaVersion,
        'tutorialSeen': tutorialSeen,
        'onboardingComplete': onboardingComplete,
        'onboardingStep': onboardingStep,
        'projects': projects.map((p) => p.toJson()).toList(),
        'activeProjectId': activeProjectId,
        'selectedEnvironment': selectedEnvironment,
        'scheduledJobs': jobs.map((j) => j.toJson()).toList(),
        'history': history.map((h) => h.toJson()).toList(),
        'settings': settings,
      };

  ProjectConfig? get activeProject {
    for (final project in projects) {
      if (project.id == activeProjectId) return project;
    }
    return projects.isEmpty ? null : projects.first;
  }

  void selectProject(String id) {
    if (projects.any((p) => p.id == id)) activeProjectId = id;
  }

  /// Active environment for [projectId] (falls back to the first env).
  String environmentIdFor(String projectId) {
    ProjectConfig? project;
    for (final candidate in projects) {
      if (candidate.id == projectId) {
        project = candidate;
        break;
      }
    }
    if (project == null || project.environments.isEmpty) return 'development';
    final selected = selectedEnvironment[projectId];
    if (selected != null && project.environmentById(selected) != null) return selected;
    return project.environments.first.id;
  }

  List<ScheduledJob> jobsFor(String projectId) =>
      jobs.where((j) => j.projectId == projectId).toList();

  List<BuildRecord> historyFor(String projectId) =>
      history.where((r) => r.projectId == projectId).toList()
        ..sort((a, b) => (b.startedAt).compareTo(a.startedAt));

  bool settingBool(String key, {bool fallback = false}) {
    final raw = settings[key];
    if (raw == null) return fallback;
    return raw == 'true' || raw == '1';
  }

  int settingInt(String key, {int fallback = 0}) {
    final raw = settings[key];
    if (raw == null) return fallback;
    return int.tryParse(raw) ?? fallback;
  }
}
