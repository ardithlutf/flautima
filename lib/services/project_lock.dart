import 'dart:convert';
import 'dart:io';

import '../core/app_paths.dart';
import '../models/models.dart';

class ProjectLockException implements Exception {
  final String message;
  ProjectLockException(this.message);

  @override
  String toString() => message;
}

class LockInfo {
  final int pid;
  final String owner;
  final String acquiredAt;

  const LockInfo({required this.pid, required this.owner, required this.acquiredAt});

  factory LockInfo.fromJson(Map<String, dynamic> json) => LockInfo(
        pid: asInt(json['pid']),
        owner: asString(json['owner'], fallback: 'unknown'),
        acquiredAt: asString(json['acquiredAt']),
      );
}

/// Per-project filesystem lock preventing a dashboard build and a background
/// launchd job from touching `build/` / `.dart_tool/` at the same time.
class ProjectLock {
  ProjectLock._(this._file, this.owner, this.processId);

  final File _file;
  final String owner;
  final int processId;
  bool _released = false;

  static File lockFileFor(String projectId, {String? locksDir}) {
    return File('${locksDir ?? AppPaths.locksDir}/$projectId.lock');
  }

  /// Returns the current lock holder, or null when unlocked or stale.
  static Future<LockInfo?> inspect(String projectId, {String? locksDir}) async {
    final file = lockFileFor(projectId, locksDir: locksDir);
    final info = await _read(file);
    if (info == null) return null;
    return await _isAlive(info.pid) ? info : null;
  }

  /// Acquires the lock, waiting up to [wait] for a live holder to finish.
  /// With `wait == Duration.zero` a busy lock fails immediately.
  static Future<ProjectLock> acquire(
    String projectId, {
    required String owner,
    Duration wait = Duration.zero,
    Duration poll = const Duration(seconds: 2),
    String? locksDir,
  }) async {
    final file = lockFileFor(projectId, locksDir: locksDir);
    await file.parent.create(recursive: true);
    final selfPid = pid;
    final deadline = DateTime.now().add(wait);

    while (true) {
      final existing = await _read(file);
      if (existing != null && await _isAlive(existing.pid)) {
        if (wait == Duration.zero || DateTime.now().isAfter(deadline)) {
          throw ProjectLockException(
            'Another task is already running for this project (${existing.owner}, pid ${existing.pid}). '
            'Wait for it to finish and try again.',
          );
        }
        await Future<void>.delayed(poll);
        continue;
      }
      // Missing, stale or corrupt lock: claim it atomically. Any file that is
      // still here is dead (its pid is gone) or unreadable, so remove it first.
      try {
        if (await file.exists()) await file.delete();
      } catch (_) {}
      try {
        await file.create(exclusive: true);
        await file.writeAsString(
          jsonEncode({'pid': selfPid, 'owner': owner, 'acquiredAt': isoNow()}),
          flush: true,
        );
        return ProjectLock._(file, owner, selfPid);
      } on FileSystemException {
        // Lost a race with another process; loop and re-check.
        if (DateTime.now().isAfter(deadline)) {
          throw ProjectLockException('Could not acquire the project lock for $owner (busy).');
        }
        await Future<void>.delayed(poll);
      }
    }
  }

  Future<void> release() async {
    if (_released) return;
    _released = true;
    try {
      final current = await _read(_file);
      if (current != null && current.pid == processId) {
        await _file.delete();
      }
    } catch (_) {}
  }

  static Future<LockInfo?> _read(File file) async {
    try {
      if (!await file.exists()) return null;
      final raw = await file.readAsString();
      if (raw.trim().isEmpty) return null;
      final decoded = jsonDecode(raw);
      if (decoded is! Map) return null;
      return LockInfo.fromJson(Map<String, dynamic>.from(decoded));
    } catch (_) {
      return null;
    }
  }

  static Future<bool> _isAlive(int processId) async {
    if (processId <= 0) return false;
    try {
      final result = await Process.run('/bin/ps', ['-p', '$processId', '-o', 'pid=']);
      return result.exitCode == 0 && result.stdout.toString().trim().isNotEmpty;
    } catch (_) {
      return false;
    }
  }
}
