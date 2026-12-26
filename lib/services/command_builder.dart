import 'dart:io';

import '../core/app_paths.dart';
import '../models/build_options.dart';
import '../models/environment_profile.dart';
import '../models/project_config.dart';

String shellQuote(String value) {
  if (value.isEmpty) return "''";
  if (RegExp(r'^[A-Za-z0-9_@%+=:,./-]+$').hasMatch(value)) return value;
  return "'${value.replaceAll("'", "'\\''")}'";
}

/// An executable + arguments ready to be spawned.
class CommandSpec {
  final String executable;
  final List<String> arguments;
  final String? workingDirectory;

  const CommandSpec({required this.executable, required this.arguments, this.workingDirectory});

  String get display => [executable, ...arguments.map(shellQuote)].join(' ');
}

/// Locates build artifacts produced during a run.
class Artifacts {
  static Future<List<String>> apk(String projectPath, {required DateTime since}) =>
      _scan(AppPaths.join(projectPath, 'build/app/outputs/flutter-apk'), '.apk', since);

  static Future<String?> bundle(String projectPath, {required DateTime since}) async {
    final files = await _scan(AppPaths.join(projectPath, 'build/app/outputs/bundle'), '.aab', since);
    return files.isEmpty ? null : files.first;
  }

  static Future<List<String>> ipa(String projectPath, {required DateTime since}) =>
      _scan(AppPaths.join(projectPath, 'build/ios/ipa'), '.ipa', since);

  /// Every build left in the project, whenever it was made.
  static Future<List<String>> all(String projectPath) async {
    final since = DateTime.fromMillisecondsSinceEpoch(0);
    var apks = await apk(projectPath, since: since);
    // Gradle run directly writes only here; a Flutter build writes both.
    if (apks.isEmpty) {
      apks = await _scan(AppPaths.join(projectPath, 'build/app/outputs/apk'), '.apk', since);
    }
    return [
      ...apks,
      ...await _scan(AppPaths.join(projectPath, 'build/app/outputs/bundle'), '.aab', since),
      ...await ipa(projectPath, since: since),
    ];
  }

  static Future<List<String>> _scan(String dirPath, String suffix, DateTime since) async {
    final dir = Directory(dirPath);
    if (!await dir.exists()) return [];
    final threshold = since.subtract(const Duration(seconds: 5));
    final results = <String>[];
    await for (final entity in dir.list(recursive: true, followLinks: false)) {
      if (entity is! File || !entity.path.endsWith(suffix)) continue;
      try {
        final stat = await entity.stat();
        if (stat.modified.isAfter(threshold)) results.add(entity.path);
      } catch (_) {}
    }
    results.sort();
    return results;
  }
}

class CommandBuilder {
  /// FVM is used when it is installed and the project pins a version.
  static bool useFvmFor(ProjectConfig project, {required bool fvmAvailable}) =>
      fvmAvailable && project.pinnedFlutterVersion != null;

  static CommandSpec _flutter({
    required bool useFvm,
    required List<String> flutterArgs,
    required String projectPath,
  }) {
    if (useFvm) {
      return CommandSpec(
        executable: 'fvm',
        arguments: ['flutter', ...flutterArgs],
        workingDirectory: projectPath,
      );
    }
    return CommandSpec(executable: 'flutter', arguments: flutterArgs, workingDirectory: projectPath);
  }

  /// `pub outdated` with every package listed, for the Analyze page.
  static CommandSpec pubOutdated({required ProjectConfig project, required bool fvmAvailable}) =>
      _flutter(
        useFvm: useFvmFor(project, fvmAvailable: fvmAvailable),
        flutterArgs: const ['pub', 'outdated', '--json', '--show-all'],
        projectPath: project.path,
      );

  static List<String> _sharedFlags(EnvironmentProfile env, BuildOptions options) {
    final flags = <String>[];
    if (env.flavor.trim().isNotEmpty) flags.add('--flavor=${env.flavor.trim()}');
    if (env.target.trim().isNotEmpty) flags.add('--target=${env.target.trim()}');
    if (env.dartDefineFile.trim().isNotEmpty) {
      flags.add('--dart-define-from-file=${env.dartDefineFile.trim()}');
    }
    // Per-build overrides win over the environment's own values.
    final defines = {...env.dartDefines, ...options.dartDefineOverrides};
    defines.forEach((key, value) {
      final trimmedKey = key.trim();
      if (trimmedKey.isNotEmpty) flags.add('--dart-define=$trimmedKey=$value');
    });
    return flags;
  }

  static List<String> _obfuscationFlags(BuildOptions options) {
    if (!options.obfuscate) return const [];
    final path = options.splitDebugInfoPath.trim().isEmpty
        ? 'build/symbols'
        : options.splitDebugInfoPath.trim();
    return ['--obfuscate', '--split-debug-info=$path'];
  }

  static List<String> _modeFlag(BuildOptions options) {
    final mode = BuildOptions.modes.contains(options.mode) ? options.mode : 'release';
    return ['--$mode'];
  }

  static CommandSpec apkBuild({
    required ProjectConfig project,
    required EnvironmentProfile env,
    required BuildOptions options,
    required bool useFvm,
  }) {
    final args = <String>[
      'build',
      'apk',
      ..._modeFlag(options),
      ..._sharedFlags(env, options),
      if (options.splitPerAbi) '--split-per-abi',
      ..._obfuscationFlags(options),
    ];
    return _flutter(useFvm: useFvm, flutterArgs: args, projectPath: project.path);
  }

  static CommandSpec appBundleBuild({
    required ProjectConfig project,
    required EnvironmentProfile env,
    required BuildOptions options,
    required bool useFvm,
  }) {
    final args = <String>[
      'build',
      'appbundle',
      '--release',
      ..._sharedFlags(env, options),
      ..._obfuscationFlags(options),
    ];
    return _flutter(useFvm: useFvm, flutterArgs: args, projectPath: project.path);
  }

  static CommandSpec ipaBuild({
    required ProjectConfig project,
    required EnvironmentProfile env,
    required BuildOptions options,
    required bool useFvm,
    String exportMethod = 'app-store',
  }) {
    final args = <String>[
      'build',
      'ipa',
      '--release',
      '--export-method=$exportMethod',
      ..._sharedFlags(env, options),
      ..._obfuscationFlags(options),
    ];
    return _flutter(useFvm: useFvm, flutterArgs: args, projectPath: project.path);
  }

  /// `firebase appdistribution:distribute` for an APK, AAB or IPA.
  static CommandSpec firebaseDistribute({
    required ProjectConfig project,
    required String artifactPath,
    required String appId,
    List<String> groups = const [],
    List<String> testers = const [],
    String? releaseNotesPath,
  }) {
    return CommandSpec(
      executable: 'firebase',
      arguments: [
        'appdistribution:distribute',
        artifactPath,
        '--app',
        appId,
        if (groups.isNotEmpty) ...['--groups', groups.join(',')],
        if (testers.isNotEmpty) ...['--testers', testers.join(',')],
        if (releaseNotesPath != null) ...['--release-notes-file', releaseNotesPath],
        '--non-interactive',
      ],
      workingDirectory: project.path,
    );
  }

  static CommandSpec versionCheck({required ProjectConfig project, required bool useFvm}) =>
      _flutter(useFvm: useFvm, flutterArgs: ['--version'], projectPath: project.path);

  static CommandSpec fvmInstall({bool preferBrew = true}) {
    if (preferBrew) return const CommandSpec(executable: 'brew', arguments: ['install', 'fvm']);
    return const CommandSpec(executable: 'dart', arguments: ['pub', 'global', 'activate', 'fvm']);
  }

  static CommandSpec fvmInstallSdk({required String projectPath, required String version}) =>
      CommandSpec(executable: 'fvm', arguments: ['install', version], workingDirectory: projectPath);

  static CommandSpec fvmUse({required String projectPath, required String version}) =>
      CommandSpec(executable: 'fvm', arguments: ['use', version], workingDirectory: projectPath);

  static bool usesBundler(String projectPath) => File(AppPaths.join(projectPath, 'Gemfile')).existsSync();

  /// One `fastlane supply` invocation per track, all reusing [artifactPath].
  static List<CommandSpec> androidUpload({
    required ProjectConfig project,
    required EnvironmentProfile env,
    required String artifactPath,
    required List<String> tracks,
    required String jsonKeyPath,
    required bool bundleExec,
  }) {
    final commands = <CommandSpec>[];
    for (final track in tracks) {
      final args = <String>[
        if (bundleExec) ...['exec', 'fastlane', 'supply'] else 'supply',
        '--aab',
        artifactPath,
        '--track',
        track,
        '--package_name',
        env.androidPackageName.trim(),
        '--json_key',
        jsonKeyPath,
        '--skip_upload_metadata',
        '--skip_upload_images',
        '--skip_upload_screenshots',
      ];
      commands.add(CommandSpec(
        executable: bundleExec ? 'bundle' : 'fastlane',
        arguments: args,
        workingDirectory: project.path,
      ));
    }
    return commands;
  }

  static CommandSpec iosPilotUpload({
    required ProjectConfig project,
    required String ipaPath,
    required String apiKeyJsonPath,
    required bool bundleExec,
  }) {
    final args = <String>[
      if (bundleExec) ...['exec', 'fastlane', 'pilot'] else 'pilot',
      'upload',
      '-i',
      ipaPath,
      '--api_key_path',
      apiKeyJsonPath,
      '--skip_waiting_for_build_processing',
      'true',
    ];
    return CommandSpec(
      executable: bundleExec ? 'bundle' : 'fastlane',
      arguments: args,
      workingDirectory: project.path,
    );
  }

  /// Fallback upload path when fastlane is unavailable.
  static CommandSpec altoolUpload({
    required String ipaPath,
    required String keyId,
    required String issuerId,
    required String workingDirectory,
  }) {
    return CommandSpec(
      executable: 'xcrun',
      arguments: [
        'altool',
        '--upload-app',
        '-f',
        ipaPath,
        '-t',
        'ios',
        '--apiKey',
        keyId,
        '--apiIssuer',
        issuerId,
      ],
      workingDirectory: workingDirectory,
    );
  }
}
