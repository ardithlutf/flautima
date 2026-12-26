import 'dart:convert';
import 'dart:io';

import '../core/app_paths.dart';
import '../models/project_config.dart';
import 'git_service.dart';
import 'process_runner.dart';
import 'shell_env.dart';

class PubspecInfo {
  final String name;
  final String versionName;
  final int buildNumber;
  final String rawVersion;
  final String? flutterConstraint;

  const PubspecInfo({
    required this.name,
    required this.versionName,
    required this.buildNumber,
    required this.rawVersion,
    this.flutterConstraint,
  });

  String get displayVersion => buildNumber > 0 ? '$versionName+$buildNumber' : versionName;
}

class FvmInfo {
  final bool fvmInstalled;
  final String? fvmVersion;
  final String? pinnedVersion;
  final bool projectLinked;
  final String? resolvedFlutterVersion;
  final bool drift;

  const FvmInfo({
    required this.fvmInstalled,
    this.fvmVersion,
    this.pinnedVersion,
    this.projectLinked = false,
    this.resolvedFlutterVersion,
    this.drift = false,
  });

  bool get isManaged => pinnedVersion != null;
}

class ProjectInspection {
  final String projectPath;
  final PubspecInfo? pubspec;
  final FvmInfo fvm;
  final GitStatusInfo git;
  final List<GitCommitRow> graph;
  final DateTime inspectedAt;

  const ProjectInspection({
    required this.projectPath,
    required this.pubspec,
    required this.fvm,
    required this.git,
    required this.graph,
    required this.inspectedAt,
  });
}

/// Reads pubspec, FVM and Git metadata straight from the project directory.
class ProjectInspector {
  static const int defaultGraphLimit = 40;

  static Future<bool> isValidFlutterProject(String path) async {
    if (path.trim().isEmpty) return false;
    final pubspec = File(AppPaths.join(path, 'pubspec.yaml'));
    final lib = Directory(AppPaths.join(path, 'lib'));
    return await pubspec.exists() && await lib.exists();
  }

  static String _unquote(String value) {
    var result = value.trim();
    final hashIndex = result.indexOf(' #');
    if (hashIndex >= 0) result = result.substring(0, hashIndex).trim();
    if (result.length >= 2) {
      final first = result[0];
      final last = result[result.length - 1];
      if ((first == '"' && last == '"') || (first == "'" && last == "'")) {
        result = result.substring(1, result.length - 1);
      }
    }
    return result;
  }

  /// Minimal top-level YAML parse for `name`, `version` and
  /// `environment.flutter` (avoids a YAML dependency).
  static PubspecInfo? parsePubspec(String yaml) {
    String? name;
    String? version;
    String? flutterConstraint;
    var inEnvironment = false;

    for (final rawLine in yaml.split('\n')) {
      final line = rawLine.replaceAll('\r', '');
      final trimmed = line.trim();
      if (trimmed.isEmpty || trimmed.startsWith('#')) continue;
      final indented = line.startsWith(' ') || line.startsWith('\t');
      if (!indented) {
        inEnvironment = trimmed == 'environment:';
        final match = RegExp(r'^([A-Za-z_][A-Za-z0-9_]*)\s*:\s*(.*)$').firstMatch(line);
        if (match != null) {
          final key = match.group(1)!;
          final value = _unquote(match.group(2) ?? '');
          if (key == 'name' && name == null && value.isNotEmpty) name = value;
          if (key == 'version' && version == null && value.isNotEmpty) version = value;
        }
      } else if (inEnvironment) {
        final match = RegExp(r'^\s+flutter\s*:\s*(.+)$').firstMatch(line);
        if (match != null) flutterConstraint = _unquote(match.group(1)!);
      }
    }
    if (name == null) return null;

    final rawVersion = version ?? '0.0.0';
    final plus = rawVersion.indexOf('+');
    final versionName = plus >= 0 ? rawVersion.substring(0, plus) : rawVersion;
    final buildNumber = plus >= 0 ? int.tryParse(rawVersion.substring(plus + 1)) ?? 0 : 0;
    return PubspecInfo(
      name: name,
      versionName: versionName,
      buildNumber: buildNumber,
      rawVersion: rawVersion,
      flutterConstraint: flutterConstraint,
    );
  }

  static Future<PubspecInfo?> readPubspec(String projectPath) async {
    try {
      final file = File(AppPaths.join(projectPath, 'pubspec.yaml'));
      if (!await file.exists()) return null;
      return parsePubspec(await file.readAsString());
    } catch (_) {
      return null;
    }
  }

  /// Reads the pinned Flutter version from `.fvmrc` (FVM 3/4) or
  /// `.fvm/fvm_config.json` / `fvm_config.json` (legacy).
  static Future<String?> readPinnedVersion(String projectPath) async {
    final candidates = <String, String Function(Map<String, dynamic>)>{
      '.fvmrc': (json) => json['flutter']?.toString() ?? '',
      '.fvm/fvm_config.json': (json) => json['flutterSdkVersion']?.toString() ?? '',
      'fvm_config.json': (json) => json['flutterSdkVersion']?.toString() ?? '',
    };
    for (final entry in candidates.entries) {
      final file = File(AppPaths.join(projectPath, entry.key));
      try {
        if (!await file.exists()) continue;
        final decoded = jsonDecode(await file.readAsString());
        if (decoded is! Map) continue;
        final version = entry.value(Map<String, dynamic>.from(decoded)).trim();
        if (version.isNotEmpty) return version;
      } catch (_) {
        continue;
      }
    }
    return null;
  }

  static String? parseFlutterVersion(String output) {
    final match = RegExp(r'Flutter\s+(\d+\.\d+\.\d+(?:[-+][\w.]+)?)').firstMatch(output);
    return match?.group(1);
  }

  static Future<FvmInfo> inspectFvm(String projectPath) async {
    final fvmPath = await ShellEnvironment.findExecutable('fvm');
    final pinned = await readPinnedVersion(projectPath);
    final linked = Directory(AppPaths.join(projectPath, '.fvm/flutter_sdk')).existsSync();

    String? fvmVersion;
    if (fvmPath != null) {
      final result = await ProcessRunner.run(
        fvmPath,
        ['--version'],
        workingDirectory: projectPath,
        timeout: const Duration(seconds: 12),
      );
      if (result.success) {
        final match = RegExp(r'(\d+\.\d+\.\d+)').firstMatch('${result.stdout}\n${result.stderr}');
        fvmVersion = match?.group(1) ?? result.output.split('\n').first.trim();
      }
    }

    String? resolved;
    if (fvmPath != null && pinned != null) {
      final result = await ProcessRunner.run(
        fvmPath,
        ['flutter', '--version'],
        workingDirectory: projectPath,
        timeout: const Duration(seconds: 30),
      );
      if (result.success) resolved = parseFlutterVersion(result.stdout);
    }

    final drift = pinned != null && resolved != null && !resolved.startsWith(pinned);
    return FvmInfo(
      fvmInstalled: fvmPath != null,
      fvmVersion: fvmVersion,
      pinnedVersion: pinned,
      projectLinked: linked,
      resolvedFlutterVersion: resolved,
      drift: drift,
    );
  }

  static Future<ProjectInspection> inspect(
    ProjectConfig project, {
    int graphLimit = defaultGraphLimit,
    Future<FvmInfo>? fvm,
  }) async {
    final pubspecFuture = readPubspec(project.path);
    final fvmFuture = fvm ?? inspectFvm(project.path);
    final gitFuture = GitService.inspect(project.path);
    final graphFuture = GitService.graph(project.path, limit: graphLimit);

    final pubspec = await pubspecFuture;
    final fvmInfo = await fvmFuture;
    final git = await gitFuture;
    final graph = await graphFuture;
    return ProjectInspection(
      projectPath: project.path,
      pubspec: pubspec,
      fvm: fvmInfo,
      git: git,
      graph: graph,
      inspectedAt: DateTime.now(),
    );
  }
}
