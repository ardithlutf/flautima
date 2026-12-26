import 'dart:io';

import 'package:flutter/foundation.dart';

import '../models/analysis/app_report.dart';
import '../models/analysis/code_structure.dart';
import '../models/analysis/package_report.dart';
import '../models/build_record.dart';
import '../models/project_config.dart';
import '../services/analysis/app_analyzer.dart';
import '../services/analysis/code_analyzer.dart';
import '../services/analysis/package_analyzer.dart';
import '../services/command_builder.dart';

enum AnalyzeTab { structure, packages, builds }

/// One thing being loaded. Old [data] stays visible while it is read again.
class Loadable<T> {
  T? data;
  String? error;
  bool loading = false;

  /// The files behind [data] changed since it was read.
  bool stale = false;

  int _request = 0;

  /// Whether showing it should start a load.
  bool get needsLoad => !loading && (stale || (data == null && error == null));

  void _clear() {
    _request++;
    data = null;
    error = null;
    loading = false;
    stale = false;
  }
}

/// A build on disk that can be analyzed.
class BuildFile {
  const BuildFile({required this.path, required this.size, required this.modified});

  final String path;
  final int size;
  final DateTime modified;

  String get name => path.substring(path.lastIndexOf('/') + 1);
}

/// State behind the Analyze page. Separate from the app controller so an
/// analysis never redraws the rest of the app.
class AnalysisController extends ChangeNotifier {
  AnalysisController({
    Future<CodeStructure> Function(String path, Iterable<String> targets)? analyzeCode,
    Future<PackageReport> Function(CodeStructure code)? analyzePackages,
    Future<Map<String, OutdatedInfo>> Function(ProjectConfig project)? checkOutdated,
    Future<AppReport> Function(String path)? analyzeApp,
    Future<List<BuildFile>> Function(ProjectConfig project, List<BuildRecord> history)? findBuilds,
  })  : _analyzeCode = analyzeCode ??
            ((path, targets) => CodeAnalyzer.analyze(path, targets: targets)),
        _analyzePackages = analyzePackages ?? PackageAnalyzer.analyze,
        _checkOutdated = checkOutdated ?? PackageAnalyzer.outdated,
        _analyzeApp = analyzeApp ?? AppAnalyzer.analyze,
        _findBuilds = findBuilds ?? findBuildFiles;

  final Future<CodeStructure> Function(String, Iterable<String>) _analyzeCode;
  final Future<PackageReport> Function(CodeStructure) _analyzePackages;
  final Future<Map<String, OutdatedInfo>> Function(ProjectConfig) _checkOutdated;
  final Future<AppReport> Function(String) _analyzeApp;
  final Future<List<BuildFile>> Function(ProjectConfig, List<BuildRecord>) _findBuilds;

  AnalyzeTab tab = AnalyzeTab.structure;

  final Loadable<CodeStructure> structure = Loadable();
  final Loadable<PackageReport> packages = Loadable();
  final Loadable<List<BuildFile>> builds = Loadable();
  final Loadable<AppReport> report = Loadable();

  /// The build shown, whether or not its report is ready.
  String? selectedBuild;

  /// Set while pub.dev is asked, and what came of it.
  bool checkingUpdates = false;
  String? updatesError;
  Map<String, OutdatedInfo>? _outdated;
  DateTime? updatesCheckedAt;

  String? _projectId;
  int _generation = 0;
  bool _disposed = false;

  /// Reports of builds already analyzed, keyed by path, size and time.
  final Map<String, AppReport> _reports = {};
  static const int _keptReports = 8;

  @override
  void dispose() {
    _disposed = true;
    super.dispose();
  }

  void _notify() {
    if (!_disposed) notifyListeners();
  }

  /// Forgets everything; results still on their way are dropped.
  void reset() {
    _generation++;
    _projectId = null;
    structure._clear();
    packages._clear();
    builds._clear();
    report._clear();
    selectedBuild = null;
    checkingUpdates = false;
    updatesError = null;
    updatesCheckedAt = null;
    _outdated = null;
    _reports.clear();
    _notify();
  }

  /// Whether what is held was read from [project]. The active project can also
  /// change without a [reset], such as when one is added.
  bool isFor(ProjectConfig project) => _projectId == project.id;

  void _use(ProjectConfig project) {
    if (_projectId == project.id) return;
    reset();
    _projectId = project.id;
  }

  void selectTab(AnalyzeTab value) {
    tab = value;
    _notify();
  }

  /// Source files changed: read them again when next shown.
  void markSourcesStale() {
    if (structure.data == null && structure.error == null && !structure.loading) return;
    structure.stale = true;
    packages.stale = true;
    _notify();
  }

  void markBuildsStale() {
    if (builds.data == null && !builds.loading) return;
    builds.stale = true;
    _notify();
  }

  Future<void> _load<T>(Loadable<T> into, Future<T> Function() read) async {
    final request = ++into._request;
    into
      ..loading = true
      ..stale = false
      ..error = null;
    _notify();
    T? data;
    String? error;
    try {
      data = await read();
    } catch (caught) {
      error = describeError(caught);
    }
    // A reset or a newer request has taken over.
    if (request != into._request) return;
    into
      ..loading = false
      ..error = error
      ..data = data ?? (error == null ? into.data : null);
    _notify();
  }

  static String describeError(Object error) => switch (error) {
        FileSystemException(:final message, :final path) =>
          path == null || path.isEmpty ? message : '$message: $path',
        FormatException(:final message) => message,
        ProcessException(:final message) => message,
        _ => '$error',
      };

  Iterable<String> _targets(ProjectConfig project) => project.environments.map((e) => e.target);

  Future<void> loadStructure(ProjectConfig project, {bool force = false}) async {
    _use(project);
    if (!force && !structure.needsLoad) return;
    await _load(structure, () => _analyzeCode(project.path, _targets(project)));
  }

  Future<void> loadPackages(ProjectConfig project, {bool force = false}) async {
    _use(project);
    if (!force && !packages.needsLoad) return;
    final generation = _generation;
    await _load(packages, () async {
      // The imports come from the structure scan, which is shared.
      if (force || structure.needsLoad) {
        await loadStructure(project, force: true);
      }
      while (structure.loading && generation == _generation) {
        await Future<void>.delayed(const Duration(milliseconds: 30));
      }
      final code = structure.data;
      if (code == null) throw FormatException(structure.error ?? 'The code could not be read');
      final found = await _analyzePackages(code);
      // Keep what pub.dev said until it is asked again.
      final outdated = _outdated;
      return outdated == null ? found : found.withOutdated(outdated);
    });
  }

  Future<void> checkUpdates(ProjectConfig project) async {
    _use(project);
    if (checkingUpdates) return;
    final generation = _generation;
    checkingUpdates = true;
    updatesError = null;
    _notify();
    try {
      final outdated = await _checkOutdated(project);
      if (generation != _generation) return;
      _outdated = outdated;
      updatesCheckedAt = DateTime.now();
      final current = packages.data;
      if (current != null) packages.data = current.withOutdated(outdated);
    } catch (error) {
      if (generation != _generation) return;
      updatesError = describeError(error);
    }
    checkingUpdates = false;
    _notify();
  }

  /// Lists the project's builds and keeps the report on screen current.
  Future<void> loadBuilds(
    ProjectConfig project,
    List<BuildRecord> history, {
    bool force = false,
  }) async {
    _use(project);
    if (builds.loading) return;
    if (force) _reports.clear();
    await _load(builds, () => _findBuilds(project, history));
    final found = builds.data;
    if (found == null) return;
    final current = found.where((b) => b.path == selectedBuild).firstOrNull;
    final next = current ?? found.firstOrNull;
    if (next == null) {
      selectedBuild = null;
      report._clear();
      _notify();
    } else {
      await analyzeBuild(next);
    }
  }

  Future<void> analyzeBuild(BuildFile build) async {
    final key = '${build.path}|${build.size}|${build.modified.microsecondsSinceEpoch}';
    if (selectedBuild != build.path) report._clear();
    selectedBuild = build.path;
    final cached = _reports[key];
    if (cached != null) {
      report
        .._clear()
        ..data = cached;
      _notify();
      return;
    }
    await _load(report, () async {
      final result = await _analyzeApp(build.path);
      _reports[key] = result;
      while (_reports.length > _keptReports) {
        _reports.remove(_reports.keys.first);
      }
      return result;
    });
  }

  /// Builds in the project's folders plus those Flautima recorded, newest first.
  static Future<List<BuildFile>> findBuildFiles(
    ProjectConfig project,
    List<BuildRecord> history,
  ) async {
    if (!await Directory(project.path).exists()) {
      throw FileSystemException('The project folder was not found', project.path);
    }
    final paths = <String>{
      ...await Artifacts.all(project.path),
      for (final record in history)
        for (final artifact in record.artifacts)
          if (AppAnalyzer.kindOf(artifact) != null) artifact,
    };
    final files = <BuildFile>[];
    for (final path in paths) {
      final stat = await FileStat.stat(path);
      if (stat.type != FileSystemEntityType.file) continue;
      files.add(BuildFile(path: path, size: stat.size, modified: stat.modified));
    }
    files.sort((a, b) => b.modified.compareTo(a.modified));
    return files;
  }
}
