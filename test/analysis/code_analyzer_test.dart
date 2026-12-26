import 'dart:io';

import 'package:flautima/services/analysis/code_analyzer.dart';
import 'package:flutter_test/flutter_test.dart';

import 'fixtures.dart';

void main() {
  late Directory temp;

  setUp(() => temp = Directory.systemTemp.createTempSync('flautima_code_'));
  tearDown(() => temp.deleteSync(recursive: true));

  group('parseDirectives', () {
    List<String> uris(String source) =>
        [for (final d in CodeAnalyzer.parseDirectives(source)) ...d.uris];

    test('reads imports, exports and parts, including conditional ones', () {
      const source = '''
/* header /* nested */ comment */
// import 'commented.dart';
@TestOn('vm')
library demo;

import 'dart:io';
import 'package:x/a.dart' as a show One, Two;
import 'stub.dart'
    if (dart.library.io) 'io.dart'
    if (dart.library.js == 'true') 'web.dart';
export "b.dart";
part 'c.dart';
''';
      expect(uris(source),
          ['dart:io', 'package:x/a.dart', 'stub.dart', 'io.dart', 'web.dart', 'b.dart', 'c.dart']);
    });

    test('stops at the first declaration and ignores part of', () {
      const source = '''
part of 'owner.dart';
const text = "import 'not_one.dart';";
''';
      expect(uris(source), isEmpty);
    });

    test('survives unterminated input', () {
      expect(uris("import 'a.dart"), isEmpty);
      expect(uris('/* never closed'), isEmpty);
      expect(uris("@Deprecated('(") , isEmpty);
    });
  });

  group('findCycles', () {
    test('finds separate groups, largest first', () {
      final cycles = CodeAnalyzer.findCycles({
        'a': ['b'],
        'b': ['c'],
        'c': ['a'],
        'd': ['e'],
        'e': ['d'],
        'f': ['a'],
        'g': ['g'],
      });
      expect(cycles, [
        ['a', 'b', 'c'],
        ['d', 'e'],
      ]);
    });

    test('handles a chain far deeper than the call stack', () {
      final graph = {for (var i = 0; i < 60000; i++) 'n$i': ['n${(i + 1) % 60000}']};
      expect(CodeAnalyzer.findCycles(graph).single, hasLength(60000));
    });
  });

  test('maps a project with a local package', () async {
    writeFiles(temp.path, {
      'pubspec.yaml': 'name: app\n',
      'lib/main.dart': '''
import 'package:app/a.dart';
import 'package:core/core.dart';
import 'package:dio/dio.dart';

void main() {}
''',
      'lib/a.dart': "import 'b.dart';\nclass A {}\n",
      'lib/b.dart': "import 'a.dart';\nclass B {}\n",
      'lib/staging.dart': 'void boot() {}\n',
      'lib/dead.dart': 'class Dead {}\n',
      'lib/model.g.dart': '// GENERATED CODE - DO NOT MODIFY BY HAND\nclass G {}\n',
      'lib/build/kept.dart': 'class Kept {}\n',
      'test/a_test.dart': "import 'package:app/a.dart';\nvoid main() {}\n",
      'packages/core/pubspec.yaml': 'name: core\n',
      'packages/core/lib/core.dart': "export 'src/thing.dart';\n",
      'packages/core/lib/extra.dart': 'class Extra {}\n',
      'packages/core/lib/src/thing.dart': "import 'package:dio/dio.dart';\nclass Thing {}\n",
      'packages/core/lib/src/orphan.dart': 'class Orphan {}\n',
      'build/output.dart': 'class Output {}\n',
      'android/build/output.dart': 'class Output {}\n',
      '.dart_tool/tool.dart': 'class Tool {}\n',
      'ios/Pods/pod.dart': 'class Pod {}\n',
    });

    final code = await CodeAnalyzer.analyze(temp.path, targets: ['lib/staging.dart']);

    expect(code.files.keys, isNot(contains('build/output.dart')));
    expect(code.files.keys, isNot(contains('android/build/output.dart')));
    expect(code.files.keys, isNot(contains('.dart_tool/tool.dart')));
    expect(code.files.keys, isNot(contains('ios/Pods/pod.dart')));
    expect(code.files.keys, contains('lib/build/kept.dart'));

    final main = code.files['lib/main.dart']!;
    expect(main.imports, ['lib/a.dart', 'packages/core/lib/core.dart']);
    expect(main.usedPackages, {'core', 'dio'});
    expect(main.hasMain, isTrue);
    expect(main.lines, 5);
    expect(code.files['lib/a.dart']!.importedBy,
        unorderedEquals(['lib/b.dart', 'lib/main.dart', 'test/a_test.dart']));
    expect(code.files['packages/core/lib/src/thing.dart']!.owner, 'packages/core');
    // A package's own name is not a dependency of its files.
    expect(code.files['packages/core/lib/core.dart']!.usedPackages, isEmpty);

    expect(code.cycles, [
      ['lib/a.dart', 'lib/b.dart'],
    ]);
    expect(code.unused, unorderedEquals([
      'lib/dead.dart',
      'lib/build/kept.dart',
      'packages/core/lib/src/orphan.dart',
    ]));
    expect(code.generatedFiles, 1);
    expect(code.sourceFiles, code.files.length - 1);
    expect(code.root.fileCount, code.sourceFiles);
    expect(code.root.lines, code.totalLines);
    final lib = code.root.folders.firstWhere((f) => f.name == 'lib');
    expect(lib.files.map((f) => f.name), contains('model.g.dart'));
    // Five written by hand here, plus one in lib/build/.
    expect(lib.fileCount, 6);
  });

  test('a missing folder is an error', () {
    expect(() => CodeAnalyzer.analyzeSync('${temp.path}/nope'),
        throwsA(isA<FileSystemException>()));
  });
}
