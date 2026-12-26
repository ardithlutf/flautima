import 'dart:convert';
import 'dart:io';

import '../core/app_paths.dart';
import '../models/models.dart';
import '../util/mutex.dart';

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

  /// Takes the lock if it is free, without waiting.
  static Future<ProjectLock?> tryAcquire(
    String projectId, {
    required String owner,
    String? locksDir,
  }) async =>
      (await _attempt(lockFileFor(projectId, locksDir: locksDir), owner)).$1;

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
    final deadline = DateTime.now().add(wait);

    while (true) {
      final (lock, holder) = await _attempt(file, owner);
      if (lock != null) return lock;
      if (wait == Duration.zero || DateTime.now().isAfter(deadline)) {
        throw ProjectLockException(
          holder == null
              ? 'Could not acquire the project lock for $owner (busy).'
              : 'Another task is already running for this project (${holder.owner}, pid ${holder.pid}). '
                  'Wait for it to finish and try again.',
        );
      }
      await Future<void>.delayed(poll);
    }
  }

  Future<void> release() async {
    if (_released) return;
    _released = true;
    try {
      // Nothing to guard, and no folder to recreate, once the file is gone.
      if (!await _file.exists()) return;
      await _guarded(_file.parent, () async {
        final current = await _read(_file);
        if (current != null && current.pid == processId) {
          await _file.delete();
        }
      });
    } catch (_) {}
  }

  static final Mutex _mutex = Mutex();

  /// Makes checking and writing a lock file one step: the mutex covers this
  /// process, the OS lock on `.guard` covers other Flautima processes.
  static Future<T> _guarded<T>(Directory dir, Future<T> Function() body) => _mutex.run(() async {
        await dir.create(recursive: true);
        final guard = await File('${dir.path}/.guard').open(mode: FileMode.append);
        try {
          await guard.lock(FileLock.blockingExclusive);
          return await body();
        } finally {
          await guard.close();
        }
      });

  /// The new lock, or the live holder that prevented it.
  static Future<(ProjectLock?, LockInfo?)> _attempt(File file, String owner) =>
      _guarded(file.parent, () async {
        final existing = await _read(file);
        if (existing != null && await _isAlive(existing.pid)) return (null, existing);
        // Missing, stale or corrupt lock: claim it.
        try {
          if (await file.exists()) await file.delete();
          await file.create(exclusive: true);
          await file.writeAsString(
            jsonEncode({'pid': pid, 'owner': owner, 'acquiredAt': isoNow()}),
            flush: true,
          );
        } on FileSystemException {
          return (null, null);
        }
        return (ProjectLock._(file, owner, pid), null);
      });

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
    if (processId == pid) return true;
    try {
      final result = await Process.run('/bin/ps', ['-p', '$processId', '-o', 'pid=']);
      return result.exitCode == 0 && result.stdout.toString().trim().isNotEmpty;
    } catch (_) {
      return false;
    }
  }
}
