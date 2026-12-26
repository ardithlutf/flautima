import 'dart:io';

import 'package:flautima/services/process_runner.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  /// Runs [script], cancels it once it prints a pid and returns that pid.
  Future<int> cancelOnPid(String script, {required Duration within}) async {
    var pid = 0;
    final handle = await ProcessRunner.start(
      '/bin/sh',
      ['-c', script],
      onLine: (line) => pid = int.tryParse(line.text) ?? pid,
    );
    while (pid == 0) {
      await Future<void>.delayed(const Duration(milliseconds: 20));
    }
    handle.cancel();
    final outcome = await handle.outcome.timeout(within);
    expect(outcome.cancelled, isTrue);
    return pid;
  }

  Future<bool> alive(int pid) async => (await Process.run('/bin/ps', ['-p', '$pid'])).exitCode == 0;

  test('cancel stops grandchildren at once', () async {
    final pid = await cancelOnPid(
      r"sh -c 'sleep 30 & echo $!; wait'; true",
      within: const Duration(seconds: 3),
    );
    expect(await alive(pid), isFalse);
  });

  test('cancel force-kills a grandchild that ignores SIGTERM', () async {
    final pid = await cancelOnPid(
      r"""sh -c 'trap "" TERM; sleep 30 & echo $!; wait'; true""",
      within: const Duration(seconds: 10),
    );
    expect(await alive(pid), isFalse);
  });
}
