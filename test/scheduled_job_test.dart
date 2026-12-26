import 'package:flautima/models/build_options.dart';
import 'package:flautima/models/scheduled_job.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  ScheduledJob job({
    String type = ScheduleType.calendar,
    Map<String, int> spec = const {'hour': 9, 'minute': 0},
  }) =>
      ScheduledJob(
        id: 'job-1',
        projectId: 'p1',
        environmentId: 'staging',
        scheduleType: type,
        cronOrCalendarSpec: spec,
        launchAgentLabel: ScheduledJob.labelFor('job-1'),
      );

  group('nextRunAfter', () {
    test('daily schedule later today returns today', () {
      final next = job(spec: {'hour': 18, 'minute': 30}).nextRunAfter(DateTime(2026, 3, 10, 8, 0));
      expect(next, DateTime(2026, 3, 10, 18, 30));
    });

    test('daily schedule already passed rolls to tomorrow', () {
      final next = job(spec: {'hour': 9, 'minute': 0}).nextRunAfter(DateTime(2026, 3, 10, 9, 0));
      expect(next, DateTime(2026, 3, 11, 9, 0));
    });

    test('weekly schedule finds the next matching weekday', () {
      // 2026-03-10 is a Tuesday.
      final next = job(spec: {'weekday': 5, 'hour': 7, 'minute': 15})
          .nextRunAfter(DateTime(2026, 3, 10, 8, 0));
      expect(next!.weekday, DateTime.friday);
      expect(next, DateTime(2026, 3, 13, 7, 15));
    });

    test('weekday 7 is treated as Sunday', () {
      final next = job(spec: {'weekday': 7, 'hour': 6, 'minute': 0})
          .nextRunAfter(DateTime(2026, 3, 10, 8, 0));
      expect(next!.weekday, DateTime.sunday);
      expect(next, DateTime(2026, 3, 15, 6, 0));
    });

    test('weekly schedule on the same weekday later today stays today', () {
      final next = job(spec: {'weekday': 2, 'hour': 20, 'minute': 0})
          .nextRunAfter(DateTime(2026, 3, 10, 8, 0));
      expect(next, DateTime(2026, 3, 10, 20, 0));
    });

    test('one-off returns the exact timestamp when still in the future', () {
      final next = job(
        type: ScheduleType.oneoff,
        spec: {'year': 2026, 'month': 12, 'day': 24, 'hour': 5, 'minute': 45},
      ).nextRunAfter(DateTime(2026, 3, 10, 8, 0));
      expect(next, DateTime(2026, 12, 24, 5, 45));
    });

    test('one-off in the past returns null', () {
      final next = job(
        type: ScheduleType.oneoff,
        spec: {'year': 2026, 'month': 1, 'day': 1, 'hour': 5, 'minute': 0},
      ).nextRunAfter(DateTime(2026, 3, 10, 8, 0));
      expect(next, isNull);
    });
  });

  group('describeSchedule', () {
    test('daily, weekly and one-off phrasing', () {
      expect(job(spec: {'hour': 6, 'minute': 5}).describeSchedule(), 'Daily at 06:05');
      expect(job(spec: {'weekday': 1, 'hour': 9, 'minute': 0}).describeSchedule(), 'Every Monday at 09:00');
      expect(job(spec: {'weekday': 0, 'hour': 9, 'minute': 0}).describeSchedule(), 'Every Sunday at 09:00');
      expect(job(spec: {'weekday': 7, 'hour': 9, 'minute': 0}).describeSchedule(), 'Every Sunday at 09:00');
      expect(
        job(type: ScheduleType.oneoff, spec: {'year': 2026, 'month': 4, 'day': 9, 'hour': 3, 'minute': 0})
            .describeSchedule(),
        'Once on 2026-04-09 at 03:00',
      );
    });
  });

  group('serialization', () {
    test('create assigns an id and launch agent label', () {
      final created = ScheduledJob.create(
        projectId: 'p1',
        environmentId: 'production',
        scheduleType: ScheduleType.calendar,
        spec: {'hour': 3, 'minute': 0},
        buildOptions: const BuildOptions(obfuscate: true),
      );
      expect(created.id, isNotEmpty);
      expect(created.launchAgentLabel, 'com.flautima.job.${created.id}');
      expect(created.enabled, isTrue);
      expect(created.lastStatus, JobStatus.never);
      expect(created.buildOptions.obfuscate, isTrue);
    });

    test('fromJson/toJson round-trips and tolerates missing fields', () {
      final created = ScheduledJob.create(
        projectId: 'p1',
        environmentId: 'staging',
        scheduleType: ScheduleType.calendar,
        spec: {'weekday': 4, 'hour': 11, 'minute': 30},
      ).copyWith(lastStatus: JobStatus.failed, lastExitCode: 1, lastDurationMs: 120000);
      final restored = ScheduledJob.fromJson(created.toJson());
      expect(restored.id, created.id);
      expect(restored.projectId, 'p1');
      expect(restored.environmentId, 'staging');
      expect(restored.cronOrCalendarSpec, {'weekday': 4, 'hour': 11, 'minute': 30});
      expect(restored.launchAgentLabel, created.launchAgentLabel);
      expect(restored.lastStatus, JobStatus.failed);
      expect(restored.lastExitCode, 1);
      expect(restored.lastDurationMs, 120000);

      final sparse = ScheduledJob.fromJson({'projectId': 'p2'});
      expect(sparse.projectId, 'p2');
      expect(sparse.enabled, isTrue);
      expect(sparse.scheduleType, ScheduleType.calendar);
      expect(sparse.launchAgentLabel, 'com.flautima.job.${sparse.id}');
      expect(sparse.lastStatus, JobStatus.never);
    });

    test('copyWith normalizes an empty launch agent label', () {
      final patched = job().copyWith(enabled: false);
      expect(patched.enabled, isFalse);
      expect(patched.launchAgentLabel, 'com.flautima.job.job-1');
      expect(patched.scheduleType, ScheduleType.calendar);
    });
  });
}
