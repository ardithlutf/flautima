import 'dart:io';

import 'package:flautima/core/app_paths.dart';
import 'package:flautima/services/log_service.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('LogService.maskSecrets', () {
    test('replaces known secret values', () {
      final masked = LogService.maskSecrets(
        'export PLAY_KEY="abc123SECRET" done',
        ['abc123SECRET'],
      );
      expect(masked, 'export PLAY_KEY="••••••" done');
      expect(masked, isNot(contains('abc123SECRET')));
    });

    test('ignores trivially short secrets', () {
      expect(LogService.maskSecrets('value is abc', ['abc']), 'value is abc');
    });

    test('masks escaped multi-line secrets', () {
      const secret = 'line1\nline2\nline3';
      final masked = LogService.maskSecrets('raw=$secret|escaped=${'line1\\nline2\\nline3'}', [secret]);
      expect(masked, isNot(contains('line1')));
    });

    test('masks key=value secret patterns', () {
      expect(LogService.maskSecrets('password=hunter2 token: abc.def', []),
          'password=•••••• token: ••••••');
      expect(LogService.maskSecrets('API_KEY = "xyz"', []), 'API_KEY = ••••••');
      expect(LogService.maskSecrets('private_key: -----BEGIN', []), 'private_key: ••••••');
    });

    test('leaves harmless lines untouched', () {
      expect(LogService.maskSecrets('Running Gradle task assembleRelease...', []),
          'Running Gradle task assembleRelease...');
    });
  });

  group('log files', () {
    late Directory temp;

    setUp(() async {
      temp = await Directory.systemTemp.createTemp('flautima_logs_');
      AppPaths.homeOverride = temp.path;
    });

    tearDown(() async {
      AppPaths.homeOverride = null;
      if (await temp.exists()) await temp.delete(recursive: true);
    });

    test('createJobLog writes masked lines and strips CR', () async {
      final session = await LogService.createJobLog('job-1', secrets: ['supersecret']);
      session.write('token=supersecret\r');
      session.write('plain line');
      await session.close();

      expect(session.file.path, startsWith('${temp.path}/Library/Logs/Flautima/jobs/job-1/'));
      final content = session.file.readAsStringSync();
      expect(content, contains('token=••••••'));
      expect(content, contains('plain line'));
      expect(content, isNot(contains('supersecret')));
      expect(content, isNot(contains('\r')));
    });

    test('createBuildLog uses builds/<runId>.log', () async {
      final session = await LogService.createBuildLog('run-42');
      session.write('hello');
      await session.close();
      expect(session.file.path, '${temp.path}/Library/Logs/Flautima/builds/run-42.log');
      expect(session.file.readAsStringSync(), contains('hello'));
    });

    test('rotateJobLogs keeps the newest N logs', () async {
      for (var i = 1; i <= 5; i++) {
        final session = await LogService.createJobLog(
          'job-1',
          timestamp: DateTime(2026, 1, i, 9, 0, 0),
        );
        session.write('run $i');
        await session.close();
      }
      expect(await LogService.listJobLogs('job-1'), hasLength(5));

      await LogService.rotateJobLogs('job-1', keep: 2);
      final remaining = await LogService.listJobLogs('job-1');
      expect(remaining, hasLength(2));
      // Newest first.
      expect(remaining.first.uri.pathSegments.last, '${LogService.fileStamp(DateTime(2026, 1, 5, 9))}.log');
      expect(remaining.last.uri.pathSegments.last, '${LogService.fileStamp(DateTime(2026, 1, 4, 9))}.log');
    });

    test('listJobLogs excludes launchd stdout capture files', () async {
      final dir = Directory(AppPaths.jobLogDir('job-1'))..createSync(recursive: true);
      File('${dir.path}/${LogService.jobPlistStdoutName}').writeAsStringSync('launchd');
      File('${dir.path}/20260101-090000.log').writeAsStringSync('run');
      File('${dir.path}/notes.txt').writeAsStringSync('ignore');

      final logs = await LogService.listJobLogs('job-1');
      expect(logs, hasLength(1));
      expect(logs.single.path.endsWith('20260101-090000.log'), isTrue);
    });

    test('listJobLogs returns an empty list for unknown jobs', () async {
      expect(await LogService.listJobLogs('nope'), isEmpty);
    });

    test('readLog truncates very long files keeping head and tail', () async {
      final dir = Directory(AppPaths.jobLogDir('job-1'))..createSync(recursive: true);
      final file = File('${dir.path}/big.log');
      final lines = List.generate(120, (i) => 'line $i');
      file.writeAsStringSync(lines.join('\n'));

      final full = await LogService.readLog(file, maxLines: 500);
      expect(full.split('\n'), hasLength(120));

      final truncated = await LogService.readLog(file, maxLines: 40);
      final out = truncated.split('\n');
      expect(out, hasLength(40));
      expect(out.first, 'line 0');
      expect(out.last, 'line 119');
      expect(truncated, contains('lines omitted'));
    });

    test('readLog returns empty string for missing files', () async {
      expect(await LogService.readLog(File('${temp.path}/missing.log')), '');
    });
  });
}
