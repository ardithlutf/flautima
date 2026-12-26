import 'dart:convert';
import 'dart:io';

import 'package:flautima/services/project_lock.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  late Directory temp;
  late String locksDir;

  setUp(() async {
    temp = await Directory.systemTemp.createTemp('flautima_lock_');
    locksDir = '${temp.path}/locks';
  });

  tearDown(() async {
    if (await temp.exists()) await temp.delete(recursive: true);
  });

  test('acquire writes pid/owner metadata and release removes the file', () async {
    final lock = await ProjectLock.acquire('p1', owner: 'Dashboard build', locksDir: locksDir);
    expect(lock.processId, pid);
    expect(lock.owner, 'Dashboard build');

    final file = ProjectLock.lockFileFor('p1', locksDir: locksDir);
    expect(file.existsSync(), isTrue);
    final decoded = jsonDecode(file.readAsStringSync()) as Map<String, dynamic>;
    expect(decoded['pid'], pid);
    expect(decoded['owner'], 'Dashboard build');
    expect(decoded['acquiredAt'], isA<String>());

    final info = await ProjectLock.inspect('p1', locksDir: locksDir);
    expect(info?.pid, pid);

    await lock.release();
    expect(file.existsSync(), isFalse);
    expect(await ProjectLock.inspect('p1', locksDir: locksDir), isNull);
  });

  test('a live holder blocks a second acquire when wait is zero', () async {
    final lock = await ProjectLock.acquire('p1', owner: 'first', locksDir: locksDir);
    addTearDown(lock.release);

    await expectLater(
      ProjectLock.acquire('p1', owner: 'second', locksDir: locksDir),
      throwsA(isA<ProjectLockException>()),
    );
  });

  test('locks are per project', () async {
    final a = await ProjectLock.acquire('p1', owner: 'a', locksDir: locksDir);
    final b = await ProjectLock.acquire('p2', owner: 'b', locksDir: locksDir);
    addTearDown(a.release);
    addTearDown(b.release);
    expect(ProjectLock.lockFileFor('p1', locksDir: locksDir).existsSync(), isTrue);
    expect(ProjectLock.lockFileFor('p2', locksDir: locksDir).existsSync(), isTrue);
  });

  test('a stale lock from a dead process is reclaimed', () async {
    Directory(locksDir).createSync(recursive: true);
    final file = ProjectLock.lockFileFor('p1', locksDir: locksDir);
    // pid 0 is never alive; inspect treats it as stale.
    file.writeAsStringSync(jsonEncode({'pid': -1, 'owner': 'crashed', 'acquiredAt': ''}));

    expect(await ProjectLock.inspect('p1', locksDir: locksDir), isNull);

    final lock = await ProjectLock.acquire('p1', owner: 'recovered', locksDir: locksDir);
    addTearDown(lock.release);
    final decoded = jsonDecode(file.readAsStringSync()) as Map<String, dynamic>;
    expect(decoded['owner'], 'recovered');
    expect(decoded['pid'], pid);
  });

  test('garbage lock files are treated as unlocked', () async {
    Directory(locksDir).createSync(recursive: true);
    ProjectLock.lockFileFor('p1', locksDir: locksDir).writeAsStringSync('not json');
    expect(await ProjectLock.inspect('p1', locksDir: locksDir), isNull);

    final lock = await ProjectLock.acquire('p1', owner: 'fresh', locksDir: locksDir);
    addTearDown(lock.release);
    expect(lock.owner, 'fresh');
  });

  test('release is idempotent and never removes another holder lock', () async {
    final lock = await ProjectLock.acquire('p1', owner: 'first', locksDir: locksDir);
    final file = ProjectLock.lockFileFor('p1', locksDir: locksDir);
    // Simulate another process having taken over the lock.
    file.writeAsStringSync(jsonEncode({'pid': 1, 'owner': 'other', 'acquiredAt': ''}));
    await lock.release();
    await lock.release();
    expect(file.existsSync(), isTrue);
    expect(jsonDecode(file.readAsStringSync())['owner'], 'other');
  });

  test('many callers at once get exactly one holder', () async {
    final results = await Future.wait([
      for (var i = 0; i < 25; i++) ProjectLock.tryAcquire('p1', owner: 'caller $i', locksDir: locksDir),
    ]);
    expect(results.whereType<ProjectLock>(), hasLength(1));
  });
}
