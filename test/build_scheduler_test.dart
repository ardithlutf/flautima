import 'dart:io';

import 'package:flautima/models/project_config.dart';
import 'package:flautima/services/build_scheduler.dart';
import 'package:flautima/services/build_service.dart';
import 'package:flautima/services/project_lock.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  late Directory temp;
  var battery = false;

  setUp(() {
    temp = Directory.systemTemp.createTempSync('flautima_scheduler_');
    battery = false;
  });
  tearDown(() => temp.deleteSync(recursive: true));

  ProjectConfig project(String id, {String pubspec = 'name: demo\n'}) {
    File('${temp.path}/code/$id/pubspec.yaml')
      ..createSync(recursive: true)
      ..writeAsStringSync(pubspec);
    return ProjectConfig(id: id, name: id, path: '${temp.path}/code/$id', environments: const []);
  }

  BuildScheduler scheduler() => BuildScheduler(
        locksDir: '${temp.path}/locks',
        workspacesRoot: '${temp.path}/workspaces',
        onBattery: () async => battery,
        poll: const Duration(milliseconds: 20),
        cancelSettle: const Duration(milliseconds: 300),
      );

  Future<void> settle() => Future<void>.delayed(const Duration(milliseconds: 150));

  /// Starts an acquire and records the order in which leases arrive.
  Future<BuildLease> ask(
    BuildScheduler s,
    ProjectConfig p,
    List<String> order, {
    int limit = 2,
    bool saveBattery = false,
    RunControl? control,
    String? name,
    void Function(String message)? onMessage,
  }) {
    return s.acquire(
      project: p,
      owner: name ?? p.id,
      limit: () => limit,
      oneOnBattery: () => saveBattery,
      control: control,
      onMessage: onMessage,
    )..then((_) => order.add(name ?? p.id), onError: (_) {});
  }

  test('keeps to the limit and starts queued builds in order', () async {
    final s = scheduler();
    final order = <String>[];
    final a = ask(s, project('a'), order, limit: 1);
    final b = ask(s, project('b'), order, limit: 1);
    final c = ask(s, project('c'), order, limit: 1);
    await settle();
    expect(order, ['a']);

    await (await a).release();
    await settle();
    expect(order, ['a', 'b']);

    await (await b).release();
    await (await c).release();
    expect(order, ['a', 'b', 'c']);
  });

  test('the queue follows the order of asking, not of reading pubspecs', () async {
    final s = scheduler();
    final order = <String>[];
    // Takes far longer to read than the one asked for after it.
    final filler = '# filler\n' * 1000000;
    final slow = project('slow', pubspec: filler);
    File('${slow.path}/pubspec_overrides.yaml').writeAsStringSync(filler);
    final a = ask(s, slow, order, limit: 1);
    final b = ask(s, project('quick'), order, limit: 1);

    await Future.any([a, b]);
    expect(order, ['slow']);

    await (await a).release();
    await (await b).release();
    expect(order, ['slow', 'quick']);
  });

  test('a second build of a project gets its own copy', () async {
    final s = scheduler();
    final p = project('a');
    final first = await ask(s, p, []);
    final second = await ask(s, p, []);

    expect(first.isolated, isFalse);
    expect(first.project.path, p.path);
    expect(second.isolated, isTrue);
    expect(second.project.path, isNot(p.path));
    expect(second.project.id, p.id);
    expect(File('${second.project.path}/pubspec.yaml').existsSync(), isTrue);

    await second.release();
    expect(Directory(second.project.path).existsSync(), isFalse);
    await first.release();
  });

  test('a build that cannot be copied does not hold up other projects', () async {
    final s = scheduler();
    final order = <String>[];
    final messages = <String>[];
    final member = project('member', pubspec: 'name: m\nresolution: workspace\n');
    final first = await ask(s, member, order, limit: 3, name: 'first');
    final second = ask(s, member, order, limit: 3, name: 'second', onMessage: messages.add);
    final other = ask(s, project('other'), order, limit: 3, name: 'other');
    await settle();

    expect(order, ['first', 'other']);
    expect(messages.single, contains('cannot be copied'));

    await first.release();
    final lease = await second;
    expect(lease.isolated, isFalse);
    await lease.release();
    await (await other).release();
  });

  test('output written just after a cancel is removed with the copy', () async {
    final s = scheduler();
    final p = project('a');
    final first = await ask(s, p, []);
    final control = RunControl();
    final copy = await ask(s, p, [], control: control);

    control.cancel();
    final released = copy.release();
    await Future<void>.delayed(const Duration(milliseconds: 100));
    // As a build daemon does while it winds down.
    File('${copy.project.path}/build/late.txt')
      ..createSync(recursive: true)
      ..writeAsStringSync('x');
    await released;

    expect(Directory(copy.project.path).existsSync(), isFalse);
    await first.release();
  });

  test('cancelling a queued build starts nothing and holds nothing', () async {
    final s = scheduler();
    final first = await ask(s, project('a'), [], limit: 1);
    final control = RunControl();
    final queued = ask(s, project('b'), [], limit: 1, control: control);
    final cancelled = expectLater(queued, throwsA(isA<BuildCancelled>()));
    await settle();

    control.cancel();
    await cancelled;
    await first.release();

    expect(await ProjectLock.inspect('b', locksDir: '${temp.path}/locks'), isNull);
    expect(await ProjectLock.inspect('build-slot-0', locksDir: '${temp.path}/locks'), isNull);
  });

  test('the limit is shared between separate schedulers', () async {
    final order = <String>[];
    final first = await ask(scheduler(), project('a'), order, limit: 1);
    final second = ask(scheduler(), project('b'), order, limit: 1);
    await settle();
    expect(order, ['a']);

    await first.release();
    await (await second).release();
  });

  test('on battery a second build waits until power returns', () async {
    battery = true;
    final s = scheduler();
    final order = <String>[];
    final messages = <String>[];
    final first = await ask(s, project('a'), order, saveBattery: true);
    final second = ask(s, project('b'), order, saveBattery: true, onMessage: messages.add);
    await settle();
    expect(order, ['a']);
    expect(messages.single, contains('battery'));

    battery = false;
    await settle();
    expect(order, ['a', 'b']);
    await first.release();
    await (await second).release();
  });

  test('a zero wait still starts a build when there is room', () async {
    final s = scheduler();
    final lease = await s.acquire(
      project: project('a'),
      owner: 'job',
      limit: () => 1,
      maxWait: Duration.zero,
    );
    await expectLater(
      s.acquire(project: project('b'), owner: 'job', limit: () => 1, maxWait: Duration.zero),
      throwsA(isA<ProjectLockException>()),
    );
    await lease.release();
  });

  test('reads the power source from pmset', () {
    expect(PowerSource.isBattery("Now drawing from 'Battery Power'\n"), isTrue);
    expect(PowerSource.isBattery("Now drawing from 'AC Power'\n"), isFalse);
  });
}
