import 'dart:io';

/// Temporary credential files handed to a CLI (fastlane, altool, gcloud, …).
///
/// Secrets only ever live in a fresh 0700 directory whose files are 0600, and
/// every caller removes the directory in a `finally` block. Nothing here is
/// stored next to Flautima's own state.
class SecretFiles {
  static Future<Directory> materialize(Map<String, String> files) async {
    final dir = await Directory.systemTemp.createTemp('flautima_');
    await _chmod(dir.path, '700');
    for (final entry in files.entries) {
      await write('${dir.path}/${entry.key}', entry.value);
    }
    return dir;
  }

  static Future<void> write(String path, String content) async {
    await File(path).writeAsString(content, flush: true);
    await _chmod(path, '600');
  }

  static Future<void> deleteDirectory(Directory dir) async {
    try {
      if (await dir.exists()) await dir.delete(recursive: true);
    } catch (_) {}
  }

  static Future<void> _chmod(String path, String mode) async {
    try {
      await Process.run('/bin/chmod', [mode, path]);
    } catch (_) {}
  }
}
