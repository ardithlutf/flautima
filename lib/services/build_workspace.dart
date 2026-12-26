import 'dart:io';

import '../core/app_paths.dart';
import 'build_service.dart';
import 'project_lock.dart';

/// A temporary copy of a project, so a second build of it can run while the
/// project folder itself is busy.
///
/// Files are cloned (`cp -c`, APFS copy-on-write), so the copy is quick, takes
/// little disk and includes uncommitted and git-ignored files.
class BuildWorkspace {
  BuildWorkspace._(this.slotDir, this.path, this.projectPath);

  /// Holds the copy and links to the project's sibling folders.
  final Directory slotDir;

  /// The copied project folder.
  final String path;

  /// The real project folder.
  final String projectPath;

  static const Set<String> _toolFolders = {'.dart_tool', '.gradle', '.kotlin', '.cxx', '.symlinks'};
  static const Set<String> _platformFolders = {'android', 'android/app', 'ios', 'macos'};

  static String lockName(String projectId, int slot) => 'ws-$projectId-$slot';

  static String _name(FileSystemEntity entity) => entity.path.split('/').last;

  static String _trim(String path) => path.replaceAll(RegExp(r'(?<=.)/+$'), '');

  /// Null when the project can be copied, otherwise why it cannot.
  static Future<String?> copyBlocker(String projectPath) async {
    for (final name in const ['pubspec.yaml', 'pubspec_overrides.yaml']) {
      final file = File(AppPaths.join(projectPath, name));
      try {
        if (!await file.exists()) continue;
        for (final line in await file.readAsLines()) {
          if (RegExp(r'^resolution:\s*workspace\b').hasMatch(line)) {
            return 'it is a member of a pub workspace';
          }
          final match = RegExp(r'''^\s+path:\s*["']?([^"'#\s]+)''').firstMatch(line);
          if (match != null && _leavesParent(match.group(1)!)) {
            return 'it depends on ${match.group(1)}, outside its parent folder';
          }
        }
      } catch (_) {
        return '$name could not be read';
      }
    }
    return null;
  }

  /// Whether [relative] climbs above the folder holding the project.
  static bool _leavesParent(String relative) {
    if (relative.startsWith('/')) return false;
    var depth = 0;
    for (final part in relative.split('/')) {
      if (part == '..') {
        if (--depth < -1) return true;
      } else if (part.isNotEmpty && part != '.') {
        depth++;
      }
    }
    return false;
  }

  /// Build outputs and caches: a running build may be rewriting them.
  static bool _leaveOut(String parent, String name, bool parentIsPackage) {
    if (_toolFolders.contains(name)) return true;
    if (name == 'Pods') return parent.endsWith('ios') || parent.endsWith('macos');
    return name == 'build' && (parentIsPackage || _platformFolders.contains(parent));
  }

  static Future<BuildWorkspace> create({
    required String projectId,
    required String projectPath,
    required int slot,
    String? root,
  }) async {
    final source = Directory(_trim(projectPath));
    final slotDir = Directory('${root ?? AppPaths.workspacesDir}/$projectId/$slot');
    // Gradle and CMake dislike spaces and other punctuation in paths.
    final name = _name(source).replaceAll(RegExp(r'[^A-Za-z0-9._-]'), '_');
    final path = '${slotDir.path}/$name';
    await _remove(slotDir);
    try {
      final partial = <String>{};
      await _scan(source, '', partial);
      await _copyTree(source, Directory(path), '', partial);
      await _linkSiblings(source, slotDir, name);
    } catch (_) {
      await _remove(slotDir);
      rethrow;
    }
    return BuildWorkspace._(slotDir, path, source.path);
  }

  /// Marks in [partial] the folders that hold something to leave out.
  static Future<bool> _scan(Directory source, String relative, Set<String> partial) async {
    final entries = await source.list(followLinks: false).toList();
    final isPackage = entries.any((e) => e is File && _name(e) == 'pubspec.yaml');
    var found = false;
    for (final entry in entries.whereType<Directory>()) {
      final name = _name(entry);
      if (_leaveOut(relative, name, isPackage)) {
        found = true;
      } else if (await _scan(entry, relative.isEmpty ? name : '$relative/$name', partial)) {
        found = true;
      }
    }
    if (found) partial.add(source.path);
    return found;
  }

  /// Clones folders whole where possible and walks only those in [partial].
  static Future<void> _copyTree(
    Directory source,
    Directory target,
    String relative,
    Set<String> partial,
  ) async {
    await target.create(recursive: true);
    final entries = await source.list(followLinks: false).toList();
    final isPackage = entries.any((e) => e is File && _name(e) == 'pubspec.yaml');
    final whole = <String>[];
    for (final entry in entries) {
      final name = _name(entry);
      if (entry is Directory) {
        if (_leaveOut(relative, name, isPackage)) continue;
        if (partial.contains(entry.path)) {
          await _copyTree(entry, Directory('${target.path}/$name'),
              relative.isEmpty ? name : '$relative/$name', partial);
          continue;
        }
      }
      whole.add(entry.path);
    }
    for (var i = 0; i < whole.length; i += 200) {
      final end = i + 200 < whole.length ? i + 200 : whole.length;
      await _clone(whole.sublist(i, end), '${target.path}/');
    }
  }

  static Future<void> _clone(List<String> sources, String destination) async {
    final result = await Process.run('/bin/cp', ['-c', '-R', '-p', ...sources, destination]);
    if (result.exitCode != 0) {
      throw FileSystemException('Could not copy the project: ${result.stderr}'.trim(), destination);
    }
  }

  /// Keeps relative references such as `path: ../shared` working.
  static Future<void> _linkSiblings(Directory project, Directory slotDir, String copyName) async {
    try {
      await for (final entry in project.parent.list(followLinks: false)) {
        final name = _name(entry);
        if (name == _name(project) || name == copyName) continue;
        await Link('${slotDir.path}/$name').create(entry.path);
      }
    } on FileSystemException {
      // An unreadable parent folder: the build reports any missing reference.
    }
  }

  /// Moves what the build produced into `build/flautima/<runId>/` of the real
  /// project, and returns [outcome] pointing there.
  Future<RunOutcome> collect(
    RunOutcome outcome, {
    required String runId,
    String? symbolsPath,
    void Function(String line)? log,
  }) async {
    final destination = '$projectPath/build/flautima/$runId';
    var moved = false;

    final artifacts = <String>[];
    for (final artifact in outcome.artifacts) {
      if (!artifact.startsWith('$path/')) {
        artifacts.add(artifact);
        continue;
      }
      artifacts.add(await _move(artifact, '$destination/${artifact.split('/').last}'));
      moved = true;
    }

    final extras = <String, String>{
      'build/app/outputs/mapping': 'mapping',
      'build/ios/archive': 'archive',
    };
    // An absolute symbols folder already lives outside the copy.
    final symbols = symbolsPath?.trim() ?? '';
    if (symbols.isNotEmpty && !symbols.startsWith('/') && !symbols.split('/').contains('..')) {
      extras[symbols] = 'symbols';
    }
    for (final entry in extras.entries) {
      final folder = '$path/${entry.key}';
      if (await FileSystemEntity.type(folder, followLinks: false) != FileSystemEntityType.directory) {
        continue;
      }
      await _move(folder, '$destination/${entry.value}');
      moved = true;
    }

    if (moved) log?.call('▸ Build output saved to ${AppPaths.pretty(destination)}');
    return RunOutcome(
      success: outcome.success,
      cancelled: outcome.cancelled,
      exitCode: outcome.exitCode,
      errorHeadline: outcome.errorHeadline,
      errorSuggestion: outcome.errorSuggestion,
      artifacts: artifacts,
      duration: outcome.duration,
      meta: outcome.meta,
    );
  }

  static Future<String> _move(String source, String destination) async {
    await Directory(destination.substring(0, destination.lastIndexOf('/'))).create(recursive: true);
    final isDirectory = await FileSystemEntity.isDirectory(source);
    try {
      isDirectory
          ? await Directory(source).rename(destination)
          : await File(source).rename(destination);
    } on FileSystemException {
      // The project is on another volume.
      await _clone([source], destination);
    }
    return destination;
  }

  Future<void> delete() => _remove(slotDir);

  /// Deletes recursively; links are removed, never followed.
  static Future<void> _remove(Directory directory) async {
    try {
      if (await directory.exists()) await directory.delete(recursive: true);
    } on FileSystemException {
      // A stray child process still writes here; the next sweep retries.
    }
  }

  /// Removes copies left behind by a crash or quit.
  static Future<void> sweep({String? root, String? locksDir}) async {
    final base = Directory(root ?? AppPaths.workspacesDir);
    try {
      if (!await base.exists()) return;
      await for (final project in base.list(followLinks: false)) {
        if (project is! Directory) continue;
        await for (final slot in project.list(followLinks: false)) {
          final number = int.tryParse(_name(slot));
          if (slot is! Directory || number == null) continue;
          final lock = await ProjectLock.tryAcquire(
            lockName(_name(project), number),
            owner: 'cleanup',
            locksDir: locksDir,
          );
          if (lock == null) continue;
          await _remove(slot);
          await lock.release();
        }
      }
    } on FileSystemException {
      // Best effort.
    }
  }
}
