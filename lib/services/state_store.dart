import 'dart:convert';
import 'dart:io';

import '../core/app_paths.dart';
import '../models/app_state.dart';

/// Versioned JSON state store in `~/Library/Application Support/Flautima/`.
class StateStore {
  StateStore({String? rootPath}) : root = Directory(rootPath ?? AppPaths.appSupport);

  final Directory root;

  File get stateFile => File('${root.path}/state.json');

  Directory get locksDir => Directory('${root.path}/locks');

  Future<AppState> load() async {
    try {
      final file = stateFile;
      if (!await file.exists()) return AppState();
      final raw = await file.readAsString();
      if (raw.trim().isEmpty) return AppState();
      final decoded = jsonDecode(raw);
      if (decoded is! Map) return AppState();
      return AppState.fromJson(Map<String, dynamic>.from(decoded));
    } catch (_) {
      // Corrupt state: keep a backup next to the original and start fresh.
      try {
        if (await stateFile.exists()) {
          await stateFile.copy('${stateFile.path}.corrupt');
        }
      } catch (_) {}
      return AppState();
    }
  }

  Future<void> save(AppState state) async {
    if (!await root.exists()) await root.create(recursive: true);
    final tmp = File('${stateFile.path}.tmp');
    final encoder = const JsonEncoder.withIndent('  ');
    await tmp.writeAsString(encoder.convert(state.toJson()), flush: true);
    await tmp.rename(stateFile.path);
  }
}
