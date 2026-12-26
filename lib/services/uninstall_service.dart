import 'dart:io';

import '../core/app_paths.dart';
import '../models/app_state.dart';
import '../models/environment_profile.dart';
import 'credential_service.dart';
import 'keychain_service.dart';
import 'launchd_service.dart';
import 'native_bridge.dart';

/// Outcome of one step of an uninstall run.
class UninstallStep {
  final String title;
  final bool ok;
  final String detail;

  /// Number of items (agents, secrets, paths) actually removed in this step.
  final int removedCount;

  const UninstallStep({
    required this.title,
    required this.ok,
    required this.detail,
    this.removedCount = 0,
  });
}

/// Everything an uninstall run did, step by step.
class UninstallReport {
  final List<UninstallStep> steps;

  const UninstallReport(this.steps);

  bool get ok => steps.every((step) => step.ok);

  int get removedCount => steps.fold(0, (sum, step) => sum + step.removedCount);

  List<UninstallStep> get failures => steps.where((step) => !step.ok).toList();
}

/// Removes every trace of Flautima from this Mac:
///
/// * LaunchAgents (`com.flautima.job.*.plist`, booted out first)
/// * Keychain secrets referenced by the state (Play JSON, ASC key, Firebase key,
///   keystore passwords for every project and environment)
/// * State + locks (`~/Library/Application Support/Flautima`)
/// * Logs (`~/Library/Logs/Flautima`)
/// * Caches, preferences and saved state keyed by `com.flautima.app`
/// * Optionally the `.app` bundle itself (moved to the Trash)
///
/// The user's Flutter projects are never touched. Each step is isolated so a
/// failure in one (e.g. a locked Keychain) still lets the others complete.
class UninstallService {
  static const List<String> stepTitles = [
    'Scheduled jobs & LaunchAgents',
    'Keychain credentials',
    'State & locks',
    'Logs',
    'Caches & preferences',
    'App bundle',
  ];

  /// Path of the `.app` bundle this process is running from, or null when it
  /// is not running from a bundle (e.g. under `flutter test`).
  static String? runningAppBundle() {
    var path = Platform.resolvedExecutable;
    while (true) {
      final slash = path.lastIndexOf('/');
      if (slash <= 0) return null;
      path = path.substring(0, slash);
      if (path.endsWith('.app')) return path;
      if (path.endsWith('/Contents')) return null;
    }
  }

  static Future<UninstallReport> run({
    required AppState state,
    required KeychainBackend keychain,
    bool removeKeychainSecrets = true,
    bool moveAppBundleToTrash = false,
    String? appBundlePath,
    Future<bool> Function(String path)? trash,
    void Function(UninstallStep step)? onStep,
  }) async {
    final steps = <UninstallStep>[];

    Future<void> runStep(String title, Future<UninstallStep> Function() body) async {
      UninstallStep result;
      try {
        result = await body();
      } catch (error) {
        result = UninstallStep(title: title, ok: false, detail: error.toString());
      }
      steps.add(result);
      onStep?.call(result);
    }

    await runStep(stepTitles[0], () => _removeAgents(state));
    if (removeKeychainSecrets) {
      await runStep(stepTitles[1], () => _removeKeychain(state, keychain));
    }
    await runStep(stepTitles[2], () => _removePaths(stepTitles[2], [AppPaths.appSupport]));
    await runStep(stepTitles[3], () => _removePaths(stepTitles[3], [AppPaths.logsRoot]));
    await runStep(
      stepTitles[4],
      () => _removePaths(stepTitles[4], [
        AppPaths.cachesDir,
        AppPaths.preferencesFile,
        AppPaths.httpStoragesDir,
        AppPaths.webKitDir,
        AppPaths.savedStateDir,
      ]),
    );
    if (moveAppBundleToTrash) {
      await runStep(
        stepTitles[5],
        () => _trashBundle(appBundlePath ?? runningAppBundle(), trash),
      );
    }
    return UninstallReport(steps);
  }

  // ------------------------------------------------------------ LaunchAgents

  static Future<UninstallStep> _removeAgents(AppState state) async {
    const title = 'Scheduled jobs & LaunchAgents';
    final labels = <String>[];
    final problems = <String>[];

    for (final job in state.jobs) {
      try {
        // bootout + delete ~/Library/LaunchAgents/com.flautima.job.<id>.plist
        await LaunchdService.uninstall(job);
        labels.add(job.launchAgentLabel);
      } catch (error) {
        problems.add('${job.launchAgentLabel}: $error');
      }
    }

    // Orphan plists left behind by jobs that are no longer in state.json.
    final dir = Directory(AppPaths.launchAgentsDir);
    if (await dir.exists()) {
      await for (final entity in dir.list(followLinks: false)) {
        if (entity is! File) continue;
        final name = entity.uri.pathSegments.isEmpty ? '' : entity.uri.pathSegments.last;
        if (!name.startsWith('com.flautima.job.') || !name.endsWith('.plist')) continue;
        final label = name.substring(0, name.length - '.plist'.length);
        if (labels.contains(label)) continue;
        try {
          await LaunchdService.bootout(label);
          if (await entity.exists()) await entity.delete();
          labels.add(label);
        } catch (error) {
          problems.add('$label: $error');
        }
      }
    }

    return UninstallStep(
      title: title,
      ok: problems.isEmpty,
      detail: _describe(
        removed: labels.isEmpty
            ? null
            : 'Booted out and deleted ${labels.length} LaunchAgent(s): ${labels.join(', ')}',
        problems: problems,
        empty: 'No scheduled jobs or LaunchAgents found.',
      ),
      removedCount: labels.length,
    );
  }

  // --------------------------------------------------------------- Keychain

  /// Deletes the Keychain records Flautima knows about from the current state:
  /// Play JSON, App Store Connect key, Firebase key and keystore password per environment
  /// (including the default `com.flautima.signing.<env>` references).
  static Future<UninstallStep> _removeKeychain(AppState state, KeychainBackend keychain) async {
    const title = 'Keychain credentials';
    final services = <String>[];
    final problems = <String>[];
    final seen = <String>{};

    Future<void> delete(String service, String account) async {
      final trimmed = service.trim();
      if (trimmed.isEmpty || !seen.add('$trimmed::$account')) return;
      try {
        // Only report records that actually exist, so the summary is honest.
        if (await keychain.getSecret(trimmed, account) == null) return;
        await keychain.deleteSecret(trimmed, account);
        services.add(trimmed);
      } catch (error) {
        problems.add('$trimmed: $error');
      }
    }

    for (final project in state.projects) {
      await delete(CredentialService.playService(project.id), CredentialService.playAccount);
      await delete(CredentialService.ascService(project.id), CredentialService.ascAccount);
      await delete(CredentialService.firebaseService(project.id), CredentialService.firebaseAccount);
      for (final env in project.environments) {
        final ref = env.keychainCredentialRef.trim().isNotEmpty
            ? env.keychainCredentialRef.trim()
            : EnvironmentProfile.defaultKeychainRef(env.id);
        await delete(ref, CredentialService.keystoreAccount);
      }
    }
    // Default signing references exist even if no project is configured.
    for (final env in EnvironmentProfile.defaults()) {
      await delete(env.keychainCredentialRef, CredentialService.keystoreAccount);
    }

    return UninstallStep(
      title: title,
      ok: problems.isEmpty,
      detail: _describe(
        removed: services.isEmpty
            ? null
            : 'Deleted ${services.length} Keychain record(s): ${services.join(', ')}',
        problems: problems,
        empty: 'No Keychain records to delete.',
      ),
      removedCount: services.length,
    );
  }

  // -------------------------------------------------------------- File paths

  static Future<UninstallStep> _removePaths(String title, List<String> paths) async {
    final removed = <String>[];
    final problems = <String>[];
    for (final path in paths) {
      final type = FileSystemEntity.typeSync(path, followLinks: false);
      if (type == FileSystemEntityType.notFound) continue;
      try {
        if (type == FileSystemEntityType.directory) {
          await Directory(path).delete(recursive: true);
        } else {
          await File(path).delete();
        }
        removed.add(path);
      } catch (error) {
        problems.add('${AppPaths.pretty(path)}: $error');
      }
    }
    return UninstallStep(
      title: title,
      ok: problems.isEmpty,
      detail: _describe(
        removed: removed.isEmpty ? null : 'Removed ${removed.map(AppPaths.pretty).join(', ')}',
        problems: problems,
        empty: 'Nothing to remove.',
      ),
      removedCount: removed.length,
    );
  }

  // ------------------------------------------------------------- App bundle

  static Future<UninstallStep> _trashBundle(
    String? path,
    Future<bool> Function(String path)? trash,
  ) async {
    const title = 'App bundle';
    if (path == null || path.isEmpty) {
      return const UninstallStep(
        title: title,
        ok: true,
        detail: 'Flautima is not running from an app bundle — skipped.',
      );
    }
    if (FileSystemEntity.typeSync(path) != FileSystemEntityType.directory) {
      return UninstallStep(
        title: title,
        ok: true,
        detail: '${AppPaths.pretty(path)} was not found — nothing to move.',
      );
    }
    try {
      final moved = trash != null ? await trash(path) : await NativeBridge.trashPath(path);
      if (!moved) {
        return UninstallStep(
          title: title,
          ok: false,
          detail: 'Could not move ${AppPaths.pretty(path)} to the Trash. Move it manually if needed.',
        );
      }
      return UninstallStep(
        title: title,
        ok: true,
        detail: 'Moved ${AppPaths.pretty(path)} to the Trash.',
        removedCount: 1,
      );
    } catch (error) {
      return UninstallStep(title: title, ok: false, detail: error.toString());
    }
  }

  static String _describe({
    String? removed,
    required List<String> problems,
    required String empty,
  }) {
    return [
      if (removed != null) removed else if (problems.isEmpty) empty,
      if (problems.isNotEmpty) 'Failed: ${problems.join('; ')}',
    ].join(' · ');
  }
}
