import 'dart:io';

import 'package:flautima/core/app_paths.dart';
import 'package:flautima/models/scheduled_job.dart';
import 'package:flautima/services/launchd_service.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  late Directory temp;

  setUp(() async {
    temp = await Directory.systemTemp.createTemp('flautima_launchd_');
    AppPaths.homeOverride = temp.path;
  });

  tearDown(() async {
    AppPaths.homeOverride = null;
    if (await temp.exists()) await temp.delete(recursive: true);
  });

  ScheduledJob dailyJob({int hour = 6, int minute = 30}) => ScheduledJob(
        id: 'job-1',
        projectId: 'p1',
        environmentId: 'staging',
        scheduleType: ScheduleType.calendar,
        cronOrCalendarSpec: {'hour': hour, 'minute': minute},
        launchAgentLabel: ScheduledJob.labelFor('job-1'),
      );

  test('calendarEntries maps calendar jobs to hour + minute', () {
    final entries = LaunchdService.calendarEntries(dailyJob());
    expect(entries.map((e) => e.key), ['Hour', 'Minute']);
    expect(entries.map((e) => e.value), [6, 30]);
  });

  test('calendarEntries maps weekly jobs with a weekday', () {
    final job = ScheduledJob(
      id: 'job-2',
      projectId: 'p1',
      environmentId: 'staging',
      scheduleType: ScheduleType.calendar,
      cronOrCalendarSpec: {'weekday': 3, 'hour': 4, 'minute': 15},
      launchAgentLabel: ScheduledJob.labelFor('job-2'),
    );
    final entries = LaunchdService.calendarEntries(job);
    expect(entries.map((e) => e.key), ['Weekday', 'Hour', 'Minute']);
    expect(entries.map((e) => e.value), [3, 4, 15]);
  });

  test('calendarEntries maps one-off jobs to month/day/hour/minute', () {
    final job = ScheduledJob(
      id: 'job-3',
      projectId: 'p1',
      environmentId: 'production',
      scheduleType: ScheduleType.oneoff,
      cronOrCalendarSpec: {'year': 2026, 'month': 12, 'day': 31, 'hour': 23, 'minute': 55},
      launchAgentLabel: ScheduledJob.labelFor('job-3'),
    );
    final entries = LaunchdService.calendarEntries(job);
    expect(entries.map((e) => e.key), ['Month', 'Day', 'Hour', 'Minute']);
    expect(entries.map((e) => e.value), [12, 31, 23, 55]);
  });

  test('buildPlist passes only the job id, HOME and PATH', () {
    final job = dailyJob();
    final xml = LaunchdService.buildPlist(
      job: job,
      executablePath: '/Applications/Flautima.app/Contents/MacOS/Flautima',
      pathEnv: '/usr/local/bin:/usr/bin:/bin',
      home: '/Users/tester',
    );

    expect(xml, contains('<string>com.flautima.job.job-1</string>'));
    expect(xml, contains('<string>--flautima-job</string>'));
    expect(xml, contains('<string>job-1</string>'));
    expect(xml, contains('<key>HOME</key>'));
    expect(xml, contains('<string>/Users/tester</string>'));
    expect(xml, contains('/usr/local/bin:/usr/bin:/bin'));
    expect(xml, contains('<key>StartCalendarInterval</key>'));
    expect(xml, contains('<key>StandardOutPath</key>'));
    expect(xml, contains('launchd.out.log'));
    expect(xml, contains('<key>LimitLoadToSessionType</key>'));
    expect(xml, contains('<string>Aqua</string>'));

    // No credential material ever lands in the plist.
    expect(xml.toLowerCase(), isNot(contains('password')));
    expect(xml.toLowerCase(), isNot(contains('private_key')));
    expect(xml, isNot(contains('secret')));
  });

  test('plistPath lives under ~/Library/LaunchAgents', () {
    final job = dailyJob();
    expect(
      LaunchdService.plistPath(job),
      '${temp.path}/Library/LaunchAgents/com.flautima.job.job-1.plist',
    );
  });

  test('generated plist passes plutil -lint', () async {
    final job = dailyJob();
    final xml = LaunchdService.buildPlist(
      job: job,
      executablePath: '/Applications/Flautima.app/Contents/MacOS/Flautima',
      pathEnv: '/usr/bin:/bin',
      home: temp.path,
    );
    final file = File('${temp.path}/job.plist');
    await file.writeAsString(xml);
    final result = await Process.run('/usr/bin/plutil', ['-lint', file.path]);
    expect(result.exitCode, 0, reason: '${result.stdout}${result.stderr}');
  });

  test('xml metacharacters in paths are escaped', () async {
    final job = ScheduledJob(
      id: 'job-&1',
      projectId: 'p1',
      environmentId: 'staging',
      launchAgentLabel: ScheduledJob.labelFor('job-&1'),
    );
    final xml = LaunchdService.buildPlist(
      job: job,
      executablePath: '/Users/a&b/Flautima.app/Contents/MacOS/Flautima',
      pathEnv: '/usr/bin:/bin',
      home: temp.path,
    );
    expect(xml, contains('job-&amp;1'));
    expect(xml, contains('/Users/a&amp;b/Flautima.app'));

    final file = File('${temp.path}/escaped.plist');
    await file.writeAsString(xml);
    final result = await Process.run('/usr/bin/plutil', ['-lint', file.path]);
    expect(result.exitCode, 0, reason: '${result.stdout}${result.stderr}');
  });
}
