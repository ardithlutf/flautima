import 'dart:io';

import '../services/job_runner.dart';
import '../services/native_bridge.dart';

/// Entry point for launchd-fired jobs: no window, run the job, exit.
class HeadlessRunner {
  /// Returns the job id when this process was launched by a LaunchAgent.
  static Future<String?> detectJobId() async {
    final env = Platform.environment['FLAUTIMA_JOB_ID'];
    if (env != null && env.trim().isNotEmpty) return env.trim();
    try {
      final args = await NativeBridge.launchArguments();
      for (var i = 0; i < args.length; i++) {
        final arg = args[i];
        if (arg == '--flautima-job' && i + 1 < args.length) return args[i + 1];
        if (arg.startsWith('--flautima-job=')) {
          return arg.substring('--flautima-job='.length);
        }
      }
    } catch (_) {}
    return null;
  }

  /// Executes the job and returns the process exit code.
  static Future<int> runJob(String jobId) async {
    try {
      final outcome = await JobRunner.run(jobId, notify: true);
      if (outcome.success) return 0;
      return outcome.exitCode == 0 ? 1 : outcome.exitCode;
    } catch (error) {
      try {
        stderr.writeln('Flautima headless job $jobId failed: $error');
      } catch (_) {}
      return 1;
    }
  }
}
