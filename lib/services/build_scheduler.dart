import 'dart:async';
import 'dart:io';

import '../models/build_options.dart';
import '../models/project_config.dart';
import 'build_service.dart';
import 'build_workspace.dart';
import 'project_lock.dart';

/// Thrown when a queued build is cancelled before it starts.
class BuildCancelled implements Exception {}

class PowerSource {
  static bool isBattery(String pmsetOutput) => pmsetOutput.contains("'Battery Power'");

  static Future<bool> onBattery() async {
    if (!Platform.isMacOS) return false;
    try {
      final result = await Process.run('/usr/bin/pmset', ['-g', 'batt']);
      return isBattery(result.stdout.toString());
    } catch (_) {
      return false;
    }
  }
}

/// The right to run one build, and the folder to run it in.
class BuildLease {
  BuildLease._(this.project, this._locks, this._workspace, this._released, {this.settle});

  /// The project to build; its path is a copy when [isolated].
  final ProjectConfig project;
  final List<ProjectLock> _locks;
  final BuildWorkspace? _workspace;
  final void Function() _released;

  /// Non-null for a cancellable build: how long to wait, once cancelled, before
  /// deleting the copy.
  final ({RunControl control, Duration wait})? settle;
  bool _keepWorkspace = false;
  bool _done = false;

  bool get isolated => _workspace != null;

  /// Brings the output of an isolated build back into the real project.
  Future<RunOutcome> collect(
    RunOutcome outcome, {
    required String runId,
    required BuildOptions options,
    void Function(String line)? log,
  }) async {
    final workspace = _workspace;
    if (workspace == null) return outcome;
    try {
      return await workspace.collect(
        outcome,
        runId: runId,
        symbolsPath: options.obfuscate ? options.splitDebugInfoPath : null,
        log: log,
      );
    } on FileSystemException catch (error) {
      _keepWorkspace = true;
      log?.call('⚠ Could not copy the build output, so it stays in ${workspace.path} '
          'until the next parallel build. ($error)');
      return outcome;
    }
  }

  Future<void> release() async {
    if (_done) return;
    _done = true;
    // Delete before unlocking, so no one else claims the folder meanwhile.
    if (_workspace != null && !_keepWorkspace) {
      // The Gradle daemon still writes for a moment after its client is killed.
      final cancel = settle;
      if (cancel != null && cancel.control.cancelled) await Future<void>.delayed(cancel.wait);
      await _workspace.delete();
    }
    for (final lock in _locks) {
      await lock.release();
    }
    _released();
  }
}

class _Grant {
  _Grant(this.slot, this.place, this.workspaceSlot);
  final ProjectLock slot;
  final ProjectLock place;

  /// Null when building in the project folder itself.
  final int? workspaceSlot;
}

class _Waiter {
  _Waiter({
    required this.project,
    required this.owner,
    required this.limit,
    required this.oneOnBattery,
    required this.blocker,
    required this.deadline,
    required this.onMessage,
  });

  final ProjectConfig project;
  final String owner;
  final int Function() limit;
  final bool Function() oneOnBattery;

  /// Why the project cannot be copied; null when it can.
  final Future<String?> blocker;
  final DateTime? deadline;
  final void Function(String message)? onMessage;
  final Completer<_Grant> granted = Completer<_Grant>();
  String? _lastMessage;

  void tell(String message) {
    if (message == _lastMessage) return;
    _lastMessage = message;
    onMessage?.call(message);
  }
}

/// Limits how many builds run at once and queues the rest.
///
/// A build needs a free slot, shared with headless jobs through lock files, and
/// a folder: the project's own, or a copy when that one is busy.
class BuildScheduler {
  BuildScheduler({
    this.locksDir,
    this.workspacesRoot,
    Future<bool> Function()? onBattery,
    this.poll = const Duration(seconds: 2),
    this.cancelSettle = const Duration(seconds: 3),
  }) : _onBattery = onBattery ?? PowerSource.onBattery;

  static const int maxSlots = 4;
  static const int defaultLimit = 2;

  final String? locksDir;
  final String? workspacesRoot;
  final Duration poll;
  final Duration cancelSettle;
  final Future<bool> Function() _onBattery;

  final List<_Waiter> _queue = [];
  Timer? _timer;
  bool _pumping = false;
  bool _again = false;

  /// Waits, in arrival order, for a slot and a folder. A waiter that only
  /// lacks a folder does not hold up those behind it.
  Future<BuildLease> acquire({
    required ProjectConfig project,
    required String owner,
    required int Function() limit,
    bool Function()? oneOnBattery,
    RunControl? control,
    void Function(String message)? onMessage,
    Duration? maxWait,
  }) async {
    if (control?.cancelled ?? false) throw BuildCancelled();
    // Nothing may be awaited before joining the queue, or a later call that
    // is quicker would get ahead.
    final waiter = _Waiter(
      project: project,
      owner: owner,
      limit: limit,
      oneOnBattery: oneOnBattery ?? () => false,
      blocker: BuildWorkspace.copyBlocker(project.path),
      deadline: maxWait == null ? null : DateTime.now().add(maxWait),
      onMessage: onMessage,
    );
    _queue.add(waiter);
    control?.onCancel(() => _drop(waiter, BuildCancelled()));
    _timer ??= Timer.periodic(poll, (_) => unawaited(_pump()));
    unawaited(_pump());
    final grant = await waiter.granted.future;

    final locks = [grant.place, grant.slot];
    BuildWorkspace? workspace;
    final number = grant.workspaceSlot;
    if (number != null) {
      try {
        onMessage?.call('▸ The project folder is busy, so this build uses a copy of it…');
        workspace = await BuildWorkspace.create(
          projectId: project.id,
          projectPath: project.path,
          slot: number,
          root: workspacesRoot,
        );
        onMessage?.call('▸ Copy ready: ${workspace.path}');
      } catch (_) {
        await BuildLease._(project, locks, null, () => unawaited(_pump())).release();
        rethrow;
      }
    }
    final lease = BuildLease._(
      workspace == null ? project : project.copyWith(path: workspace.path),
      locks,
      workspace,
      () => unawaited(_pump()),
      settle: control == null ? null : (control: control, wait: cancelSettle),
    );
    if (control?.cancelled ?? false) {
      await lease.release();
      throw BuildCancelled();
    }
    return lease;
  }

  void _drop(_Waiter waiter, Object error) {
    if (!_queue.remove(waiter)) return;
    waiter.granted.completeError(error);
    _stopTimerWhenIdle();
  }

  void _stopTimerWhenIdle() {
    if (_queue.isNotEmpty) return;
    _timer?.cancel();
    _timer = null;
  }

  Future<void> _pump() async {
    if (_pumping) {
      _again = true;
      return;
    }
    _pumping = true;
    try {
      do {
        _again = false;
        String? full;
        for (final waiter in List.of(_queue)) {
          if (!_queue.contains(waiter)) continue;
          try {
            final blocker = await waiter.blocker;
            if (!_queue.contains(waiter)) continue;
            // Once the slots are full, no later waiter may slip ahead.
            if (full == null) {
              final (slot, reason) = await _takeSlot(waiter);
              if (slot == null) {
                full = reason;
              } else {
                final grant = await _takePlace(waiter, slot, blocker);
                if (grant != null) {
                  if (_queue.remove(waiter)) {
                    waiter.granted.complete(grant);
                  } else {
                    await grant.place.release();
                    await grant.slot.release();
                  }
                  continue;
                }
                await slot.release();
              }
            }
            waiter.tell(full ??
                (blocker == null
                    ? 'Waiting for the project folder to be free…'
                    : 'Waiting for the project folder: it cannot be copied because $blocker.'));
            final deadline = waiter.deadline;
            if (deadline != null && !DateTime.now().isBefore(deadline)) {
              _drop(waiter, ProjectLockException('Another build was still running when the wait ran out.'));
            }
          } catch (error) {
            _drop(waiter, error);
          }
        }
      } while (_again);
    } finally {
      _pumping = false;
      _stopTimerWhenIdle();
    }
  }

  Future<(ProjectLock?, String)> _takeSlot(_Waiter waiter) async {
    // Counting and claiming must be one step across processes.
    final gate = await ProjectLock.acquire(
      'build-gate',
      owner: waiter.owner,
      wait: const Duration(seconds: 10),
      poll: const Duration(milliseconds: 100),
      locksDir: locksDir,
    );
    try {
      var held = 0;
      for (var i = 0; i < maxSlots; i++) {
        if (await ProjectLock.inspect('build-slot-$i', locksDir: locksDir) != null) held++;
      }
      var allowed = waiter.limit().clamp(1, maxSlots);
      var reason = 'Waiting for a free build slot…';
      if (held > 0 && allowed > 1 && waiter.oneOnBattery() && await _onBattery()) {
        allowed = 1;
        reason = 'Waiting: on battery, one build runs at a time.';
      }
      if (held >= allowed) return (null, reason);
      for (var i = 0; i < maxSlots; i++) {
        final slot = await ProjectLock.tryAcquire('build-slot-$i', owner: waiter.owner, locksDir: locksDir);
        if (slot != null) return (slot, reason);
      }
      return (null, reason);
    } finally {
      await gate.release();
    }
  }

  Future<_Grant?> _takePlace(_Waiter waiter, ProjectLock slot, String? blocker) async {
    final id = waiter.project.id;
    final inPlace = await ProjectLock.tryAcquire(id, owner: waiter.owner, locksDir: locksDir);
    if (inPlace != null) return _Grant(slot, inPlace, null);
    if (blocker != null) return null;
    for (var i = 0; i < maxSlots; i++) {
      final lock = await ProjectLock.tryAcquire(
        BuildWorkspace.lockName(id, i),
        owner: waiter.owner,
        locksDir: locksDir,
      );
      if (lock != null) return _Grant(slot, lock, i);
    }
    return null;
  }
}
