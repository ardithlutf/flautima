import 'dart:io';

import 'package:flutter/services.dart';

import '../core/app_paths.dart';

/// Saves the bundled project-setup skill so the user can hand it to an AI agent.
class SkillExportService {
  static const String fileName = 'flautima-project-setup.md';
  static const String assetPath = 'assets/skills/$fileName';

  /// Writes the skill to `~/Downloads` and returns its path. An existing file
  /// with other content is kept; the new one gets a numbered name.
  static Future<String> saveToDownloads() async {
    final content = await rootBundle.loadString(assetPath);
    final folder = Directory('${AppPaths.home}/Downloads')..createSync(recursive: true);
    final stem = fileName.substring(0, fileName.length - 3);
    for (var number = 1;; number++) {
      final file = File('${folder.path}/${number == 1 ? fileName : '$stem-$number.md'}');
      if (!file.existsSync()) {
        file.writeAsStringSync(content, flush: true);
        return file.path;
      }
      if (file.readAsStringSync() == content) return file.path;
    }
  }
}
