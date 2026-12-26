import 'dart:async';
import 'dart:convert';
import 'dart:io';

import '../core/app_paths.dart';

/// Resolves the user's login-shell environment.
///
/// GUI apps launched from Finder/launchd do not inherit `.zshrc`/`.zprofile`,
/// so `fvm`, `flutter` or `git` would be missing from PATH. We probe the login
/// shell once, merge well-known tool directories, and reuse the result for
/// every child process.
class ShellEnvironment {
  static Map<String, String>? _cached;

  static String get loginShell {
    final shell = Platform.environment['SHELL'];
    if (shell != null && shell.isNotEmpty) return shell;
    return File('/bin/zsh').existsSync() ? '/bin/zsh' : '/bin/bash';
  }

  static Future<Map<String, String>> resolve({bool force = false}) async {
    if (!force && _cached != null) return _cached!;
    final base = Map<String, String>.from(Platform.environment);
    final loginPath = await _probeLoginPath();
    final segments = <String>[
      if (loginPath.isNotEmpty) ...loginPath.split(':'),
      ...?base['PATH']?.split(':'),
    ];
    final merged = augment(segments);
    base['PATH'] = merged.join(':');
    base['HOME'] ??= AppPaths.home;
    base['FLAUTIMA'] = '1';
    _cached = base;
    return base;
  }

  static List<String> augment(List<String> segments) {
    final home = AppPaths.home;
    final extra = <String>[
      '/opt/homebrew/bin',
      '/opt/homebrew/sbin',
      '/usr/local/bin',
      '$home/fvm/bin',
      '$home/.fvm/bin',
      '$home/.pub-cache/bin',
      '$home/.local/bin',
      '$home/bin',
    ];
    final seen = <String>{};
    final result = <String>[];
    for (final dir in [...segments, ...extra]) {
      final trimmed = dir.trim();
      if (trimmed.isEmpty || seen.contains(trimmed)) continue;
      seen.add(trimmed);
      result.add(trimmed);
    }
    return result;
  }

  static Future<String> _probeLoginPath() async {
    final shell = loginShell;
    final interactive = shell.endsWith('fish')
        ? ['-lc', 'string join : \$PATH']
        : ['-ilc', r'printf %s "$PATH"'];
    Process? process;
    try {
      process = await Process.start(
        shell,
        interactive,
        environment: {
          'HOME': AppPaths.home,
          'TERM': 'dumb',
          'PATH': '/usr/bin:/bin:/usr/sbin:/sbin',
        },
      );
      final stdoutFuture = process.stdout.transform(utf8.decoder).join();
      final stderrFuture = process.stderr.drain<void>();
      final exit = await process.exitCode.timeout(const Duration(seconds: 8));
      final out = await stdoutFuture;
      await stderrFuture;
      if (exit == 0) {
        final lines = out
            .split('\n')
            .map((line) => line.trim())
            .where((line) => line.contains('/') && !line.contains(' '))
            .toList();
        if (lines.isNotEmpty) return lines.last;
      }
    } catch (_) {
      process?.kill(ProcessSignal.sigkill);
    }
    return '';
  }

  /// Finds an executable on the resolved PATH, or returns null.
  static Future<String?> findExecutable(String name) async {
    if (name.contains('/')) {
      return File(name).existsSync() ? name : null;
    }
    final env = await resolve();
    final dirs = (env['PATH'] ?? '').split(':');
    for (final dir in dirs) {
      if (dir.isEmpty) continue;
      final candidate = '$dir/$name';
      final stat = FileStat.statSync(candidate);
      if (stat.type == FileSystemEntityType.file) return candidate;
    }
    return null;
  }

  /// Convenience for tests: clears the cached login environment.
  static void resetCache() => _cached = null;

  /// Tests only: runs child processes with exactly [environment].
  static void overrideForTest(Map<String, String> environment) => _cached = environment;
}
