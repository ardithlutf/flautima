import 'dart:async';
import 'dart:io';

import 'project_detector.dart';

/// Watches a project folder and reports, in small batches, which files changed.
class ProjectWatcher {
  ProjectWatcher(this.root, {required this.onChanged, this.delay = const Duration(milliseconds: 400)});

  final String root;
  final void Function(Set<String> paths) onChanged;

  /// Changes within this window arrive together.
  final Duration delay;

  StreamSubscription<FileSystemEvent>? _events;
  Timer? _timer;
  final Set<String> _pending = {};
  final Map<String, String> _contents = {};

  /// Folders written by builds and tools, never by someone editing the project.
  static const Set<String> toolFolders = {
    '.dart_tool',
    '.gradle',
    '.kotlin',
    '.cxx',
    '.symlinks',
    'Pods',
    'ephemeral',
    'node_modules',
    'flutter_sdk',
  };

  static const Set<String> _generated = {
    'android/local.properties',
    'ios/Flutter/Generated.xcconfig',
    'ios/Flutter/flutter_export_environment.sh',
    '.flutter-plugins-dependencies',
  };

  static bool isRelevant(String path) {
    final parts = path.split('/');
    // Only these say the branch or commit moved; `git status` rewrites others.
    if (parts.first == '.git') return path == '.git/HEAD' || path == '.git/logs/HEAD';
    if (_generated.contains(path) || parts.any(toolFolders.contains)) return false;
    final buildOutput = parts.first == 'build' ||
        (parts.length > 1 && const {'android', 'ios'}.contains(parts.first) && parts[1] == 'build');
    return !buildOutput;
  }

  static bool affectsFvm(String path) =>
      const {'.fvmrc', '.fvm/fvm_config.json', 'fvm_config.json'}.contains(path);

  static bool affectsGitHistory(String path) => path.startsWith('.git/');

  /// Whether the Analyze page's view of the code or packages may differ.
  static bool affectsAnalysis(String path) {
    final name = path.substring(path.lastIndexOf('/') + 1);
    return name.endsWith('.dart') || name == 'pubspec.yaml' || name == 'pubspec.lock';
  }

  /// Whether detected ids, flavors, entry points or dart defines may differ.
  static bool affectsDetection(String path) {
    if (path == 'pubspec.yaml' || affectsFvm(path)) return true;
    if (path.startsWith('lib/') || RegExp(r'^packages/[^/]+/lib/').hasMatch(path)) {
      return path.endsWith('.dart');
    }
    if (path.startsWith('android/app/')) {
      return path.endsWith('.gradle') || path.endsWith('.gradle.kts');
    }
    if (path.startsWith('ios/')) {
      return path.endsWith('.pbxproj') || path.endsWith('.xcconfig') || path.endsWith('/Info.plist');
    }
    final parts = path.split('/');
    final folder = parts.length == 1 ? '' : parts.first;
    return parts.length <= 2 &&
        ProjectDetector.defineDirs.contains(folder) &&
        (parts.last.endsWith('.json') || parts.last.contains('.env'));
  }

  void start() {
    final directory = Directory(root);
    // macOS reports resolved paths (`/private/var/…` for `/var/…`).
    final prefixes = <String>{'$root/'};
    try {
      prefixes.add('${directory.resolveSymbolicLinksSync()}/');
      _events = directory.watch(recursive: true).listen((event) {
        final destination = event is FileSystemMoveEvent ? event.destination : null;
        for (final absolute in [event.path, ?destination]) {
          for (final prefix in prefixes) {
            if (!absolute.startsWith(prefix)) continue;
            _add(absolute.substring(prefix.length));
            break;
          }
        }
      }, onError: (_) {});
    } on FileSystemException {
      // The folder cannot be watched; the Refresh button still works.
    }
  }

  void _add(String path) {
    if (!isRelevant(path) || !_changedSinceLastSeen(path)) return;
    _pending.add(path);
    _timer ??= Timer(delay, () {
      _timer = null;
      final batch = {..._pending};
      _pending.clear();
      onChanged(batch);
    });
  }

  /// Tools such as FVM rewrite files without changing them; reacting to that
  /// would refresh in a loop.
  bool _changedSinceLastSeen(String path) {
    if (!affectsDetection(path)) return true;
    String content;
    try {
      content = File('$root/$path').readAsStringSync();
    } catch (_) {
      content = '';
    }
    final changed = _contents[path] != content;
    _contents[path] = content;
    return changed;
  }

  void dispose() {
    _timer?.cancel();
    _timer = null;
    _events?.cancel();
    _events = null;
  }
}
