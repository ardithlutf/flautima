import 'dart:io';

/// Central filesystem locations used by Flautima.
///
/// State lives in `~/Library/Application Support/Flautima/`, logs in
/// `~/Library/Logs/Flautima/` and LaunchAgents in `~/Library/LaunchAgents/`.
class AppPaths {
  /// Bundle identifier of the macOS app (see `macos/Runner/Configs/AppInfo.xcconfig`).
  static const String bundleId = 'com.flautima.app';

  /// Overridable for tests so they never touch the real user directories.
  static String? homeOverride;

  static String get home => homeOverride ?? Platform.environment['HOME'] ?? '';

  static String get appSupport => '$home/Library/Application Support/Flautima';
  static String get stateFile => '$appSupport/state.json';
  static String get locksDir => '$appSupport/locks';

  /// Standard macOS locations keyed by [bundleId]; the uninstaller removes them.
  static String get cachesDir => '$home/Library/Caches/$bundleId';

  /// Temporary project copies for parallel builds.
  static String get workspacesDir => '$cachesDir/workspaces';
  static String get preferencesFile => '$home/Library/Preferences/$bundleId.plist';
  static String get httpStoragesDir => '$home/Library/HTTPStorages/$bundleId';
  static String get webKitDir => '$home/Library/WebKit/$bundleId';
  static String get savedStateDir => '$home/Library/Saved Application State/$bundleId.savedState';

  static String get logsRoot => '$home/Library/Logs/Flautima';
  static String get jobsLogsDir => '$logsRoot/jobs';
  static String get buildsLogsDir => '$logsRoot/builds';

  static String get launchAgentsDir => '$home/Library/LaunchAgents';

  static String jobLogDir(String jobId) => '$jobsLogsDir/$jobId';
  static String buildLogFile(String runId) => '$buildsLogsDir/$runId.log';

  static String jobPlistPath(String label) => '$launchAgentsDir/$label.plist';

  /// Joins [child] onto [parent] using POSIX separators. Absolute children win.
  static String join(String parent, String child) {
    if (child.isEmpty) return parent;
    if (child.startsWith('/')) return child;
    var base = parent;
    while (base.endsWith('/') && base.length > 1) {
      base = base.substring(0, base.length - 1);
    }
    var rel = child;
    while (rel.startsWith('./')) {
      rel = rel.substring(2);
    }
    return '$base/$rel';
  }

  /// Collapses `$HOME` to `~` for compact display.
  static String pretty(String path) {
    final h = home;
    if (h.isNotEmpty && path.startsWith(h)) {
      return '~${path.substring(h.length)}';
    }
    return path;
  }
}
