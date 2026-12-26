import 'dart:convert';
import 'dart:io';

import '../core/app_paths.dart';
import '../models/environment_profile.dart';

/// Values Flautima derives from the project's own files: the Android
/// applicationId and iOS bundle identifier per flavor, and which flavor, entry
/// point and dart defines belong to an environment. Read-only — nothing in the project changes.
class ProjectDetection {
  final String projectPath;

  /// applicationId of a build without a flavor; null when not detected.
  final String? androidId;

  /// Flavor name → applicationId (null when it is not a literal).
  final Map<String, String?> androidFlavors;

  /// Bundle identifier of the `Release` configuration; null when not detected.
  final String? iosId;

  /// Flavor name → bundle identifier of its `Release-<flavor>` configuration.
  final Map<String, String?> iosFlavors;

  /// Keys the Dart code reads through `fromEnvironment`.
  final Set<String> defineKeys;

  /// The subset read as strings: these select behaviour, unlike bool toggles.
  final Set<String> stringKeys;

  /// Environment selector key (such as `APP_ENV`) → `case` labels handling it.
  final Map<String, Set<String>> selectorValues;

  /// False when flavors may exist that could not be read.
  final bool flavorsKnown;

  const ProjectDetection({
    required this.projectPath,
    this.androidId,
    this.androidFlavors = const {},
    this.iosId,
    this.iosFlavors = const {},
    this.defineKeys = const {},
    this.stringKeys = const {},
    this.selectorValues = const {},
    this.flavorsKnown = false,
  });

  Set<String> get flavors => {...androidFlavors.keys, ...iosFlavors.keys};

  String? androidIdFor(String flavor) => _forFlavor(androidId, androidFlavors, flavor);

  String? iosIdFor(String flavor) => _forFlavor(iosId, iosFlavors, flavor);

  static String? _forFlavor(String? fallback, Map<String, String?> byFlavor, String flavor) {
    final wanted = flavor.trim().toLowerCase();
    if (wanted.isEmpty || byFlavor.isEmpty) return fallback;
    for (final entry in byFlavor.entries) {
      if (entry.key.toLowerCase() == wanted) return entry.value;
    }
    return null; // The project has flavors, but not this one: don't guess.
  }

  /// [env] with its values filled in from the project.
  ///
  /// Flavor, target and define file are only filled in while empty or still the
  /// untouched default: anything chosen by hand is never replaced.
  EnvironmentProfile apply(EnvironmentProfile env) {
    final flavor = _resolveFlavor(env);
    var next = env.copyWith(
      flavor: flavor,
      target: _resolveTarget(env),
      androidPackageName: androidIdFor(flavor) ?? '',
      iosBundleId: iosIdFor(flavor) ?? '',
    );

    var defines = next.dartDefineFile.trim();
    if (defines.isEmpty || (defines == 'config/${env.id}.json' && !_exists(defines))) {
      defines = ProjectDetector.findDefineFile(projectPath, next, defineKeys) ?? '';
    }
    next = next.copyWith(dartDefineFile: defines);
    return next.copyWith(dartDefines: _resolveDefines(next));
  }

  bool _exists(String path) => File(AppPaths.join(projectPath, path)).existsSync();

  String _resolveFlavor(EnvironmentProfile env) {
    final current = env.flavor.trim();
    if (current.isNotEmpty && current != env.id) return current;
    for (final alias in ProjectDetector.aliasesFor(env.id)) {
      for (final name in flavors) {
        if (name.toLowerCase() == alias) return name;
      }
    }
    return flavors.isEmpty && flavorsKnown ? '' : current;
  }

  String _resolveTarget(EnvironmentProfile env) {
    final current = env.target.trim();
    final untouchedDefault = current == 'lib/main_${env.id}.dart' && !_exists(current);
    if (current.isNotEmpty && !untouchedDefault) return current;
    for (final alias in ProjectDetector.aliasesFor(env.id)) {
      if (_exists('lib/main_$alias.dart')) return 'lib/main_$alias.dart';
    }
    return ''; // Flutter then builds lib/main.dart.
  }

  /// Adds e.g. `APP_ENV=staging` when no define file supplies it and the code
  /// has a matching `case 'staging'`. Never invents a value the code lacks.
  Map<String, String> _resolveDefines(EnvironmentProfile env) {
    final defines = {...env.dartDefines};
    final file = env.dartDefineFile;
    final fileKeys = file.isEmpty
        ? const <String>{}
        : ProjectDetector.readFileKeys(
                File(AppPaths.join(projectPath, file)),
                isJson: file.toLowerCase().endsWith('.json'),
              ) ??
            const <String>{};

    selectorValues.forEach((key, handled) {
      String? automatic;
      for (final alias in ProjectDetector.aliasesFor(env.id)) {
        if (handled.contains(alias)) {
          automatic = alias;
          break;
        }
      }
      if (automatic == null) return;
      // --dart-define beats the file, so step aside once the file has the key.
      if (fileKeys.contains(key)) {
        if (defines[key] == automatic) defines.remove(key);
      } else if (file.isEmpty) {
        defines.putIfAbsent(key, () => automatic!);
      }
    });
    return defines;
  }
}

class ProjectDetector {
  static Future<ProjectDetection> detect(String projectPath) async {
    final android = _detectAndroid(projectPath);
    final ios = _detectIos(projectPath);
    final code = await _readCode(projectPath);
    return ProjectDetection(
      projectPath: projectPath,
      androidId: android.id,
      androidFlavors: android.flavors,
      iosId: ios.id,
      iosFlavors: ios.flavors,
      defineKeys: code.keys,
      stringKeys: code.stringKeys,
      selectorValues: code.selectorValues,
      // Unknown if neither platform was read, or one has unparsed flavors.
      flavorsKnown: (android.id != null || ios.id != null || android.flavors.isNotEmpty) &&
          !android.unparsed &&
          !ios.unparsed,
    );
  }

  // ------------------------------------------------------------- dart defines

  static const Map<String, List<String>> _envAliases = {
    'development': ['development', 'dev'],
    'staging': ['staging', 'stg', 'stage'],
    'production': ['production', 'prod'],
  };

  static List<String> aliasesFor(String envId) =>
      _envAliases[envId] ?? [envId.toLowerCase()];

  /// Keys that conventionally choose the environment.
  static const Set<String> _selectorKeys = {
    'APP_ENV',
    'APP_ENVIRONMENT',
    'ENV',
    'ENVIRONMENT',
    'FLAVOR',
    'APP_FLAVOR',
  };

  /// Folders whose only purpose is configuration, then the project root.
  static const List<String> defineDirs = [
    'config',
    'configs',
    'dart_defines',
    'dart_define',
    'defines',
    'env',
    'environments',
    '',
  ];

  /// Words that may surround the environment name, as in `.env.staging` or
  /// `dart_define.prod.json`.
  static const Set<String> _fillerWords = {
    'env',
    'config',
    'dart',
    'define',
    'defines',
    'dartdefine',
    'dartdefines',
    'app',
    'vars',
  };

  /// Project-relative path of the best define file for [env], or null.
  ///
  /// A file qualifies when it holds at least one key the app reads. If the code
  /// reads none, only environment-named files in a config folder qualify, so a
  /// root `.env` full of tooling secrets is never compiled into the app.
  static String? findDefineFile(
    String projectPath,
    EnvironmentProfile env,
    Set<String> appKeys,
  ) {
    final aliases = [...aliasesFor(env.id)];
    final flavor = env.flavor.trim().toLowerCase();
    final flavorIsOtherEnv = _envAliases.entries
        .any((entry) => entry.key != env.id && entry.value.contains(flavor));
    if (flavor.isNotEmpty && !flavorIsOtherEnv) aliases.add(flavor);

    String? best;
    var bestScore = 0;
    for (final dirName in defineDirs) {
      final dir = Directory(AppPaths.join(projectPath, dirName));
      final List<File> files;
      try {
        if (!dir.existsSync()) continue;
        files = dir.listSync(followLinks: false).whereType<File>().toList()
          ..sort((a, b) => a.path.compareTo(b.path));
      } catch (_) {
        continue;
      }
      for (final file in files) {
        final name = file.path.split('/').last;
        final words = name.toLowerCase().split(RegExp(r'[._\-]+')).where((w) => w.isNotEmpty).toList();
        final isJson = words.isNotEmpty && words.last == 'json';
        final isEnv = words.contains('env') || name.toLowerCase().endsWith('.env');
        if (!isJson && !isEnv) continue;
        if (isJson) words.removeLast();
        if (words.any(const {'example', 'sample', 'template', 'dist'}.contains)) continue;

        final named = words.where(aliases.contains).length == 1 &&
            words.every((w) => aliases.contains(w) || _fillerWords.contains(w));
        // A shared file such as `.env` or `dart_define.json`.
        final shared = words.isNotEmpty && words.every(_fillerWords.contains);
        if (!named && !shared) continue;

        final keys = readFileKeys(file, isJson: isJson);
        if (keys == null) continue;
        final overlap = keys.intersection(appKeys).length;
        if (overlap == 0 && !(appKeys.isEmpty && named && dirName.isNotEmpty)) continue;

        final score = (named ? 1000 : 1) + overlap;
        if (score > bestScore) {
          bestScore = score;
          best = dirName.isEmpty ? name : '$dirName/$name';
        }
      }
    }
    return best;
  }

  /// Top-level keys of a define file; null when it can't be one.
  static Set<String>? readFileKeys(File file, {required bool isJson}) {
    try {
      if (file.lengthSync() > 256 * 1024) return null;
      final content = file.readAsStringSync();
      if (!isJson) {
        return RegExp(r'^\s*(?:export\s+)?([A-Za-z_][A-Za-z0-9_.]*)\s*=', multiLine: true)
            .allMatches(content)
            .map((m) => m.group(1)!)
            .toSet();
      }
      final decoded = jsonDecode(content);
      if (decoded is! Map) return null;
      // Service account keys must never end up inside an app binary.
      if (decoded.containsKey('private_key')) return null;
      if (decoded.values.any((value) => value is Map || value is List)) return null;
      return decoded.keys.map((key) => '$key').toSet();
    } catch (_) {
      return null;
    }
  }

  static final RegExp _fromEnvironment = RegExp(
    r'''\b(String|bool|int)\s*\.\s*(?:fromEnvironment|hasEnvironment)\s*\(\s*['"]([^'"$]+)['"]''',
  );

  /// Scans `lib/` and local `packages/*/lib/` for compile-time keys.
  static Future<({Set<String> keys, Set<String> stringKeys, Map<String, Set<String>> selectorValues})>
      _readCode(String projectPath) async {
    final roots = <String>[AppPaths.join(projectPath, 'lib')];
    final packages = Directory(AppPaths.join(projectPath, 'packages'));
    final keys = <String>{};
    final stringKeys = <String>{};
    final selectorValues = <String, Set<String>>{};
    final caseLabel = RegExp(r'''\bcase\s+['"]([^'"$]+)['"]''');
    try {
      if (packages.existsSync()) {
        for (final package in packages.listSync(followLinks: false).whereType<Directory>()) {
          roots.add('${package.path}/lib');
        }
      }
    } catch (_) {}
    for (final root in roots) {
      final dir = Directory(root);
      try {
        if (!dir.existsSync()) continue;
        for (final file in dir.listSync(recursive: true, followLinks: false)) {
          if (file is! File || !file.path.endsWith('.dart')) continue;
          final content = await file.readAsString();
          for (final match in _fromEnvironment.allMatches(content)) {
            keys.add(match.group(2)!);
            if (match.group(1) == 'String') stringKeys.add(match.group(2)!);
          }
          // The switch often lives in another file that still names the key.
          for (final key in _selectorKeys) {
            if (!content.contains("'$key'") && !content.contains('"$key"')) continue;
            (selectorValues[key] ??= {})
                .addAll(caseLabel.allMatches(stripComments(content)).map((m) => m.group(1)!));
          }
        }
      } catch (_) {}
    }
    selectorValues.removeWhere((key, values) => !stringKeys.contains(key) || values.isEmpty);
    return (keys: keys, stringKeys: stringKeys, selectorValues: selectorValues);
  }

  // ------------------------------------------------------------------ Android

  static ({String? id, Map<String, String?> flavors, bool unparsed}) _detectAndroid(
    String projectPath,
  ) {
    // Flavors may live in a second script (e.g. flavorizr.gradle.kts).
    final sources = <String>[];
    final appDir = Directory(AppPaths.join(projectPath, 'android/app'));
    try {
      if (appDir.existsSync()) {
        final files = appDir
            .listSync(followLinks: false)
            .whereType<File>()
            .where((f) => f.path.endsWith('.gradle') || f.path.endsWith('.gradle.kts'))
            .toList()
          ..sort((a, b) => a.path.compareTo(b.path));
        for (final file in files) {
          sources.add(file.readAsStringSync());
        }
      }
    } catch (_) {}
    final source = sources.join('\n');
    final parsed = parseGradle(source);
    return (
      id: parsed.id,
      flavors: parsed.flavors,
      unparsed: parsed.flavors.isEmpty && stripComments(source).contains('productFlavors'),
    );
  }

  static final RegExp _appId =
      RegExp(r'''\bapplicationId\b(?:\s*=\s*|\s*\(\s*|\s+)(?:["']([^"'$]+)["'])?''');

  static ({String? id, Map<String, String?> flavors}) parseGradle(String source) {
    final text = stripComments(source);

    String? defaultId;
    final defaults = _block(text, 'defaultConfig');
    if (defaults != null) defaultId = _appId.firstMatch(defaults)?.group(1);
    // Without any applicationId, the Android Gradle plugin uses the namespace.
    if (!_appId.hasMatch(text)) {
      defaultId = RegExp(r'''\bnamespace\b\s*=?\s*["']([^"'$]+)["']''').firstMatch(text)?.group(1);
    }

    String suffixOf(String? body) =>
        RegExp(r'''\bapplicationIdSuffix\b\s*=?\s*["']([^"'$]+)["']''')
            .firstMatch(body ?? '')
            ?.group(1) ??
        '';

    final releaseSuffix = suffixOf(_children(_block(text, 'buildTypes') ?? '')['release']);

    final flavors = <String, String?>{};
    _children(_block(text, 'productFlavors') ?? '').forEach((name, body) {
      final override = _appId.firstMatch(body);
      final base = override != null ? override.group(1) : defaultId;
      flavors[name] = base == null ? null : '$base${suffixOf(body)}$releaseSuffix';
    });

    return (
      id: defaultId == null ? null : '$defaultId$releaseSuffix',
      flavors: flavors,
    );
  }

  // ---------------------------------------------------------------------- iOS

  static ({String? id, Map<String, String?> flavors, bool unparsed}) _detectIos(
    String projectPath,
  ) {
    const none = (id: null, flavors: <String, String?>{}, unparsed: false);
    const failed = (id: null, flavors: <String, String?>{}, unparsed: true);
    final ios = AppPaths.join(projectPath, 'ios');
    try {
      final pbxFile = File('$ios/Runner.xcodeproj/project.pbxproj');
      if (!pbxFile.existsSync()) return none;
      final objects = _pbxObjects(stripComments(pbxFile.readAsStringSync()));

      String? field(String body, String name) =>
          RegExp('\\b$name\\s*=\\s*("[^"]*"|[^;{}()]+);').firstMatch(body)?.group(1)?.replaceAll('"', '').trim();

      // Configuration name → object body, for the given configuration list.
      Map<String, String> configs(String? listId) {
        final list = objects[listId] ?? '';
        final ids = RegExp(r'buildConfigurations\s*=\s*\(([^)]*)\)').firstMatch(list)?.group(1) ?? '';
        final result = <String, String>{};
        for (final id in ids.split(',').map((s) => s.trim()).where((s) => s.isNotEmpty)) {
          final body = objects[id];
          final name = body == null ? null : field(body, 'name');
          if (name != null) result[name] = body!;
        }
        return result;
      }

      // Only the app target: extensions and test bundles have their own ids.
      final apps = objects.values
          .where((body) =>
              field(body, 'isa') == 'PBXNativeTarget' &&
              field(body, 'productType') == 'com.apple.product-type.application')
          .toList();
      if (apps.isEmpty) return failed;
      final app = apps.firstWhere((body) => field(body, 'name') == 'Runner', orElse: () => apps.first);
      final project = objects.values.firstWhere((body) => field(body, 'isa') == 'PBXProject', orElse: () => '');
      final targetConfigs = configs(field(app, 'buildConfigurationList'));
      final projectConfigs = configs(field(project, 'buildConfigurationList'));

      final plistFile = File('$ios/Runner/Info.plist');
      final plistId = plistFile.existsSync()
          ? RegExp(r'<key>CFBundleIdentifier</key>\s*<string>([^<]*)</string>')
              .firstMatch(plistFile.readAsStringSync())
              ?.group(1)
          : null;

      String? idOf(String configName) {
        final vars = <String, String>{};
        for (final body in [projectConfigs[configName], targetConfigs[configName]]) {
          if (body == null) continue;
          final baseRef = field(body, 'baseConfigurationReference');
          final basePath = baseRef == null ? null : field(objects[baseRef] ?? '', 'path');
          if (basePath != null) {
            for (final candidate in ['$ios/$basePath', '$ios/Flutter/$basePath', '$ios/Runner/$basePath']) {
              if (!File(candidate).existsSync()) continue;
              _readXcconfig(File(candidate), vars, 0);
              break;
            }
          }
          for (final setting
              in RegExp(r'^\s*([A-Za-z_][A-Za-z0-9_]*)\s*=\s*("[^"]*"|[^;{}()\n]+);', multiLine: true)
                  .allMatches(body)) {
            vars[setting.group(1)!] = setting.group(2)!.replaceAll('"', '').trim();
          }
        }
        var value = plistId ?? r'$(PRODUCT_BUNDLE_IDENTIFIER)';
        final reference = RegExp(r'\$[({]([A-Za-z_][A-Za-z0-9_]*)[)}]');
        for (var i = 0; i < 6 && reference.hasMatch(value); i++) {
          value = value.replaceAllMapped(reference, (m) => vars[m.group(1)] ?? m.group(0)!);
        }
        return value.isEmpty || value.contains(r'$') ? null : value;
      }

      final flavors = <String, String?>{};
      for (final name in targetConfigs.keys) {
        if (name.startsWith('Release-')) flavors[name.substring('Release-'.length)] = idOf(name);
      }
      return (
        id: targetConfigs.containsKey('Release') ? idOf('Release') : null,
        flavors: flavors,
        unparsed: !targetConfigs.containsKey('Release') && flavors.isEmpty,
      );
    } catch (_) {
      return failed;
    }
  }

  static void _readXcconfig(File file, Map<String, String> vars, int depth) {
    if (depth > 4 || !file.existsSync()) return;
    for (final line in file.readAsLinesSync()) {
      final include = RegExp(r'^\s*#include\??\s*"([^"]+)"').firstMatch(line);
      if (include != null) {
        _readXcconfig(File(AppPaths.join(file.parent.path, include.group(1)!)), vars, depth + 1);
        continue;
      }
      final setting = RegExp(r'^\s*([A-Za-z_][A-Za-z0-9_]*)\s*=\s*(.*?)\s*(?://.*)?$').firstMatch(line);
      if (setting != null) vars[setting.group(1)!] = setting.group(2)!.replaceAll(';', '').trim();
    }
  }

  static Map<String, String> _pbxObjects(String text) {
    final objects = <String, String>{};
    for (final match in RegExp(r'^\s*([A-Za-z0-9]+)\s*=\s*\{', multiLine: true).allMatches(text)) {
      final body = text.substring(match.end, _closingBrace(text, match.end));
      if (body.trimLeft().startsWith('isa')) objects[match.group(1)!] = body;
    }
    return objects;
  }

  // ------------------------------------------------------------- text helpers

  /// Removes `//` and `/* */` comments while leaving string literals intact.
  static String stripComments(String source) {
    final out = StringBuffer();
    var i = 0;
    String? quote;
    while (i < source.length) {
      final char = source[i];
      final next = i + 1 < source.length ? source[i + 1] : '';
      if (quote != null) {
        out.write(char);
        if (char == '\\' && next.isNotEmpty) {
          out.write(next);
          i += 2;
          continue;
        }
        if (char == quote || char == '\n') quote = null;
        i++;
      } else if (char == '/' && next == '/') {
        while (i < source.length && source[i] != '\n') {
          i++;
        }
      } else if (char == '/' && next == '*') {
        final end = source.indexOf('*/', i + 2);
        i = end < 0 ? source.length : end + 2;
        out.write(' ');
      } else {
        if (char == '"' || char == "'") quote = char;
        out.write(char);
        i++;
      }
    }
    return out.toString();
  }

  /// Index of the brace closing the block that starts at [from].
  static int _closingBrace(String text, int from) {
    var depth = 1;
    String? quote;
    for (var i = from; i < text.length; i++) {
      final char = text[i];
      if (quote != null) {
        if (char == '\\') {
          i++;
        } else if (char == quote || char == '\n') {
          quote = null;
        }
      } else if (char == '"' || char == "'") {
        quote = char;
      } else if (char == '{') {
        depth++;
      } else if (char == '}') {
        depth--;
        if (depth == 0) return i;
      }
    }
    return text.length;
  }

  /// Body of the first `name { … }` block, or null.
  static String? _block(String text, String name) {
    final match = RegExp('\\b$name\\s*\\{').firstMatch(text);
    if (match == null) return null;
    return text.substring(match.end, _closingBrace(text, match.end));
  }

  /// Named child blocks of a container such as `productFlavors`, written as
  /// `dev {`, `create("dev") {` or `val dev by creating {`.
  static Map<String, String> _children(String body) {
    final children = <String, String>{};
    var start = 0;
    while (true) {
      final open = body.indexOf('{', start);
      if (open < 0) return children;
      final header = body.substring(start, open).trimRight().split(RegExp(r'[\n;]')).last.trim();
      final match = RegExp(r'''(?:create|register|getByName|named|maybeCreate)\s*\(\s*["']([^"']+)["']\s*\)$''')
              .firstMatch(header) ??
          RegExp(r'^val\s+(\w+)\s+by\s+\w+$').firstMatch(header) ??
          RegExp(r'''^["']?(\w+)["']?$''').firstMatch(header);
      final end = _closingBrace(body, open + 1);
      if (match != null) children[match.group(1)!] = body.substring(open + 1, end);
      if (end >= body.length) return children;
      start = end + 1;
    }
  }
}
