import 'dart:io';

import '../core/app_paths.dart';

/// One value that a version change rewrites.
class VersionEdit {
  /// Project-relative file.
  final String file;

  /// `version` in the pubspec, or the constant's name in an app config.
  final String name;
  final String from;
  final String to;

  const VersionEdit({required this.file, required this.name, required this.from, required this.to});
}

/// The edits and resulting file contents; nothing is written until [VersionService.write].
class VersionPlan {
  final List<VersionEdit> edits;
  final Map<String, String> contents;

  const VersionPlan(this.edits, this.contents);
}

/// Changes the app version in `pubspec.yaml` and in the version constants of
/// `app_config.dart`. This is the only place Flautima writes to a project.
class VersionService {
  static const Set<String> _configFiles = {'app_config.dart', 'app_configs.dart', 'appconfig.dart'};

  /// Names that can only mean this app's version. Others, such as
  /// `minAppVersion`, are never touched.
  static const Set<String> _versionNames = {'appVersion', 'latestAppVersion', 'currentAppVersion'};
  static const Set<String> _buildNames = {
    'appBuild',
    'latestAppBuild',
    'currentAppBuild',
    'appBuildNumber',
    'latestAppBuildNumber',
    'currentAppBuildNumber',
  };

  /// Too generic to trust unless they still hold the pubspec's current value.
  static const Set<String> _genericVersionNames = {'version', 'versionName'};
  static const Set<String> _genericBuildNames = {'buildNumber', 'versionCode'};

  static final RegExp _pubspecVersion = RegExp(
    r'''^(version[ \t]*:[ \t]*["']?)([^"'#\s]+)''',
    multiLine: true,
  );

  static final RegExp _constant = RegExp(
    r'''^([ \t]*(?=(?:static|const|final|var|String|int)\b)(?:static[ \t]+)?(?:(?:const|final|var)[ \t]+)?(?:(?:String|int)\??[ \t]+)?([A-Za-z_]\w*)[ \t]*=[ \t]*(["']?))(\d+(?:\.\d+\.\d+(?:-[\w.\-]+)?(?:\+\d+)?)?)\3[ \t]*;''',
    multiLine: true,
  );

  static String? validate(String versionName, String buildNumber) {
    if (!RegExp(r'^\d+\.\d+\.\d+(-[0-9A-Za-z.\-]+)?$').hasMatch(versionName)) {
      return 'Version must look like 1.4.0.';
    }
    final build = int.tryParse(buildNumber);
    // 2100000000 is the largest versionCode Google Play accepts.
    if (build == null || build < 1 || build > 2100000000 || '$build' != buildNumber) {
      return 'Build number must be a whole number from 1.';
    }
    return null;
  }

  static VersionPlan plan(String projectPath, String versionName, int buildNumber) {
    final edits = <VersionEdit>[];
    final contents = <String, String>{};

    final pubspec = File(AppPaths.join(projectPath, 'pubspec.yaml')).readAsStringSync();
    final next = '$versionName+$buildNumber';
    final match = _pubspecVersion.firstMatch(pubspec);
    final current = match?.group(2) ?? '';
    if (current != next) {
      edits.add(VersionEdit(file: 'pubspec.yaml', name: 'version', from: current, to: next));
      contents['pubspec.yaml'] = match != null
          ? pubspec.replaceRange(match.start, match.end, '${match.group(1)}$next')
          : pubspec.replaceFirstMapped(
              RegExp(r'^name[ \t]*:.*$', multiLine: true),
              (m) => '${m.group(0)}\nversion: $next',
            );
    }

    final plus = current.indexOf('+');
    final oldName = plus < 0 ? current : current.substring(0, plus);
    final oldBuild = plus < 0 ? '' : current.substring(plus + 1);

    for (final file in _appConfigs(projectPath)) {
      final relative = file.path.substring(projectPath.length).replaceFirst(RegExp(r'^/+'), '');
      final source = file.readAsStringSync();
      final updated = source.replaceAllMapped(_constant, (m) {
        final name = m.group(2)!;
        final value = m.group(4)!;
        final String replacement;
        if (value.contains('+')) {
          final known = _versionNames.contains(name) ||
              (_genericVersionNames.contains(name) && value == current);
          if (!known) return m.group(0)!;
          replacement = next;
        } else if (value.contains('.')) {
          final known = _versionNames.contains(name) ||
              (_genericVersionNames.contains(name) && value == oldName);
          if (!known) return m.group(0)!;
          replacement = versionName;
        } else {
          final known = _buildNames.contains(name) ||
              (_genericBuildNames.contains(name) && value == oldBuild);
          if (!known) return m.group(0)!;
          replacement = '$buildNumber';
        }
        if (replacement == value) return m.group(0)!;
        edits.add(VersionEdit(file: relative, name: name, from: value, to: replacement));
        return '${m.group(1)}$replacement${m.group(3)};';
      });
      if (updated != source) contents[relative] = updated;
    }
    return VersionPlan(edits, contents);
  }

  static void write(String projectPath, VersionPlan plan) {
    plan.contents.forEach((relative, content) {
      File(AppPaths.join(projectPath, relative)).writeAsStringSync(content, flush: true);
    });
  }

  static List<File> _appConfigs(String projectPath) {
    final lib = Directory(AppPaths.join(projectPath, 'lib'));
    if (!lib.existsSync()) return const [];
    return lib
        .listSync(recursive: true, followLinks: false)
        .whereType<File>()
        .where((file) => _configFiles.contains(file.path.split('/').last))
        .toList()
      ..sort((a, b) => a.path.compareTo(b.path));
  }
}
