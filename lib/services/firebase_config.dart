import 'dart:convert';
import 'dart:io';

import '../core/app_paths.dart';

/// Reads the Firebase files a project already ships. Nothing is written.
class FirebaseConfig {
  static const Set<String> _skippedDirs = {
    'build',
    'Pods',
    '.symlinks',
    'ephemeral',
    '.gradle',
    'vendor',
    'node_modules',
  };

  /// Firebase App ID for [packageName], from any `google-services.json`.
  static String? androidAppId(String projectPath, String packageName, {String flavor = ''}) {
    final wanted = packageName.trim();
    if (wanted.isEmpty) return null;
    final files = _find(AppPaths.join(projectPath, 'android'), (name) => name == 'google-services.json');
    for (final file in _flavorFirst(files, projectPath, flavor)) {
      try {
        final decoded = jsonDecode(file.readAsStringSync());
        if (decoded is! Map) continue;
        for (final client in (decoded['client'] as List? ?? const [])) {
          final info = (client as Map)['client_info'] as Map?;
          final package = (info?['android_client_info'] as Map?)?['package_name'];
          final id = info?['mobilesdk_app_id'];
          if (package == wanted && id is String && id.isNotEmpty) return id;
        }
      } catch (_) {
        // Unreadable or unexpected file: try the next one.
      }
    }
    return null;
  }

  /// Firebase App ID for [bundleId], from any `GoogleService-Info*.plist`.
  static String? iosAppId(String projectPath, String bundleId, {String flavor = ''}) {
    final wanted = bundleId.trim();
    if (wanted.isEmpty) return null;
    final files = _find(
      AppPaths.join(projectPath, 'ios'),
      (name) => name.startsWith('GoogleService-Info') && name.endsWith('.plist'),
    );
    for (final file in _flavorFirst(files, projectPath, flavor)) {
      try {
        final text = file.readAsStringSync();
        final id = _plistString(text, 'GOOGLE_APP_ID');
        if (_plistString(text, 'BUNDLE_ID') == wanted && id != null && id.isNotEmpty) return id;
      } catch (_) {
        // Binary or unreadable plist: try the next one.
      }
    }
    return null;
  }

  /// Tester groups and emails the project keeps in `.env`, used as first-time
  /// defaults. Only these two keys are read.
  static ({String groups, String testers}) envRecipients(String projectPath) {
    var groups = '';
    var testers = '';
    try {
      final file = File(AppPaths.join(projectPath, '.env'));
      if (file.existsSync()) {
        for (final line in file.readAsLinesSync()) {
          final match = RegExp(r'^\s*(?:export\s+)?FIREBASE_DISTRIBUTION_(GROUPS|TESTERS)\s*=(.*)$')
              .firstMatch(line);
          if (match == null) continue;
          var value = match.group(2)!.trim();
          final quoted = RegExp(r'''^(["'])(.*)\1$''').firstMatch(value);
          if (quoted != null) value = quoted.group(2)!;
          if (match.group(1) == 'GROUPS') {
            groups = value;
          } else {
            testers = value;
          }
        }
      }
    } catch (_) {}
    return (groups: groups, testers: testers);
  }

  static String? _plistString(String xml, String key) =>
      RegExp('<key>$key</key>\\s*<string>([^<]*)</string>').firstMatch(xml)?.group(1)?.trim();

  /// Files inside a folder named after the flavor win over shared ones.
  static List<File> _flavorFirst(List<File> files, String projectPath, String flavor) {
    final name = flavor.trim().toLowerCase();
    if (name.isEmpty) return files;
    bool matches(File file) =>
        file.path.substring(projectPath.length).toLowerCase().contains(name);
    return [...files.where(matches), ...files.where((file) => !matches(file))];
  }

  static List<File> _find(String root, bool Function(String name) matches) {
    final found = <File>[];
    void walk(Directory dir, int depth) {
      if (depth > 5) return;
      List<FileSystemEntity> entries;
      try {
        entries = dir.listSync(followLinks: false);
      } catch (_) {
        return;
      }
      for (final entry in entries) {
        final name = entry.path.substring(entry.path.lastIndexOf('/') + 1);
        if (entry is File && matches(name)) {
          found.add(entry);
        } else if (entry is Directory && !_skippedDirs.contains(name)) {
          walk(entry, depth + 1);
        }
      }
    }

    final directory = Directory(root);
    if (directory.existsSync()) walk(directory, 0);
    // Shallow (default) files first, then alphabetical.
    found.sort((a, b) {
      final depth = a.path.split('/').length.compareTo(b.path.split('/').length);
      return depth != 0 ? depth : a.path.compareTo(b.path);
    });
    return found;
  }
}
