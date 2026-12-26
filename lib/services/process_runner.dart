import 'dart:async';
import 'dart:convert';
import 'dart:io';

import '../core/app_paths.dart';
import 'shell_env.dart';

/// A single line emitted by a child process (or by Flautima itself).
class LogLine {
  final String text;
  final String stream;
  final DateTime at;

  LogLine(this.text, {this.stream = 'stdout'}) : at = DateTime.now();
}

class ProcessOutcome {
  final int exitCode;
  final String stdout;
  final String stderr;
  final bool timedOut;
  final bool cancelled;
  final Duration duration;

  const ProcessOutcome({
    required this.exitCode,
    required this.stdout,
    required this.stderr,
    required this.timedOut,
    required this.cancelled,
    required this.duration,
  });

  bool get success => exitCode == 0 && !timedOut && !cancelled;

  String get output => [stdout.trim(), stderr.trim()].where((s) => s.isNotEmpty).join('\n');
}

class ProcessHandle {
  final int pid;
  final Future<ProcessOutcome> outcome;
  final void Function() cancel;

  ProcessHandle({required this.pid, required this.outcome, required this.cancel});
}

class _LimitedBuffer {
  _LimitedBuffer(this.maxChars);
  final int maxChars;
  final List<String> _lines = [];
  int _chars = 0;

  void add(String line) {
    _lines.add(line);
    _chars += line.length + 1;
    while (_chars > maxChars && _lines.length > 1) {
      _chars -= _lines.removeAt(0).length + 1;
    }
  }

  String get text => _lines.join('\n');
}

/// Spawns subprocesses with the resolved shell PATH, streams their output and
/// supports SIGTERM -> SIGKILL cancellation.
class ProcessRunner {
  static Future<ProcessHandle> start(
    String executable,
    List<String> arguments, {
    String? workingDirectory,
    Map<String, String>? extraEnvironment,
    void Function(LogLine line)? onLine,
    Duration? timeout,
    int maxBuffer = 400000,
  }) async {
    final env = await ShellEnvironment.resolve();
    final mergedEnv = <String, String>{...env, ...?extraEnvironment};
    final resolved = _resolveExecutable(executable, mergedEnv) ?? executable;
    final stopwatch = Stopwatch()..start();

    // Guard against spawning with a missing working directory: that failure
    // mode raises SIGPIPE inside the Flutter engine process (exit 141) instead
    // of a catchable ProcessException, and the error message is far less clear.
    if (workingDirectory != null && !Directory(workingDirectory).existsSync()) {
      final outcome = ProcessOutcome(
        exitCode: 127,
        stdout: '',
        stderr: 'Working directory does not exist: $workingDirectory',
        timedOut: false,
        cancelled: false,
        duration: stopwatch.elapsed,
      );
      return ProcessHandle(pid: -1, outcome: Future.value(outcome), cancel: () {});
    }

    Process process;
    try {
      process = await Process.start(
        resolved,
        arguments,
        workingDirectory: workingDirectory ?? AppPaths.home,
        environment: mergedEnv,
      );
    } catch (error) {
      final outcome = ProcessOutcome(
        exitCode: 127,
        stdout: '',
        stderr: 'Failed to start $executable: $error',
        timedOut: false,
        cancelled: false,
        duration: stopwatch.elapsed,
      );
      return ProcessHandle(pid: -1, outcome: Future.value(outcome), cancel: () {});
    }

    final outBuffer = _LimitedBuffer(maxBuffer);
    final errBuffer = _LimitedBuffer(maxBuffer);
    var cancelled = false;
    var timedOut = false;
    var finished = false;
    Timer? hardKill;
    Timer? giveUp;
    Timer? timeoutTimer;
    final tree = <int>{};
    final abandoned = Completer<void>();

    Future<void> killTree({required bool force}) async {
      final signal = force ? ProcessSignal.sigkill : ProcessSignal.sigterm;
      // fvm / gradle spawn descendants. They are listed before anything dies,
      // because an orphan can no longer be traced to this process.
      tree.addAll(await _descendants({process.pid, ...tree}));
      try {
        process.kill(signal);
        for (final pid in tree) {
          Process.killPid(pid, signal);
        }
      } catch (_) {}
    }

    void stop(Duration grace) {
      unawaited(killTree(force: false));
      hardKill = Timer(grace, () async {
        if (finished) return;
        await killTree(force: true);
        // Something out of reach may still hold the output pipes open.
        if (!finished) giveUp = Timer(const Duration(seconds: 1), abandoned.complete);
      });
    }

    void cancel() {
      if (finished || cancelled) return;
      cancelled = true;
      stop(const Duration(seconds: 5));
    }

    if (timeout != null) {
      timeoutTimer = Timer(timeout, () {
        if (finished || cancelled) return;
        timedOut = true;
        stop(const Duration(seconds: 3));
      });
    }

    final stdoutLines = process.stdout
        .transform(utf8.decoder)
        .transform(const LineSplitter())
        .listen((line) {
      outBuffer.add(line);
      onLine?.call(LogLine(line, stream: 'stdout'));
    }, onError: (_) {});
    final stdoutDone = stdoutLines.asFuture<void>();

    final stderrLines = process.stderr
        .transform(utf8.decoder)
        .transform(const LineSplitter())
        .listen((line) {
      errBuffer.add(line);
      onLine?.call(LogLine(line, stream: 'stderr'));
    }, onError: (_) {});
    final stderrDone = stderrLines.asFuture<void>();

    final outcome = () async {
      final exitCode = await process.exitCode;
      await Future.any<void>([
        Future.wait<void>([stdoutDone.catchError((_) {}), stderrDone.catchError((_) {})]),
        abandoned.future,
      ]);
      finished = true;
      unawaited(stdoutLines.cancel());
      unawaited(stderrLines.cancel());
      giveUp?.cancel();
      stopwatch.stop();
      timeoutTimer?.cancel();
      hardKill?.cancel();
      return ProcessOutcome(
        exitCode: exitCode,
        stdout: outBuffer.text,
        stderr: errBuffer.text,
        timedOut: timedOut,
        cancelled: cancelled,
        duration: stopwatch.elapsed,
      );
    }();

    return ProcessHandle(pid: process.pid, outcome: outcome, cancel: cancel);
  }

  static Future<ProcessOutcome> run(
    String executable,
    List<String> arguments, {
    String? workingDirectory,
    Map<String, String>? extraEnvironment,
    void Function(LogLine line)? onLine,
    Duration? timeout,
  }) async {
    final handle = await start(
      executable,
      arguments,
      workingDirectory: workingDirectory,
      extraEnvironment: extraEnvironment,
      onLine: onLine,
      timeout: timeout,
    );
    return handle.outcome;
  }

  /// Build daemons that later and parallel builds reuse. They drop a build by
  /// themselves once its client is gone.
  static final RegExp _sharedDaemon = RegExp(r'\b(GradleDaemon|KotlinCompileDaemon)\b');

  static final RegExp _psLine = RegExp(r'^\s*(\d+)\s+(\d+)\s+(.*)$');

  /// Every process below [roots], however deep, leaving out shared daemons.
  static Future<Set<int>> _descendants(Set<int> roots) async {
    final children = <int, List<int>>{};
    try {
      final result = await Process.run(
        '/bin/ps',
        ['-A', '-ww', '-o', 'pid=,ppid=,command='],
        stdoutEncoding: latin1,
      );
      for (final line in LineSplitter.split(result.stdout as String)) {
        final match = _psLine.firstMatch(line);
        if (match == null || _sharedDaemon.hasMatch(match[3]!)) continue;
        children.putIfAbsent(int.parse(match[2]!), () => []).add(int.parse(match[1]!));
      }
    } catch (_) {}
    final found = <int>{};
    final queue = [...roots];
    while (queue.isNotEmpty) {
      for (final child in children[queue.removeLast()] ?? const <int>[]) {
        if (found.add(child)) queue.add(child);
      }
    }
    return found;
  }

  static String? _resolveExecutable(String executable, Map<String, String> env) {
    if (executable.contains('/')) {
      return FileStat.statSync(executable).type == FileSystemEntityType.file ? executable : null;
    }
    for (final dir in (env['PATH'] ?? '').split(':')) {
      if (dir.isEmpty) continue;
      final candidate = '$dir/$executable';
      if (FileStat.statSync(candidate).type == FileSystemEntityType.file) {
        return candidate;
      }
    }
    return null;
  }
}
