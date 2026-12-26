import 'dart:async';
import 'dart:io';
import 'dart:isolate';

import '../core/app_paths.dart';

/// An open log file that masks secrets before writing.
class LogSession {
  LogSession._(this.file, this._sink, this._secrets);

  final File file;
  final IOSink _sink;
  final List<String> _secrets;

  void write(String line) {
    if (line.contains('\r')) {
      line = line.replaceAll('\r', '');
    }
    _sink.writeln(LogService.maskSecrets(line, _secrets));
  }

  Future<void> close() async {
    try {
      await _sink.flush();
    } catch (_) {}
    try {
      await _sink.close();
    } catch (_) {}
  }
}

/// Structured logs under `~/Library/Logs/Flautima/` with rotation.
class LogService {
  static const String jobPlistStdoutName = 'launchd.out.log';

  static final RegExp _secretPattern = RegExp(
    r'\b(password|passwd|secret|token|api[_-]?key|private[_-]?key)\b(\s*[:=]\s*)("[^"]*"|\S+)',
    caseSensitive: false,
  );

  /// Removes known secret values and common `key=value` secret patterns.
  static String maskSecrets(String line, Iterable<String> secrets) {
    var masked = line;
    for (final secret in secrets) {
      if (secret.trim().length < 4) continue;
      masked = masked.replaceAll(secret, '••••••');
      final escaped = secret.replaceAll('\n', '\\n');
      if (escaped != secret) masked = masked.replaceAll(escaped, '••••••');
    }
    masked = masked.replaceAllMapped(_secretPattern, (match) {
      return '${match.group(1)}${match.group(2)}••••••';
    });
    return masked;
  }

  /// Creates `~/Library/Logs/Flautima/jobs/<jobId>/<timestamp>.log`.
  static Future<LogSession> createJobLog(
    String jobId, {
    DateTime? timestamp,
    List<String> secrets = const [],
  }) async {
    final dir = Directory(AppPaths.jobLogDir(jobId));
    if (!await dir.exists()) await dir.create(recursive: true);
    final file = File('${dir.path}/${fileStamp(timestamp ?? DateTime.now())}.log');
    return LogSession._(file, file.openWrite(mode: FileMode.append), secrets);
  }

  /// Creates `~/Library/Logs/Flautima/builds/<runId>.log`.
  static Future<LogSession> createBuildLog(String runId, {List<String> secrets = const []}) async {
    final dir = Directory(AppPaths.buildsLogsDir);
    if (!await dir.exists()) await dir.create(recursive: true);
    final file = File(AppPaths.buildLogFile(runId));
    return LogSession._(file, file.openWrite(mode: FileMode.append), secrets);
  }

  /// Keeps the latest [keep] per-job run logs and deletes the rest.
  static Future<void> rotateJobLogs(String jobId, {int keep = 30}) async {
    final logs = await listJobLogs(jobId);
    for (final file in logs.skip(keep)) {
      try {
        await file.delete();
      } catch (_) {}
    }
  }

  /// Newest first; excludes launchd's own stdout capture file.
  static Future<List<File>> listJobLogs(String jobId) async {
    final dir = Directory(AppPaths.jobLogDir(jobId));
    if (!await dir.exists()) return [];
    final files = await dir
        .list()
        .where((entity) =>
            entity is File &&
            entity.path.endsWith('.log') &&
            !entity.path.endsWith(jobPlistStdoutName))
        .cast<File>()
        .toList();
    files.sort((a, b) => b.path.compareTo(a.path));
    return files;
  }

  /// Reads a log file, keeping the head and tail when it is very long.
  static Future<String> readLog(File file, {int maxLines = 4000}) async {
    try {
      if (!await file.exists()) return '';
      final lines = await file.readAsLines();
      if (lines.length <= maxLines) return lines.join('\n');
      if (maxLines < 3) return lines.sublist(lines.length - maxLines).join('\n');
      final head = maxLines >= 250 ? 200 : maxLines ~/ 5;
      final tailCount = maxLines - head - 1;
      return [
        ...lines.sublist(0, head),
        '... ${lines.length - maxLines} lines omitted ...',
        ...lines.sublist(lines.length - tailCount),
      ].join('\n');
    } catch (_) {
      return '';
    }
  }

  /// [readLog] split into lines, off the UI thread.
  static Future<List<String>> readLogLines(String path) =>
      Isolate.run(() async => (await readLog(File(path))).split('\n'));

  static String fileStamp(DateTime timestamp) {
    final d = timestamp;
    String p(int v) => v.toString().padLeft(2, '0');
    return '${d.year}${p(d.month)}${p(d.day)}-${p(d.hour)}${p(d.minute)}${p(d.second)}';
  }
}
