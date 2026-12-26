import 'dart:io';

typedef CaffeinateSpawner = Future<Process> Function(List<String> arguments);

/// One `caffeinate` shared by every running build.
///
/// It watches Flautima's own process (`-w`), so macOS ends it even when the app
/// is quit, crashes or is stopped mid-build.
class KeepAwake {
  KeepAwake({CaffeinateSpawner? spawn, int? ownerPid})
      : _spawn = spawn ?? ((arguments) => Process.start('/usr/bin/caffeinate', arguments)),
        _ownerPid = ownerPid ?? pid;

  static final KeepAwake shared = KeepAwake();

  final CaffeinateSpawner _spawn;
  final int _ownerPid;
  int _holders = 0;
  Future<Process?>? _process;

  /// Keeps the Mac awake until the returned callback is called.
  Future<void> Function() hold() {
    _holders++;
    _process ??= _start();
    var released = false;
    return () async {
      if (released) return;
      released = true;
      if (--_holders > 0) return;
      final process = _process;
      _process = null;
      (await process)?.kill();
    };
  }

  Future<Process?> _start() async {
    if (!Platform.isMacOS) return null;
    try {
      return await _spawn(['-i', '-s', '-w', '$_ownerPid']);
    } catch (_) {
      return null;
    }
  }
}
