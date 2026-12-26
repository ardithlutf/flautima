import 'dart:io';

import '../core/app_paths.dart';
import '../models/scheduled_job.dart';
import 'log_service.dart';
import 'process_runner.dart';
import 'shell_env.dart';

class LaunchdException implements Exception {
  final String message;
  LaunchdException(this.message);

  @override
  String toString() => message;
}

/// Registers scheduled jobs as macOS LaunchAgents
/// (`~/Library/LaunchAgents/com.flautima.job.<uuid>.plist`).
class LaunchdService {
  static int? _uid;

  static Future<int> userId() async {
    if (_uid != null) return _uid!;
    try {
      final result = await Process.run('/usr/bin/id', ['-u']);
      final value = int.tryParse(result.stdout.toString().trim());
      if (value != null) {
        _uid = value;
        return value;
      }
    } catch (_) {}
    return 501;
  }

  static String plistPath(ScheduledJob job) => AppPaths.jobPlistPath(job.launchAgentLabel);

  static String stdoutLogPath(ScheduledJob job) =>
      '${AppPaths.jobLogDir(job.id)}/${LogService.jobPlistStdoutName}';

  /// Builds the LaunchAgent plist. Secrets are never written here: the agent
  /// only receives the job id, HOME and PATH and reads credentials from the
  /// Keychain at runtime.
  static String buildPlist({
    required ScheduledJob job,
    required String executablePath,
    required String pathEnv,
    required String home,
  }) {
    final buffer = StringBuffer()
      ..writeln('<?xml version="1.0" encoding="UTF-8"?>')
      ..writeln('<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">')
      ..writeln('<plist version="1.0">')
      ..writeln('<dict>')
      ..writeln('  <key>Label</key>')
      ..writeln('  <string>${_escape(job.launchAgentLabel)}</string>')
      ..writeln('  <key>ProgramArguments</key>')
      ..writeln('  <array>')
      ..writeln('    <string>${_escape(executablePath)}</string>')
      ..writeln('    <string>--flautima-job</string>')
      ..writeln('    <string>${_escape(job.id)}</string>')
      ..writeln('  </array>')
      ..writeln('  <key>EnvironmentVariables</key>')
      ..writeln('  <dict>')
      ..writeln('    <key>FLAUTIMA_JOB_ID</key>')
      ..writeln('    <string>${_escape(job.id)}</string>')
      ..writeln('    <key>HOME</key>')
      ..writeln('    <string>${_escape(home)}</string>')
      ..writeln('    <key>PATH</key>')
      ..writeln('    <string>${_escape(pathEnv)}</string>')
      ..writeln('  </dict>')
      ..writeln('  <key>RunAtLoad</key>')
      ..writeln('  <false/>')
      ..writeln('  <key>KeepAlive</key>')
      ..writeln('  <false/>')
      ..writeln('  <key>ProcessType</key>')
      ..writeln('  <string>Interactive</string>')
      ..writeln('  <key>LimitLoadToSessionType</key>')
      ..writeln('  <string>Aqua</string>')
      ..writeln('  <key>StandardOutPath</key>')
      ..writeln('  <string>${_escape(stdoutLogPath(job))}</string>')
      ..writeln('  <key>StandardErrorPath</key>')
      ..writeln('  <string>${_escape(stdoutLogPath(job))}</string>')
      ..writeln('  <key>StartCalendarInterval</key>')
      ..writeln('  <dict>');
    for (final entry in calendarEntries(job)) {
      buffer
        ..writeln('    <key>${entry.key}</key>')
        ..writeln('    <integer>${entry.value}</integer>');
    }
    buffer
      ..writeln('  </dict>')
      ..writeln('</dict>')
      ..writeln('</plist>');
    return buffer.toString();
  }

  /// Maps the job schedule to launchd `StartCalendarInterval` keys.
  static List<MapEntry<String, int>> calendarEntries(ScheduledJob job) {
    final spec = job.cronOrCalendarSpec;
    final entries = <MapEntry<String, int>>[];
    if (job.scheduleType == ScheduleType.oneoff) {
      entries.add(MapEntry('Month', spec['month'] ?? 1));
      entries.add(MapEntry('Day', spec['day'] ?? 1));
    } else if (spec['weekday'] != null) {
      entries.add(MapEntry('Weekday', spec['weekday']!));
    }
    entries.add(MapEntry('Hour', spec['hour'] ?? 9));
    entries.add(MapEntry('Minute', spec['minute'] ?? 0));
    return entries;
  }

  /// Writes the plist and bootstraps it into the user's `gui/<uid>` domain.
  static Future<void> install(ScheduledJob job, {String? executablePath}) async {
    final plist = File(plistPath(job));
    await plist.parent.create(recursive: true);
    await Directory(AppPaths.jobLogDir(job.id)).create(recursive: true);
    final env = await ShellEnvironment.resolve();
    final xml = buildPlist(
      job: job,
      executablePath: executablePath ?? Platform.resolvedExecutable,
      pathEnv: env['PATH'] ?? '/usr/bin:/bin:/usr/sbin:/sbin',
      home: AppPaths.home,
    );
    await plist.writeAsString(xml, flush: true);

    final lint = await ProcessRunner.run(
      '/usr/bin/plutil',
      ['-lint', plist.path],
      timeout: const Duration(seconds: 10),
    );
    if (!lint.success) {
      throw LaunchdException('Generated launchd plist is invalid: ${lint.output}');
    }

    await bootout(job.launchAgentLabel);
    final uid = await userId();
    var result = await ProcessRunner.run(
      '/bin/launchctl',
      ['bootstrap', 'gui/$uid', plist.path],
      timeout: const Duration(seconds: 20),
    );
    if (!result.success) {
      // A previous bootout can take a moment to settle; retry once.
      await Future<void>.delayed(const Duration(milliseconds: 500));
      result = await ProcessRunner.run(
        '/bin/launchctl',
        ['bootstrap', 'gui/$uid', plist.path],
        timeout: const Duration(seconds: 20),
      );
      if (!result.success) {
        throw LaunchdException('launchctl bootstrap failed: ${result.output}');
      }
    }
  }

  static Future<void> uninstall(ScheduledJob job) async {
    await bootout(job.launchAgentLabel);
    final plist = File(plistPath(job));
    try {
      if (await plist.exists()) await plist.delete();
    } catch (_) {}
  }

  static Future<void> bootout(String label) async {
    final uid = await userId();
    await ProcessRunner.run(
      '/bin/launchctl',
      ['bootout', 'gui/$uid/$label'],
      timeout: const Duration(seconds: 15),
    );
  }

  static Future<bool> isLoaded(String label) async {
    final uid = await userId();
    final result = await ProcessRunner.run(
      '/bin/launchctl',
      ['print', 'gui/$uid/$label'],
      timeout: const Duration(seconds: 10),
    );
    return result.success;
  }

  static String _escape(String value) => value
      .replaceAll('&', '&amp;')
      .replaceAll('<', '&lt;')
      .replaceAll('>', '&gt;')
      .replaceAll('"', '&quot;')
      .replaceAll("'", '&apos;');
}
