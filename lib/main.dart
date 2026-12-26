import 'dart:io';

import 'package:flutter/material.dart';

import 'app.dart';
import 'core/app_controller.dart';
import 'core/headless_runner.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();

  // LaunchAgent mode: executed by launchd with Flautima quit — run the
  // scheduled build headlessly and terminate.
  final jobId = await HeadlessRunner.detectJobId();
  if (jobId != null) {
    final code = await HeadlessRunner.runJob(jobId);
    exit(code);
  }

  final controller = AppController();
  await controller.initialize();
  runApp(FlautimaApp(controller: controller));
}
