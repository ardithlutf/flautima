import 'dart:convert';
import 'dart:io';

import '../core/app_paths.dart';
import '../models/app_state.dart';
import '../util/mutex.dart';

/// Versioned JSON state store in `~/Library/Application Support/Flautima/`.
class StateStore {
  StateStore({String? rootPath}) : root = Directory(rootPath ?? AppPaths.appSupport);

  final Directory root;

  File get stateFile => File('${root.path}/state.json');

  Directory get locksDir => Directory('${root.path}/locks');

  /// One per file, shared by every store: parallel runs save concurrently.
  static final Map<String, Mutex> _mutexes = {};
  Mutex get _mutex => _mutexes.putIfAbsent(stateFile.path, Mutex.new);

  /// Waits for saves already under way, so it never reads older state.
  Future<AppState> load() => _mutex.run(_read);

  Future<AppState> _read() async {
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

  Future<void> save(AppState state) {
    final text = const JsonEncoder.withIndent('  ').convert(state.toJson());
    return _mutex.run(() async {
      if (!await root.exists()) await root.create(recursive: true);
      // Per process, so a headless job and the app never share a temp file.
      final tmp = File('${stateFile.path}.$pid.tmp');
      await tmp.writeAsString(text, flush: true);
      await tmp.rename(stateFile.path);
    });
  }
}
