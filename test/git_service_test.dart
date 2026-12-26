import 'dart:io';

import 'package:flautima/services/git_service.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  final s = GitService.fieldSeparator;

  // Mirrors `git log --graph --pretty=format:$s%H$s%h$s%an$s%ar$s%D$s%s`.
  String commit(String graph, String hash, String subject, {String refs = '', String author = 'Ada'}) =>
      '$graph$s$hash$s${hash.substring(0, 7)}$s$author${s}2 days ago$s$refs$s$subject';

  test('parseGraph keeps graph prefixes and commit fields', () {
    final raw = [
      commit('* ', 'aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa', 'Merge pull request #12',
          refs: 'HEAD -> main, origin/main'),
      commit('| * ', 'bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb', 'Fix crash on launch'),
      '|/',
      commit('* ', 'cccccccccccccccccccccccccccccccccccccccc', 'Initial commit'),
    ];

    final rows = GitService.parseGraph(raw.join('\n'));
    expect(rows, hasLength(4));

    final first = rows.first;
    expect(first.graph, '* ');
    expect(first.hash, 'aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa');
    expect(first.shortHash, 'aaaaaaa');
    expect(first.isCommit, isTrue);
    expect(first.author, 'Ada');
    expect(first.relativeTime, '2 days ago');
    expect(first.subject, 'Merge pull request #12');
    expect(first.refLabels, ['HEAD -> main', 'origin/main']);

    final branchRow = rows[1];
    expect(branchRow.graph, '| * ');
    expect(branchRow.subject, 'Fix crash on launch');
    expect(branchRow.refLabels, isEmpty);

    final connector = rows[2];
    expect(connector.isCommit, isFalse);
    expect(connector.graph, '|/');

    expect(rows.last.subject, 'Initial commit');
    expect(rows.last.graph, '* ');
  });

  test('parseGraph respects the commit limit and skips blank lines', () {
    final raw = [
      commit('* ', 'aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa', 'one'),
      '',
      commit('* ', 'bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb', 'two'),
      commit('* ', 'cccccccccccccccccccccccccccccccccccccccc', 'three'),
    ].join('\n');

    final rows = GitService.parseGraph(raw, limit: 2);
    final commits = rows.where((row) => row.isCommit).toList();
    expect(commits, hasLength(2));
    expect(commits.map((row) => row.subject), ['one', 'two']);
  });

  test('parseGraph ignores malformed commit lines', () {
    final rows = GitService.parseGraph('* $s only-two${s}fields\n');
    expect(rows.where((row) => row.isCommit), isEmpty);
  });

  test('subject may contain the field separator', () {
    final line = '* $s${['a' * 40, 'aaaaaaa', 'Ada', 'now', '', 'subject with $s separator'].join(s)}';
    final rows = GitService.parseGraph(line);
    expect(rows.single.subject, 'subject with $s separator');
  });

  test('graph() parses a real repository (format + graph prefix work together)', () async {
    final temp = await Directory.systemTemp.createTemp('flautima_git_');
    addTearDown(() => temp.delete(recursive: true));

    Future<void> git(List<String> args) async {
      final result = await Process.run('git', ['-C', temp.path, ...args]);
      expect(result.exitCode, 0, reason: '${result.stdout}${result.stderr}');
    }

    await git(['init', '-q', '-b', 'main']);
    await git(['config', 'user.email', 'tests@flautima.dev']);
    await git(['config', 'user.name', 'Flautima Tests']);
    File('${temp.path}/one.txt').writeAsStringSync('one');
    await git(['add', '.']);
    await git(['commit', '-q', '-m', 'First commit']);
    File('${temp.path}/two.txt').writeAsStringSync('two');
    await git(['add', '.']);
    await git(['commit', '-q', '-m', 'Second commit']);

    final rows = await GitService.graph(temp.path, limit: 10);
    final commits = rows.where((row) => row.isCommit).toList();
    expect(commits, hasLength(2));
    expect(commits.first.subject, 'Second commit');
    expect(commits.first.author, 'Flautima Tests');
    expect(commits.first.hash, hasLength(40));
    expect(commits.first.shortHash, commits.first.hash!.substring(0, 7));
    expect(commits.first.graph.trim(), '*');
    expect(commits.first.refLabels.any((label) => label.contains('main')), isTrue);
    expect(commits.last.subject, 'First commit');

    final status = await GitService.inspect(temp.path);
    expect(status.isRepo, isTrue);
    expect(status.branch, 'main');
    expect(status.dirtyCount, 0);
  });

  test('inspect reports non-repositories as empty', () async {
    final temp = await Directory.systemTemp.createTemp('flautima_nogit_');
    addTearDown(() => temp.delete(recursive: true));
    final status = await GitService.inspect(temp.path);
    expect(status.isRepo, isFalse);
    expect(status.hasRemote, isFalse);
  });
}
