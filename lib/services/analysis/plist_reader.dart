import 'dart:convert';
import 'dart:typed_data';

import 'system_tool.dart';

/// Reads any property list (binary or XML) through `plutil`.
Future<Map<String, dynamic>> readPlist(Uint8List bytes) async {
  final xml = await runSystemTool('/usr/bin/plutil', ['-convert', 'xml1', '-o', '-', '-'], bytes);
  return parseXmlPlist(utf8.decode(xml, allowMalformed: true));
}

/// Parses an XML property list: `<data>` stays base64, `<date>` becomes a
/// [DateTime].
Map<String, dynamic> parseXmlPlist(String xml) {
  final start = xml.indexOf('<plist');
  if (start < 0) throw const FormatException('Not a property list');
  final tags = RegExp(r'<(/?)([a-z]+)[^>]*?(/?)>').allMatches(xml, start).iterator;
  tags.moveNext(); // <plist>

  RegExpMatch next() {
    if (!tags.moveNext()) throw const FormatException('The property list is cut short');
    return tags.current;
  }

  String text(RegExpMatch open) {
    if (open.group(3) == '/') return '';
    final close = next();
    return _decodeEntities(xml.substring(open.end, close.start));
  }

  dynamic value(RegExpMatch tag) {
    final selfClosing = tag.group(3) == '/';
    switch (tag.group(2)) {
      case 'dict':
        final map = <String, dynamic>{};
        while (!selfClosing) {
          final key = next();
          if (key.group(1) == '/') break;
          map[text(key)] = value(next());
        }
        return map;
      case 'array':
        final list = <dynamic>[];
        while (!selfClosing) {
          final item = next();
          if (item.group(1) == '/') break;
          list.add(value(item));
        }
        return list;
      case 'true':
        return true;
      case 'false':
        return false;
      case 'integer':
        return int.tryParse(text(tag).trim()) ?? 0;
      case 'real':
        return double.tryParse(text(tag).trim()) ?? 0.0;
      case 'date':
        return DateTime.tryParse(text(tag).trim());
      case 'data':
        return text(tag).replaceAll(RegExp(r'\s'), '');
      default:
        return text(tag);
    }
  }

  final result = value(next());
  if (result is! Map<String, dynamic>) throw const FormatException('The property list is not a dictionary');
  return result;
}

String _decodeEntities(String text) => text.replaceAllMapped(
      RegExp(r'&(#x[0-9a-fA-F]+|#\d+|amp|lt|gt|quot|apos);'),
      (match) {
        final entity = match.group(1)!;
        if (entity.startsWith('#x')) {
          return String.fromCharCode(int.parse(entity.substring(2), radix: 16));
        }
        if (entity.startsWith('#')) return String.fromCharCode(int.parse(entity.substring(1)));
        return const {'amp': '&', 'lt': '<', 'gt': '>', 'quot': '"', 'apos': "'"}[entity]!;
      },
    );
