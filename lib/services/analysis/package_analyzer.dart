import 'dart:convert';
import 'dart:io';
import 'dart:isolate';

import '../../models/analysis/code_structure.dart';
import '../../models/analysis/package_report.dart';
import '../../models/project_config.dart';
import '../command_builder.dart';
import '../process_runner.dart';
import '../shell_env.dart';
import 'mini_yaml.dart';

/// Lists the project's packages from the files pub already wrote, and how the
/// code uses them. Only [outdated] goes online.
class PackageAnalyzer {
  static Future<PackageReport> analyze(CodeStructure code) {
    // Only what is needed crosses to the isolate.
    final imports = <String, List<(String, String)>>{};
    for (final file in code.files.values) {
      for (final name in file.usedPackages) {
        (imports[name] ??= []).add((file.path, file.owner));
      }
    }
    final projectPath = code.projectPath;
    return Isolate.run(() => analyzeSync(projectPath, imports));
  }

  /// [imports] maps a package to the (file, owning package folder) using it.
  static PackageReport analyzeSync(
    String projectPath,
    Map<String, List<(String, String)>> imports,
  ) {
    final notes = <String>[];
    String? read(String relative) {
      try {
        final file = File('$projectPath/$relative');
        return file.existsSync() ? file.readAsStringSync() : null;
      } catch (_) {
        return null;
      }
    }

    final pubspecText = read('pubspec.yaml');
    if (pubspecText == null) {
      throw FileSystemException('pubspec.yaml could not be read', projectPath);
    }
    final pubspec = parseYaml(pubspecText);
    final ownName = pubspec['name']?.toString() ?? '';

    Map<String, dynamic> section(Map<String, dynamic> from, String key) {
      final value = from[key];
      return value is Map<String, dynamic> ? value : const {};
    }

    final direct = section(pubspec, 'dependencies');
    final dev = section(pubspec, 'dev_dependencies');
    final overridden = {...section(pubspec, 'dependency_overrides')};
    final overrideFile = read('pubspec_overrides.yaml');
    if (overrideFile != null) {
      overridden.addAll(section(parseYaml(overrideFile), 'dependency_overrides'));
    }

    final lockText = read('pubspec.lock');
    final locked = lockText == null
        ? const <String, dynamic>{}
        : section(parseYaml(lockText), 'packages');
    if (lockText == null) {
      notes.add('No pubspec.lock: run “flutter pub get” to see versions and transitive packages.');
    }

    final requiredBy = <String, Set<String>>{};
    final graphText = read('.dart_tool/package_graph.json');
    if (graphText == null) {
      notes.add('No .dart_tool/package_graph.json, so “pulled in by” is not shown.');
    } else {
      try {
        for (final package in (jsonDecode(graphText)['packages'] as List).whereType<Map>()) {
          final name = package['name'].toString();
          for (final dependency in (package['dependencies'] as List? ?? const [])) {
            (requiredBy['$dependency'] ??= {}).add(name);
          }
        }
      } catch (_) {
        notes.add('.dart_tool/package_graph.json could not be read.');
      }
    }

    final platforms = _pluginPlatforms(projectPath, read('.dart_tool/package_config.json'), notes);

    final names = <String>{
      ...direct.keys,
      ...dev.keys,
      ...overridden.keys,
      ...locked.keys,
    }..remove(ownName);

    final packages = <PackageInfo>[];
    for (final name in names) {
      final kind = direct.containsKey(name)
          ? PackageKind.direct
          : dev.containsKey(name)
              ? PackageKind.dev
              : overridden.containsKey(name)
                  ? PackageKind.overridden
                  : PackageKind.transitive;
      final declared = overridden[name] ?? direct[name] ?? dev[name];
      final lock = locked[name];
      final entry = lock is Map<String, dynamic> ? lock : const <String, dynamic>{};
      final (source, detail) = _source(entry, declared);
      final uses = imports[name] ?? const [];
      final ownLib = uses.any((use) => use.$2.isEmpty && use.$1.startsWith('lib/'));
      packages.add(PackageInfo(
        name: name,
        kind: kind,
        constraint: _constraint(declared),
        version: entry['version']?.toString(),
        source: source,
        sourceDetail: detail,
        files: [for (final use in uses) use.$1]..sort(),
        requiredBy: (requiredBy[name]?.toList() ?? [])..sort(),
        platforms: platforms[name] ?? const [],
        unusedHint: kind == PackageKind.direct && uses.isEmpty && source != 'SDK',
        devUsedInLib: kind == PackageKind.dev && ownLib,
      ));
    }
    packages.sort((a, b) =>
        a.kind != b.kind ? a.kind.index - b.kind.index : a.name.compareTo(b.name));

    final declaredNames = {...direct.keys, ...dev.keys, ownName};
    final undeclared = <UndeclaredImport>[];
    for (final entry in imports.entries) {
      if (declaredNames.contains(entry.key)) continue;
      // Local packages answer to their own pubspec.
      final files = [for (final use in entry.value) if (use.$2.isEmpty) use.$1]..sort();
      if (files.isNotEmpty) undeclared.add(UndeclaredImport(entry.key, files));
    }
    undeclared.sort((a, b) => a.name.compareTo(b.name));

    final environment = section(pubspec, 'environment');
    return PackageReport(
      projectPath: projectPath,
      packages: packages,
      undeclared: undeclared,
      sdkConstraint: environment['sdk']?.toString(),
      flutterConstraint: environment['flutter']?.toString(),
      notes: notes,
    );
  }

  static String? _constraint(dynamic declared) {
    if (declared == null) return null;
    if (declared is Map) {
      final version = declared['version']?.toString();
      return version == null || version.isEmpty ? null : version;
    }
    final text = declared.toString();
    return text.isEmpty ? 'any' : text;
  }

  /// Where the locked (or, without a lockfile, declared) package comes from.
  static (String, String) _source(Map<String, dynamic> lock, dynamic declared) {
    final description = lock['description'];
    final info = description is Map ? description : const {};
    switch (lock['source']?.toString()) {
      case 'hosted':
        final url = info['url']?.toString() ?? '';
        final host = Uri.tryParse(url)?.host ?? '';
        final public = host.isEmpty || host == 'pub.dev' || host == 'pub.dartlang.org';
        return (public ? 'pub.dev' : host, public ? '' : url);
      case 'git':
        final ref = info['resolved-ref']?.toString() ?? '';
        return (
          'git',
          '${info['url'] ?? ''}${ref.length >= 7 ? ' @ ${ref.substring(0, 7)}' : ''}',
        );
      case 'path':
        return ('path', info['path']?.toString() ?? '');
      case 'sdk':
        return ('SDK', description is String ? description : '');
    }
    if (declared is Map) {
      if (declared.containsKey('sdk')) return ('SDK', declared['sdk'].toString());
      if (declared.containsKey('path')) return ('path', declared['path'].toString());
      if (declared.containsKey('git')) {
        final git = declared['git'];
        return ('git', git is Map ? '${git['url']}' : '$git');
      }
    }
    return ('', '');
  }

  static Map<String, List<String>> _pluginPlatforms(
    String projectPath,
    String? config,
    List<String> notes,
  ) {
    final result = <String, List<String>>{};
    if (config == null) {
      notes.add('No .dart_tool/package_config.json, so plugin platforms are not shown.');
      return result;
    }
    try {
      final base = Uri.directory('$projectPath/.dart_tool');
      for (final package in (jsonDecode(config)['packages'] as List).whereType<Map>()) {
        final root = base.resolve('${package['rootUri']}/').toFilePath();
        final pubspec = File('${root}pubspec.yaml');
        if (!pubspec.existsSync()) continue;
        final text = pubspec.readAsStringSync();
        if (!text.contains('plugin:')) continue;
        final flutter = parseYaml(text)['flutter'];
        final plugin = flutter is Map ? flutter['plugin'] : null;
        if (plugin is! Map) continue;
        final declared = plugin['platforms'];
        final platforms = declared is Map
            ? declared.keys.map((k) => '$k').toList()
            // The pre-1.12 format only knew these two.
            : [
                if (plugin.containsKey('androidPackage')) 'android',
                if (plugin.containsKey('pluginClass')) 'ios',
              ];
        if (platforms.isNotEmpty) result['${package['name']}'] = platforms;
      }
    } catch (_) {
      notes.add('.dart_tool/package_config.json could not be read.');
    }
    return result;
  }

  /// Parses `pub outdated --json`, which may follow other tool output.
  static Map<String, OutdatedInfo> parseOutdated(String output) {
    final start = output.indexOf(RegExp(r'^\{', multiLine: true));
    final end = output.lastIndexOf('}');
    if (start < 0 || end < start) throw const FormatException('No JSON in the output');
    final decoded = jsonDecode(output.substring(start, end + 1));
    final packages = decoded is Map ? decoded['packages'] : null;
    if (packages is! List) throw const FormatException('No package list in the output');

    String? version(dynamic value) => value is Map ? value['version']?.toString() : null;
    return {
      for (final package in packages.whereType<Map>())
        '${package['package']}': OutdatedInfo(
          current: version(package['current']),
          upgradable: version(package['upgradable']),
          resolvable: version(package['resolvable']),
          latest: version(package['latest']),
          discontinued: package['isDiscontinued'] == true,
          retracted: package['isCurrentRetracted'] == true,
          advisory: package['isCurrentAffectedByAdvisory'] == true,
        ),
    };
  }

  /// Asks pub.dev, which receives the names of the project's hosted packages.
  static Future<Map<String, OutdatedInfo>> outdated(ProjectConfig project) async {
    final fvm = await ShellEnvironment.findExecutable('fvm') != null;
    final spec = CommandBuilder.pubOutdated(project: project, fvmAvailable: fvm);
    final result = await ProcessRunner.run(
      spec.executable,
      spec.arguments,
      workingDirectory: spec.workingDirectory,
      timeout: const Duration(minutes: 3),
    );
    if (!result.success) {
      final reason = result.timedOut ? 'It took longer than 3 minutes.' : result.output;
      throw ProcessException(spec.executable, spec.arguments, reason, result.exitCode);
    }
    return parseOutdated(result.stdout);
  }
}
