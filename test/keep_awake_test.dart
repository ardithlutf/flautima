import 'dart:io';

import 'package:flautima/services/keep_awake.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('overlapping runs share one caffeinate that ends after the last', () async {
    final spawned = <Process>[];
    final arguments = <List<String>>[];
    final keepAwake = KeepAwake(
      ownerPid: 4242,
      spawn: (args) async {
        arguments.add(args);
        final process = await Process.start('/bin/sleep', ['30']);
        spawned.add(process);
        return process;
      },
    );

    final first = keepAwake.hold();
    final second = keepAwake.hold();
    await first();
    await first(); // Releasing twice must not release the other run's hold.
    expect(arguments.single, ['-i', '-s', '-w', '4242']);
    await Future<void>.delayed(const Duration(milliseconds: 300));
    var ended = false;
    spawned.single.exitCode.then((_) => ended = true);
    await Future<void>.delayed(const Duration(milliseconds: 200));
    expect(ended, isFalse);

    await second();
    await spawned.single.exitCode.timeout(const Duration(seconds: 5));

    await keepAwake.hold()();
    expect(arguments, hasLength(2));
  }, skip: !Platform.isMacOS);

  test('caffeinate ends by itself when the app process dies', () async {
    final app = await Process.start('/bin/sleep', ['30']);
    Process? caffeinate;
    final keepAwake = KeepAwake(
      ownerPid: app.pid,
      spawn: (args) async => caffeinate = await Process.start('/usr/bin/caffeinate', args),
    );
    keepAwake.hold(); // Never released, as after a crash.
    await Future<void>.delayed(const Duration(milliseconds: 500));

    app.kill(ProcessSignal.sigkill);

    await caffeinate!.exitCode.timeout(const Duration(seconds: 10));
  }, skip: !Platform.isMacOS);
}
