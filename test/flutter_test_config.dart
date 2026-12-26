import 'dart:async';
import 'dart:io';

import 'package:flautima/core/app_paths.dart';
import 'package:flutter_test/flutter_test.dart';

/// No test may touch the real `~/Library`, whatever it forgets to override.
Future<void> testExecutable(FutureOr<void> Function() testMain) async {
  final sandbox = Directory.systemTemp.createTempSync('flautima_test_home_');
  AppPaths.homeOverride = sandbox.path;
  // Restored before each test: some tests reset the override when they finish.
  setUp(() => AppPaths.homeOverride ??= sandbox.path);
  tearDownAll(() {
    if (sandbox.existsSync()) sandbox.deleteSync(recursive: true);
  });
  await testMain();
}
