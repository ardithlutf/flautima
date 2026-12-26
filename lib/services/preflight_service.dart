import 'dart:io';

import '../core/app_paths.dart';
import '../models/environment_profile.dart';
import '../models/firebase_release.dart';
import '../models/preflight.dart';
import '../models/project_config.dart';
import 'asc_verifier.dart';
import 'command_builder.dart';
import 'credential_service.dart';
import 'firebase_config.dart';
import 'git_service.dart';
import 'project_inspector.dart';
import 'process_runner.dart';
import 'shell_env.dart';

/// Runs the non-destructive onboarding checklist (ONB-6) and the pre-upload
/// validation used by the dashboard quick actions.
class PreflightService {
  PreflightService({CredentialService? credentials})
      : credentials = credentials ?? CredentialService();

  final CredentialService credentials;

  static List<PreflightCheck> initialChecks() => const [
        PreflightCheck(id: 'flutter', title: 'Flutter toolchain'),
        PreflightCheck(id: 'git', title: 'Git remote access'),
        PreflightCheck(id: 'android', title: 'Android SDK & Java'),
        PreflightCheck(id: 'xcode', title: 'Xcode command line tools'),
        PreflightCheck(id: 'play', title: 'Google Play credentials'),
        PreflightCheck(id: 'asc', title: 'App Store Connect credentials'),
      ];

  Future<List<PreflightCheck>> runAll(
    ProjectConfig project, {
    void Function(PreflightCheck check)? onCheck,
  }) async {
    Future<PreflightCheck> track(String id, String title, Future<PreflightCheck> Function() run) async {
      onCheck?.call(PreflightCheck(id: id, title: title, status: PreflightStatus.running));
      final result = await run();
      onCheck?.call(result);
      return result;
    }

    return [
      await track('flutter', 'Flutter toolchain', () => checkFlutter(project)),
      await track('git', 'Git remote access', () => checkGitRemote(project)),
      await track('android', 'Android SDK & Java', () => checkAndroidSdk()),
      await track('xcode', 'Xcode command line tools', () => checkXcode()),
      await track('play', 'Google Play credentials', () => checkPlayCredentials(project.id)),
      await track('asc', 'App Store Connect credentials', () => checkAscCredentials(project.id)),
    ];
  }

  Future<PreflightCheck> checkFlutter(ProjectConfig project) async {
    final fvmPath = await ShellEnvironment.findExecutable('fvm');
    final useFvm = CommandBuilder.useFvmFor(project, fvmAvailable: fvmPath != null);
    final spec = CommandBuilder.versionCheck(project: project, useFvm: useFvm);
    final outcome = await ProcessRunner.run(
      spec.executable,
      spec.arguments,
      workingDirectory: spec.workingDirectory,
      timeout: const Duration(seconds: 40),
    );
    if (!outcome.success) {
      final line = _firstLine(outcome.output);
      return PreflightCheck.fail(
        'flutter',
        'Flutter toolchain',
        line.isEmpty ? 'flutter --version failed' : line,
        hint: 'Make sure Flutter (and FVM if pinned) is installed and on your shell PATH.',
      );
    }
    final version = ProjectInspector.parseFlutterVersion(outcome.stdout) ?? 'unknown';
    final prefix = useFvm ? 'FVM' : 'Flutter';
    final pinned = project.pinnedFlutterVersion;
    if (pinned != null && version != 'unknown' && !version.startsWith(pinned)) {
      return PreflightCheck.warn(
        'flutter',
        'Flutter toolchain',
        '$prefix $version · pinned $pinned',
        hint: 'Run `fvm use $pinned` in the project so the pinned SDK is used.',
      );
    }
    final detail = pinned != null ? '$prefix $version · pinned $pinned' : '$prefix $version';
    return PreflightCheck.pass('flutter', 'Flutter toolchain', detail);
  }

  Future<PreflightCheck> checkGitRemote(ProjectConfig project) async {
    final info = await GitService.inspect(project.path);
    if (!info.isRepo) {
      return PreflightCheck.fail(
        'git',
        'Git remote access',
        'Not a git repository',
        hint: 'Run `git init` in the project and add an origin remote.',
      );
    }
    if (!info.hasRemote) {
      return PreflightCheck.fail(
        'git',
        'Git remote access',
        'No origin remote configured',
        hint: 'Add one with `git remote add origin <url>` in the Git repository panel.',
      );
    }
    final outcome = await GitService.lsRemote(project.path);
    if (!outcome.success) {
      return PreflightCheck.fail(
        'git',
        'Git remote access',
        _firstLine(outcome.output),
        hint: info.hasAuthHint
            ? 'The remote URL is not reachable — verify it with `git ls-remote` in Terminal.'
            : 'No SSH key or credential helper detected — configure Git authentication.',
      );
    }
    final heads = outcome.stdout.split('\n').where((line) => line.trim().isNotEmpty).length;
    return PreflightCheck.pass(
      'git',
      'Git remote access',
      '${info.branch ?? 'detached'} · $heads reachable remote branch${heads == 1 ? '' : 'es'}',
    );
  }

  Future<PreflightCheck> checkAndroidSdk() async {
    final candidates = <String>[
      if ((Platform.environment['ANDROID_HOME'] ?? '').isNotEmpty) Platform.environment['ANDROID_HOME']!,
      if ((Platform.environment['ANDROID_SDK_ROOT'] ?? '').isNotEmpty)
        Platform.environment['ANDROID_SDK_ROOT']!,
      AppPaths.join(AppPaths.home, 'Library/Android/sdk'),
    ];
    String? sdk;
    for (final candidate in candidates) {
      if (Directory(candidate).existsSync()) {
        sdk = candidate;
        break;
      }
    }
    final java = await ShellEnvironment.findExecutable('java');
    if (sdk == null) {
      return PreflightCheck.warn(
        'android',
        'Android SDK & Java',
        'Android SDK not found',
        hint: 'Install the Android SDK via Android Studio and set ANDROID_HOME.',
      );
    }
    if (java == null) {
      return PreflightCheck.warn(
        'android',
        'Android SDK & Java',
        'SDK at ${AppPaths.pretty(sdk)} · Java missing',
        hint: 'Install a JDK (Android Studio bundles one) and make sure `java` is on PATH or JAVA_HOME is set.',
      );
    }
    if (!File(AppPaths.join(sdk, 'platform-tools/adb')).existsSync()) {
      return PreflightCheck.warn(
        'android',
        'Android SDK & Java',
        'SDK at ${AppPaths.pretty(sdk)} · platform-tools missing',
        hint: 'Open Android Studio → SDK Manager and install Android SDK Platform-Tools.',
      );
    }
    return PreflightCheck.pass('android', 'Android SDK & Java', 'SDK ${AppPaths.pretty(sdk)} · Java OK');
  }

  Future<PreflightCheck> checkXcode() async {
    final select = await ProcessRunner.run(
      '/usr/bin/xcode-select',
      ['-p'],
      timeout: const Duration(seconds: 10),
    );
    if (!select.success) {
      return PreflightCheck.fail(
        'xcode',
        'Xcode command line tools',
        _firstLine(select.output).isEmpty ? 'xcode-select failed' : _firstLine(select.output),
        hint: 'Run `xcode-select --install` and accept the licence with `sudo xcodebuild -license accept`.',
      );
    }
    final build = await ProcessRunner.run(
      '/usr/bin/xcodebuild',
      ['-version'],
      timeout: const Duration(seconds: 30),
    );
    if (!build.success) {
      return PreflightCheck.fail(
        'xcode',
        'Xcode command line tools',
        _firstLine(build.output),
        hint: 'Open Xcode once and accept its licence, then re-run the connection test.',
      );
    }
    final first = build.stdout.split('\n').first.trim();
    return PreflightCheck.pass('xcode', 'Xcode command line tools', '$first · ${select.stdout.trim()}');
  }

  Future<PreflightCheck> checkPlayCredentials(String projectId) async {
    final raw = await credentials.loadPlayJson(projectId);
    if (raw == null) {
      return PreflightCheck.warn(
        'play',
        'Google Play credentials',
        'No service account JSON in Keychain',
        hint: 'Optional for local builds. Add it under Settings → Credentials to enable Android uploads.',
      );
    }
    final problem = CredentialService.validatePlayJson(raw);
    if (problem != null) {
      return PreflightCheck.fail(
        'play',
        'Google Play credentials',
        problem,
        hint: 'Re-import a valid service account JSON under Settings → Credentials.',
      );
    }
    final parsed = credentials.parsePlayJson(raw);
    return PreflightCheck.pass(
      'play',
      'Google Play credentials',
      'Service account ${parsed?['client_email'] ?? 'stored'}',
    );
  }

  Future<PreflightCheck> checkAscCredentials(String projectId) async {
    final asc = await credentials.loadAsc(projectId);
    if (asc == null) {
      return PreflightCheck.warn(
        'asc',
        'App Store Connect credentials',
        'No API key in Keychain',
        hint: 'Optional for local builds. Add your App Store Connect API key under Settings → Credentials.',
      );
    }
    return PreflightCheck.pass(
      'asc',
      'App Store Connect credentials',
      'Key ${asc.keyId} · issuer ${_short(asc.issuerId)}',
    );
  }

  /// Blocking issues that should prevent "Build & Upload Android" from starting.
  Future<List<String>> blockersForAndroidUpload(ProjectConfig project, EnvironmentProfile env) async {
    final issues = <String>[];
    if (env.androidPackageName.trim().isEmpty) {
      issues.add('No Android applicationId detected for ${env.label} — check android/app/build.gradle(.kts) and the flavor.');
    }
    if (await credentials.loadPlayJson(project.id) == null) {
      issues.add('Google Play service account JSON is missing (Settings → Credentials).');
    }
    if (await ShellEnvironment.findExecutable('fastlane') == null) {
      issues.add('fastlane is not installed — run `brew install fastlane` (or `gem install fastlane`).');
    }
    return issues;
  }

  /// Blocking issues that should prevent "Build & Upload iOS" from starting.
  Future<List<String>> blockersForIosUpload(ProjectConfig project, EnvironmentProfile env) async {
    final issues = <String>[];
    if (!Directory(AppPaths.join(project.path, 'ios')).existsSync()) {
      issues.add('This project has no ios/ directory.');
    }
    if (env.iosBundleId.trim().isEmpty) {
      issues.add('No iOS bundle identifier detected for ${env.label} — check the Runner target in Xcode and the flavor.');
    }
    final asc = await credentials.loadAsc(project.id);
    if (asc == null) {
      issues.add('App Store Connect API key is missing (Settings → Credentials).');
    } else {
      // A revoked key, a mismatched Issuer ID or a wrong .p8 only shows up as a
      // 401 after the whole archive has been built; catch it here instead.
      final verdict = await AscVerifier.verify(asc);
      if (verdict.rejected) {
        issues.add(verdict.message);
      }
    }
    final hasFastlane = await ShellEnvironment.findExecutable('fastlane') != null;
    final hasXcrun = await ShellEnvironment.findExecutable('xcrun') != null;
    if (!hasFastlane && !hasXcrun) {
      issues.add('fastlane is not installed — run `brew install fastlane` (or `gem install fastlane`).');
    }
    if (issues.isEmpty) {
      final identities = await ProcessRunner.run(
        '/usr/bin/security',
        ['find-identity', '-v', '-p', 'codesigning'],
        timeout: const Duration(seconds: 10),
      );
      if (identities.success) {
        final match = RegExp(r'(\d+)\s+valid identities found').firstMatch(identities.stdout);
        final count = int.tryParse(match?.group(1) ?? '') ?? 1;
        if (count == 0) {
          issues.add(
            'No code signing identity found — add your Apple Distribution certificate in Xcode → Settings → Accounts.',
          );
        }
      }
    }
    return issues;
  }

  /// Blocking issues that should prevent a Firebase distribution from starting.
  Future<List<String>> blockersForFirebase(
    ProjectConfig project,
    EnvironmentProfile env,
    String platform,
  ) async {
    final issues = <String>[];
    if (platform == FirebaseRelease.ios) {
      if (!Directory(AppPaths.join(project.path, 'ios')).existsSync()) {
        issues.add('This project has no ios/ directory.');
      } else if (FirebaseConfig.iosAppId(project.path, env.iosBundleId, flavor: env.flavor) == null) {
        issues.add('No Firebase iOS app found for ${env.label}. Add GoogleService-Info.plist for '
            '${env.iosBundleId.trim().isEmpty ? 'this bundle identifier' : env.iosBundleId.trim()} '
            '(Firebase console, or `flutterfire configure`).');
      }
    } else if (FirebaseConfig.androidAppId(project.path, env.androidPackageName, flavor: env.flavor) == null) {
      issues.add('No Firebase Android app found for ${env.label}. Add google-services.json for '
          '${env.androidPackageName.trim().isEmpty ? 'this applicationId' : env.androidPackageName.trim()} '
          '(Firebase console, or `flutterfire configure`).');
    }
    if (await ShellEnvironment.findExecutable('firebase') == null) {
      issues.add('The Firebase CLI is not installed — run `brew install firebase-cli` '
          '(or `npm install -g firebase-tools`).');
    } else if (await credentials.loadFirebaseJson(project.id) == null && !await firebaseCliSignedIn()) {
      issues.add('Not signed in to Firebase. Run `firebase login` in Terminal, or add a service account '
          'under Settings → Credentials.');
    }
    return issues;
  }

  /// Whether `firebase login` has an account on this Mac.
  Future<bool> firebaseCliSignedIn() async {
    final outcome = await ProcessRunner.run(
      'firebase',
      ['login:list'],
      timeout: const Duration(seconds: 30),
    );
    return outcome.success && outcome.output.contains('Logged in as');
  }

  static String _short(String value) => value.length <= 8 ? value : '${value.substring(0, 8)}…';

  static String _firstLine(String output) {
    for (final line in output.split('\n')) {
      final trimmed = line.trim();
      if (trimmed.isNotEmpty) return trimmed;
    }
    return '';
  }
}
