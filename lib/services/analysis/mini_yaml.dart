/// Reads the block-style YAML of `pubspec.yaml` and `pubspec.lock`: nested
/// maps, scalars, simple lists and one-line `{…}` maps. Not a general parser.
Map<String, dynamic> parseYaml(String source) {
  final lines = <(int, String)>[];
  int? blockIndent; // Inside a `|` or `>` block, whose text is skipped.
  for (final raw in source.split('\n')) {
    final line = raw.replaceAll('\r', '');
    final text = line.trimLeft();
    final indent = line.length - text.length;
    if (blockIndent != null) {
      if (text.isEmpty || indent > blockIndent) continue;
      blockIndent = null;
    }
    if (text.isEmpty || text.startsWith('#') || text == '---') continue;
    lines.add((indent, text.trimRight()));
    if (RegExp(r':\s+[|>][+-]?\d*$').hasMatch(text.trimRight())) blockIndent = indent;
  }

  var at = 0;
  dynamic read(int indent) {
    final map = <String, dynamic>{};
    final list = <dynamic>[];
    while (at < lines.length && lines[at].$1 >= indent) {
      final (depth, text) = lines[at];
      if (depth > indent) {
        at++; // Continuation of something not understood.
        continue;
      }
      if (text == '-' || text.startsWith('- ')) {
        list.add(_scalar(text.substring(1).trim()));
        at++;
        continue;
      }
      final match = RegExp(r'''^("[^"]*"|'[^']*'|[^:]+?)\s*:(?:\s+(.*))?$''').firstMatch(text);
      at++;
      if (match == null) continue;
      final key = _unquote(match.group(1)!);
      final value = _stripComment(match.group(2) ?? '');
      if (value.isNotEmpty) {
        map[key] = RegExp(r'^[|>][+-]?\d*$').hasMatch(value) ? '' : _scalar(value);
      } else if (at < lines.length &&
          (lines[at].$1 > indent || (lines[at].$1 == indent && lines[at].$2.startsWith('- ')))) {
        map[key] = read(lines[at].$1);
      } else {
        map[key] = null;
      }
    }
    return map.isEmpty && list.isNotEmpty ? list : map;
  }

  final result = read(lines.isEmpty ? 0 : lines.first.$1);
  return result is Map<String, dynamic> ? result : <String, dynamic>{};
}

String _stripComment(String value) {
  final text = value.trim();
  if (text.startsWith('#')) return '';
  if (text.startsWith('"') || text.startsWith("'")) {
    final end = text.indexOf(text[0], 1);
    return end < 0 ? text : text.substring(0, end + 1);
  }
  final hash = text.indexOf(' #');
  return hash < 0 ? text : text.substring(0, hash).trim();
}

String _unquote(String value) {
  final text = value.trim();
  if (text.length >= 2 &&
      ((text.startsWith('"') && text.endsWith('"')) ||
          (text.startsWith("'") && text.endsWith("'")))) {
    return text.substring(1, text.length - 1);
  }
  return text;
}

dynamic _scalar(String value) {
  if (value.startsWith('{') && value.endsWith('}')) {
    return <String, dynamic>{
      for (final entry in value.substring(1, value.length - 1).split(','))
        if (entry.contains(':'))
          _unquote(entry.substring(0, entry.indexOf(':'))):
              _unquote(entry.substring(entry.indexOf(':') + 1)),
    };
  }
  return _unquote(value);
}
