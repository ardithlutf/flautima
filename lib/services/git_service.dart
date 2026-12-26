import 'dart:io';

import '../core/app_paths.dart';
import 'process_runner.dart';

/// One rendered line of `git log --graph` output.
class GitCommitRow {
  final String graph;
  final String? hash;
  final String? shortHash;
  final String? author;
  final String? relativeTime;
  final String? refs;
  final String? subject;

  const GitCommitRow({
    required this.graph,
    this.hash,
    this.shortHash,
    this.author,
    this.relativeTime,
    this.refs,
    this.subject,
  });

  bool get isCommit => hash != null;

  List<String> get refLabels {
    final raw = refs ?? '';
    if (raw.trim().isEmpty) return const [];
    return raw
        .split(',')
        .map((label) => label.trim())
        .where((label) => label.isNotEmpty)
        .toList();
  }
}

class GitStatusInfo {
  final bool isRepo;
  final String? root;
  final String? branch;
  final String? remoteUrl;
  final int dirtyCount;
  final List<String> dirtyFiles;
  final String? credentialHelper;
  final bool hasSshKeys;

  const GitStatusInfo({
    required this.isRepo,
    this.root,
    this.branch,
    this.remoteUrl,
    this.dirtyCount = 0,
    this.dirtyFiles = const [],
    this.credentialHelper,
    this.hasSshKeys = false,
  });

  static const GitStatusInfo empty = GitStatusInfo(isRepo: false);

  bool get hasRemote => (remoteUrl ?? '').trim().isNotEmpty;

  bool get hasAuthHint =>
      hasSshKeys || (credentialHelper != null && credentialHelper!.trim().isNotEmpty);
}

class GitService {
  static const String fieldSeparator = '\x1f';

  static Future<ProcessOutcome> _git(
    String projectPath,
    List<String> args, {
    Duration timeout = const Duration(seconds: 15),
  }) {
    return ProcessRunner.run(
      'git',
      ['-C', projectPath, ...args],
      workingDirectory: projectPath,
      timeout: timeout,
    );
  }

  static Future<GitStatusInfo> inspect(String projectPath) async {
    if (!Directory(projectPath).existsSync()) return GitStatusInfo.empty;
    final inside = await _git(projectPath, ['rev-parse', '--is-inside-work-tree']);
    if (!inside.success || inside.stdout.trim() != 'true') return GitStatusInfo.empty;

    final results = await Future.wait<ProcessOutcome>([
      _git(projectPath, ['rev-parse', '--show-toplevel']),
      _git(projectPath, ['rev-parse', '--abbrev-ref', 'HEAD']),
      _git(projectPath, ['remote', 'get-url', 'origin']),
      _git(projectPath, ['status', '--porcelain']),
      _git(projectPath, ['config', '--get', 'credential.helper']),
    ]);

    final dirtyFiles = results[3].stdout
        .split('\n')
        .map((line) => line.trimRight())
        .where((line) => line.isNotEmpty)
        .map((line) => line.length > 3 ? line.substring(3).trim() : line.trim())
        .toList();

    return GitStatusInfo(
      isRepo: true,
      root: results[0].success ? results[0].stdout.trim() : null,
      branch: results[1].success ? results[1].stdout.trim() : null,
      remoteUrl: results[2].success ? results[2].stdout.trim() : null,
      dirtyCount: dirtyFiles.length,
      dirtyFiles: dirtyFiles.take(50).toList(),
      credentialHelper: results[4].success ? results[4].stdout.trim() : null,
      hasSshKeys: _hasSshKeys(),
    );
  }

  /// Parses `git log --graph` output produced by [graph].
  ///
  /// Each commit line is `<graph><sep><%H><sep><%h><sep><%an><sep><%ar><sep><%D><sep><%s>`:
  /// the leading separator lets the graph prefix be split cleanly from the
  /// commit hash. Lines without a separator are pure graph connectors.
  static List<GitCommitRow> parseGraph(String raw, {int? limit}) {
    final rows = <GitCommitRow>[];
    var commits = 0;
    for (final line in raw.split('\n')) {
      final trimmedRight = line.replaceAll('\r', '').replaceAll(RegExp(r'\s+$'), '');
      if (trimmedRight.isEmpty) continue;
      final sep = line.indexOf(fieldSeparator);
      if (sep < 0) {
        rows.add(GitCommitRow(graph: trimmedRight));
        continue;
      }
      if (limit != null && commits >= limit) break;
      final fields = line.substring(sep + 1).split(fieldSeparator);
      if (fields.length < 6) continue;
      rows.add(GitCommitRow(
        graph: line.substring(0, sep),
        hash: fields[0],
        shortHash: fields[1],
        author: fields[2],
        relativeTime: fields[3],
        refs: fields[4].trim(),
        subject: fields.sublist(5).join(fieldSeparator),
      ));
      commits++;
    }
    return rows;
  }

  static Future<List<GitCommitRow>> graph(String projectPath, {int limit = 40}) async {
    final result = await _git(
      projectPath,
      [
        'log',
        '--graph',
        '--decorate=short',
        '--date=relative',
        '-n',
        '$limit',
        '--pretty=format:$fieldSeparator%H$fieldSeparator%h$fieldSeparator%an$fieldSeparator%ar$fieldSeparator%D$fieldSeparator%s',
      ],
      timeout: const Duration(seconds: 20),
    );
    if (!result.success) return [];
    return parseGraph(result.stdout, limit: limit);
  }

  static Future<ProcessOutcome> lsRemote(
    String projectPath, {
    Duration timeout = const Duration(seconds: 25),
  }) {
    return _git(projectPath, ['ls-remote', '--heads', 'origin'], timeout: timeout);
  }

  static Future<ProcessOutcome> init(String projectPath) {
    return _git(projectPath, ['init'], timeout: const Duration(seconds: 20));
  }

  static Future<ProcessOutcome> addRemote(String projectPath, String url) {
    return _git(projectPath, ['remote', 'add', 'origin', url], timeout: const Duration(seconds: 15));
  }

  static bool _hasSshKeys() {
    try {
      final sshDir = Directory('${AppPaths.home}/.ssh');
      if (!sshDir.existsSync()) return false;
      return sshDir.listSync().any((entity) {
        final name = entity.path.split('/').last;
        return name.startsWith('id_') && !name.endsWith('.pub');
      });
    } catch (_) {
      return false;
    }
  }
}
