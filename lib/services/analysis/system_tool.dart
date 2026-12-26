import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

/// Runs one of macOS's own tools, feeding [input] to it and returning what it
/// prints. Nothing is written to disk.
Future<Uint8List> runSystemTool(String executable, List<String> arguments, List<int> input) async {
  final process = await Process.start(executable, arguments);
  final output = process.stdout.fold<BytesBuilder>(BytesBuilder(), (all, part) => all..add(part));
  final errors = process.stderr.drain<void>();
  unawaited(process.stdin.done.catchError((_) {}));
  try {
    process.stdin.add(input);
    await process.stdin.close();
  } catch (_) {
    // It stopped reading early; the exit code says whether that matters.
  }
  final code = await process.exitCode.timeout(
    const Duration(seconds: 30),
    onTimeout: () {
      process.kill(ProcessSignal.sigkill);
      return -1;
    },
  );
  final bytes = (await output).takeBytes();
  await errors;
  if (code != 0) throw ProcessException(executable, arguments, 'Exit code $code', code);
  return bytes;
}
