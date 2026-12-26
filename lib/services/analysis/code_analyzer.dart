import 'dart:convert';
import 'dart:io';
import 'dart:isolate';

import '../../models/analysis/code_structure.dart';
import '../project_watcher.dart';
import 'mini_yaml.dart';

/// Maps the project's Dart files and who imports whom. Read-only.
class CodeAnalyzer {
  static const int maxFiles = 20000;
  static const int _maxFileBytes = 2 * 1024 * 1024;

  static const List<String> _generatedSuffixes = [
    '.g.dart',
    '.freezed.dart',
    '.gr.dart',
    '.gen.dart',
    '.mocks.dart',
    '.pb.dart',
    '.pbenum.dart',
    '.pbjson.dart',
    '.pbserver.dart',
    '.pbgrpc.dart',
  ];

  /// [targets] are entry points configured in Flautima's environments.
  static Future<CodeStructure> analyze(String projectPath, {Iterable<String> targets = const []}) {
    final entryPoints = targets.map((t) => t.trim()).where((t) => t.isNotEmpty).toSet();
    return Isolate.run(() => analyzeSync(projectPath, targets: entryPoints));
  }

  static CodeStructure analyzeSync(String projectPath, {Set<String> targets = const {}}) {
    if (!Directory(projectPath).existsSync()) {
      throw FileSystemException('The project folder was not found', projectPath);
    }
    final dartFiles = <String>[];
    // Package name → its folder relative to the project ('' for the project).
    final packages = <String, String>{};
    var truncated = false;

    void walk(String relative) {
      final directory = Directory(relative.isEmpty ? projectPath : '$projectPath/$relative');
      final List<FileSystemEntity> entries;
      try {
        entries = directory.listSync(followLinks: false);
      } on FileSystemException {
        return; // Unreadable folder: analyze the rest.
      }
      final names = {for (final e in entries) e.path.substring(e.path.lastIndexOf('/') + 1): e};
      final isPackage = names.containsKey('pubspec.yaml');
      final folder = relative.substring(relative.lastIndexOf('/') + 1);
      if (isPackage) {
        final name = _packageName('${directory.path}/pubspec.yaml');
        // The shallowest folder wins, so an example app never hides its package.
        if (name != null && (!packages.containsKey(name) || relative.length < packages[name]!.length)) {
          packages[name] = relative;
        }
      }
      for (final entry in names.entries) {
        final name = entry.key;
        final child = relative.isEmpty ? name : '$relative/$name';
        if (entry.value is Directory) {
          if (name.startsWith('.') || ProjectWatcher.toolFolders.contains(name)) continue;
          // Build output, but not a source folder that happens to be named so.
          if (name == 'build' && (isPackage || folder == 'android' || folder == 'ios')) continue;
          walk(child);
        } else if (entry.value is File && name.endsWith('.dart')) {
          if (dartFiles.length >= maxFiles) {
            truncated = true;
          } else {
            dartFiles.add(child);
          }
        }
      }
    }

    walk('');
    dartFiles.sort();

    final owners = packages.values.where((dir) => dir.isNotEmpty).toList()
      ..sort((a, b) => b.length - a.length);
    String ownerOf(String path) =>
        owners.firstWhere((dir) => path.startsWith('$dir/'), orElse: () => '');

    final known = dartFiles.toSet();
    final files = <String, SourceFile>{};
    // Import and export only: a `part` never comes back, so it cannot cycle.
    final dependencies = <String, List<String>>{};

    for (final path in dartFiles) {
      final file = File('$projectPath/$path');
      final int length;
      var content = '';
      try {
        length = file.lengthSync();
        if (length <= _maxFileBytes) {
          content = utf8.decode(file.readAsBytesSync(), allowMalformed: true);
        }
      } on FileSystemException {
        continue;
      }
      final imports = <String>{};
      final parts = <String>{};
      final used = <String>{};
      final owner = ownerOf(path);
      for (final directive in parseDirectives(content)) {
        for (final uri in directive.uris) {
          String? target;
          if (uri.startsWith('dart:')) continue;
          if (uri.startsWith('package:')) {
            final slash = uri.indexOf('/');
            if (slash < 0) continue;
            final name = uri.substring(8, slash);
            final folder = packages[name];
            if (folder != owner) used.add(name);
            if (folder == null) continue;
            target = resolve(folder.isEmpty ? 'lib' : '$folder/lib', uri.substring(slash + 1));
          } else if (!uri.contains(':')) {
            final slash = path.lastIndexOf('/');
            target = resolve(slash < 0 ? '' : path.substring(0, slash), uri);
          }
          if (target == null || target == path || !known.contains(target)) continue;
          (directive.keyword == 'part' ? parts : imports).add(target);
        }
      }
      final head = content.length > 400 ? content.substring(0, 400) : content;
      files[path] = SourceFile(
        path: path,
        owner: owner,
        lines: _countLines(content),
        bytes: length,
        generated: _generatedSuffixes.any(path.endsWith) ||
            RegExp(r'^\s*//.*(GENERATED CODE|DO NOT (MODIFY|EDIT)|@generated)', multiLine: true)
                .hasMatch(head),
        hasMain: RegExp(r'^(?:[\w<>?]+[ \t]+)?main[ \t]*\(', multiLine: true).hasMatch(content),
        imports: {...imports, ...parts}.toList()..sort(),
        usedPackages: used,
      );
      dependencies[path] = imports.toList()..sort();
    }

    for (final file in files.values) {
      for (final target in file.imports) {
        files[target]?.importedBy.add(file.path);
      }
    }

    final root = FolderNode('', '');
    final folders = <String, FolderNode>{'': root};
    FolderNode folderFor(String path) {
      return folders.putIfAbsent(path, () {
        final slash = path.lastIndexOf('/');
        final parent = folderFor(slash < 0 ? '' : path.substring(0, slash));
        final node = FolderNode(path.substring(slash + 1), path);
        parent.folders.add(node);
        return node;
      });
    }

    var totalLines = 0, generatedFiles = 0, generatedLines = 0;
    for (final file in files.values) {
      final slash = file.path.lastIndexOf('/');
      final folder = folderFor(slash < 0 ? '' : file.path.substring(0, slash));
      folder.files.add(file);
      if (file.generated) {
        generatedFiles++;
        generatedLines += file.lines;
        continue;
      }
      totalLines += file.lines;
      var at = slash < 0 ? '' : file.path.substring(0, slash);
      while (true) {
        final node = folders[at]!;
        node.lines += file.lines;
        node.bytes += file.bytes;
        node.fileCount++;
        if (at.isEmpty) break;
        final up = at.lastIndexOf('/');
        at = up < 0 ? '' : at.substring(0, up);
      }
    }

    final unused = <String>[
      for (final file in files.values)
        if (file.importedBy.isEmpty && _couldBeUnused(file, targets)) file.path,
    ];

    return CodeStructure(
      projectPath: projectPath,
      files: files,
      root: root,
      cycles: findCycles(dependencies),
      unused: unused,
      totalLines: totalLines,
      sourceFiles: files.length - generatedFiles,
      generatedFiles: generatedFiles,
      generatedLines: generatedLines,
      folderCount: folders.length - 1,
      truncated: truncated,
    );
  }

  static bool _couldBeUnused(SourceFile file, Set<String> targets) {
    if (file.generated || file.hasMain || targets.contains(file.path)) return false;
    final local = file.owner.isEmpty ? file.path : file.path.substring(file.owner.length + 1);
    // Tests, tools and scripts are run by name, not imported.
    if (!local.startsWith('lib/')) return false;
    // A local package's public libraries exist for others to import.
    if (file.owner.isNotEmpty && !local.startsWith('lib/src/')) return false;
    return true;
  }

  static int _countLines(String content) {
    if (content.isEmpty) return 0;
    var lines = 0;
    for (var i = 0; i < content.length; i++) {
      if (content.codeUnitAt(i) == 0x0A) lines++;
    }
    return content.endsWith('\n') ? lines : lines + 1;
  }

  static String? _packageName(String pubspec) {
    try {
      final name = parseYaml(File(pubspec).readAsStringSync())['name'];
      return name is String && name.isNotEmpty ? name : null;
    } catch (_) {
      return null;
    }
  }

  /// Joins [relative] onto [folder]; null when it leaves the project.
  static String? resolve(String folder, String relative) {
    final parts = folder.isEmpty ? <String>[] : folder.split('/');
    for (final segment in relative.split('/')) {
      if (segment.isEmpty || segment == '.') continue;
      if (segment == '..') {
        if (parts.isEmpty) return null;
        parts.removeLast();
      } else {
        parts.add(segment);
      }
    }
    return parts.isEmpty ? null : parts.join('/');
  }

  /// Reads `import`, `export` and `part`. Dart only allows them ahead of the
  /// first declaration, so scanning stops there.
  static List<Directive> parseDirectives(String source) {
    final result = <Directive>[];
    var i = 0;
    final length = source.length;

    bool isWord(int code) =>
        (code >= 0x30 && code <= 0x39) ||
        (code >= 0x41 && code <= 0x5A) ||
        (code >= 0x61 && code <= 0x7A) ||
        code == 0x5F ||
        code == 0x24;

    void skipTrivia() {
      while (i < length) {
        final c = source[i];
        if (c == ' ' || c == '\t' || c == '\r' || c == '\n' || c == '\uFEFF') {
          i++;
        } else if (source.startsWith('//', i)) {
          final end = source.indexOf('\n', i);
          i = end < 0 ? length : end + 1;
        } else if (source.startsWith('/*', i)) {
          var depth = 1;
          i += 2;
          while (i < length && depth > 0) {
            if (source.startsWith('/*', i)) {
              depth++;
              i += 2;
            } else if (source.startsWith('*/', i)) {
              depth--;
              i += 2;
            } else {
              i++;
            }
          }
        } else {
          return;
        }
      }
    }

    String readWord() {
      final start = i;
      while (i < length && isWord(source.codeUnitAt(i))) {
        i++;
      }
      return source.substring(start, i);
    }

    String? readString() {
      if (i >= length) return null;
      final quote = source[i];
      if (quote != "'" && quote != '"') return null;
      final end = source.indexOf(quote, i + 1);
      if (end < 0) {
        i = length;
        return null;
      }
      final value = source.substring(i + 1, end);
      i = end + 1;
      return value;
    }

    // `#!/usr/bin/env dart`
    if (source.startsWith('#!')) {
      final end = source.indexOf('\n');
      i = end < 0 ? length : end + 1;
    }

    while (true) {
      skipTrivia();
      if (i >= length) break;
      if (source[i] == '@') {
        // An annotation on a directive, such as `@TestOn('vm')`.
        i++;
        readWord();
        while (i < length && source[i] == '.') {
          i++;
          readWord();
        }
        skipTrivia();
        if (i < length && source[i] == '(') {
          var depth = 0;
          do {
            if (source[i] == '"' || source[i] == "'") {
              readString();
              continue;
            }
            if (source[i] == '(') depth++;
            if (source[i] == ')') depth--;
            i++;
          } while (i < length && depth > 0);
        }
        continue;
      }
      final keyword = readWord();
      if (keyword != 'library' && keyword != 'import' && keyword != 'export' && keyword != 'part') {
        break;
      }
      skipTrivia();
      var partOf = false;
      if (keyword == 'part') {
        final mark = i;
        partOf = readWord() == 'of';
        if (!partOf) i = mark;
      }
      final uris = <String>[];
      while (i < length) {
        skipTrivia();
        if (i >= length) break;
        if (source[i] == ';') {
          i++;
          break;
        }
        final text = readString();
        if (text != null) {
          // `if (dart.library.io == 'true') 'io.dart'`: only the file is a URI.
          if (text.endsWith('.dart') || text.startsWith('dart:')) uris.add(text);
        } else if (i < length && isWord(source.codeUnitAt(i))) {
          readWord();
        } else {
          i++;
        }
      }
      // `part of` points back at the library that already lists this file.
      if (keyword != 'library' && !partOf && uris.isNotEmpty) result.add(Directive(keyword, uris));
    }
    return result;
  }

  /// Groups of files that reach each other (Tarjan's algorithm, without
  /// recursion so long import chains cannot overflow the stack).
  static List<List<String>> findCycles(Map<String, List<String>> graph) {
    final index = <String, int>{};
    final low = <String, int>{};
    final stack = <String>[];
    final onStack = <String>{};
    final cycles = <List<String>>[];
    var counter = 0;

    for (final start in graph.keys) {
      if (index.containsKey(start)) continue;
      final work = <(String, int)>[(start, 0)];
      while (work.isNotEmpty) {
        final (node, next) = work.removeLast();
        if (next == 0) {
          index[node] = low[node] = counter++;
          stack.add(node);
          onStack.add(node);
        }
        final edges = graph[node] ?? const <String>[];
        var descended = false;
        for (var i = next; i < edges.length; i++) {
          final target = edges[i];
          if (!index.containsKey(target)) {
            work
              ..add((node, i + 1))
              ..add((target, 0));
            descended = true;
            break;
          }
          if (onStack.contains(target) && index[target]! < low[node]!) low[node] = index[target]!;
        }
        if (descended) continue;
        if (low[node] == index[node]) {
          final group = <String>[];
          String member;
          do {
            member = stack.removeLast();
            onStack.remove(member);
            group.add(member);
          } while (member != node);
          if (group.length > 1) cycles.add(group..sort());
        }
        if (work.isNotEmpty) {
          final parent = work.last.$1;
          if (low[node]! < low[parent]!) low[parent] = low[node]!;
        }
      }
    }
    cycles.sort((a, b) => b.length != a.length ? b.length - a.length : a.first.compareTo(b.first));
    return cycles;
  }
}

class Directive {
  const Directive(this.keyword, this.uris);

  /// `import`, `export` or `part`.
  final String keyword;
  final List<String> uris;
}
