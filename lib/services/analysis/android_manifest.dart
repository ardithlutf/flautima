import 'dart:convert';
import 'dart:typed_data';

import '../../models/analysis/app_report.dart';
import 'store_rules.dart';

/// An element of a compiled AndroidManifest. Attribute names are local, so
/// `android:name` is `name`.
class ManifestNode {
  ManifestNode(this.name);

  final String name;
  final Map<String, String> attributes = {};
  final List<ManifestNode> children = [];

  Iterable<ManifestNode> named(String element) => children.where((c) => c.name == element);

  String? operator [](String attribute) => attributes[attribute];
}

/// Attribute names by resource id, for builds that strip the names.
const Map<int, String> _attributeIds = {
  0x01010001: 'label',
  0x01010003: 'name',
  0x01010006: 'permission',
  0x01010007: 'readPermission',
  0x01010008: 'writePermission',
  0x0101000f: 'debuggable',
  0x01010010: 'exported',
  0x0101020c: 'minSdkVersion',
  0x01010270: 'targetSdkVersion',
  0x01010271: 'maxSdkVersion',
  0x0101021b: 'versionCode',
  0x0101021c: 'versionName',
  0x01010272: 'testOnly',
  0x01010280: 'allowBackup',
  0x010104ea: 'extractNativeLibs',
  0x010104ec: 'usesCleartextTraffic',
  0x01010527: 'networkSecurityConfig',
  0x01010572: 'compileSdkVersion',
};

/// An APK stores binary XML, an app bundle stores protobuf.
ManifestNode parseManifest(Uint8List bytes) {
  try {
    final binary = bytes.length >= 4 && bytes[0] == 3 && bytes[1] == 0 && bytes[2] == 8;
    final root = binary ? _parseBinaryXml(bytes) : _parseProtoNode(bytes);
    if (root == null || root.name != 'manifest') {
      throw const FormatException('No <manifest> element');
    }
    return root;
  } on RangeError {
    throw const FormatException('The manifest is damaged');
  }
}

ManifestNode? _parseBinaryXml(Uint8List bytes) {
  final data = ByteData.sublistView(bytes);
  int u16(int at) => data.getUint16(at, Endian.little);
  int u32(int at) => data.getUint32(at, Endian.little);

  var strings = const <String>[];
  var resourceIds = const <int>[];
  final stack = <ManifestNode>[];
  ManifestNode? root;
  var at = u16(2);
  while (at + 8 <= bytes.length) {
    final type = u16(at);
    final headerSize = u16(at + 2);
    final size = u32(at + 4);
    if (size < 8 || at + size > bytes.length) break;
    if (type == 0x0001) {
      strings = _stringPool(bytes, at);
    } else if (type == 0x0180) {
      resourceIds = [for (var i = at + headerSize; i + 4 <= at + size; i += 4) u32(i)];
    } else if (type == 0x0102) {
      final body = at + headerSize;
      final node = ManifestNode(strings[u32(body + 4)]);
      final start = body + u16(body + 8);
      final step = u16(body + 10);
      for (var i = 0; i < u16(body + 12); i++) {
        final attribute = start + i * step;
        final nameIndex = u32(attribute + 4);
        final known = nameIndex < resourceIds.length ? _attributeIds[resourceIds[nameIndex]] : null;
        final name = known ?? strings[nameIndex];
        final raw = u32(attribute + 8);
        final dataType = bytes[attribute + 15];
        final value = u32(attribute + 16);
        node.attributes[name] = raw != 0xFFFFFFFF
            ? strings[raw]
            : switch (dataType) {
                0x01 => '@0x${value.toRadixString(16)}',
                0x03 => strings[value],
                0x11 => '0x${value.toRadixString(16)}',
                0x12 => value != 0 ? 'true' : 'false',
                _ => '${data.getInt32(attribute + 16, Endian.little)}',
              };
      }
      stack.isEmpty ? root ??= node : stack.last.children.add(node);
      stack.add(node);
    } else if (type == 0x0103 && stack.isNotEmpty) {
      stack.removeLast();
    }
    at += size;
  }
  return root;
}

List<String> _stringPool(Uint8List bytes, int chunk) {
  final data = ByteData.sublistView(bytes);
  int u16(int at) => data.getUint16(at, Endian.little);
  int u32(int at) => data.getUint32(at, Endian.little);

  final count = u32(chunk + 8);
  final isUtf8 = u32(chunk + 16) & 0x100 != 0;
  final base = chunk + u32(chunk + 20);
  final offsets = chunk + u16(chunk + 2);
  return List.generate(count, (i) {
    var at = base + u32(offsets + i * 4);
    if (isUtf8) {
      // Length in UTF-16 units, then in bytes; each takes one or two bytes.
      at += bytes[at] & 0x80 != 0 ? 2 : 1;
      var length = bytes[at++];
      if (length & 0x80 != 0) length = ((length & 0x7F) << 8) | bytes[at++];
      return utf8.decode(Uint8List.sublistView(bytes, at, at + length), allowMalformed: true);
    }
    var length = u16(at);
    at += 2;
    if (length & 0x8000 != 0) {
      length = ((length & 0x7FFF) << 16) | u16(at);
      at += 2;
    }
    return String.fromCharCodes([for (var c = 0; c < length; c++) u16(at + c * 2)]);
  });
}

/// One protobuf field: a number for varints, bytes for everything else.
class ProtoField {
  const ProtoField(this.number, this.value);

  final int number;
  final Object value;

  int get asInt => value is int ? value as int : 0;
  Uint8List get asBytes => value is Uint8List ? value as Uint8List : Uint8List(0);
  String get asString => utf8.decode(asBytes, allowMalformed: true);
}

List<ProtoField> readProto(Uint8List bytes) {
  final fields = <ProtoField>[];
  var at = 0;
  int varint() {
    var result = 0;
    for (var shift = 0; shift < 64; shift += 7) {
      if (at >= bytes.length) break;
      final byte = bytes[at++];
      result |= (byte & 0x7F) << shift;
      if (byte < 0x80) return result;
    }
    throw const FormatException('Damaged protobuf');
  }

  Uint8List take(int count) {
    if (count < 0 || at + count > bytes.length) throw const FormatException('Damaged protobuf');
    final out = Uint8List.sublistView(bytes, at, at + count);
    at += count;
    return out;
  }

  while (at < bytes.length) {
    final key = varint();
    final value = switch (key & 7) {
      0 => varint(),
      1 => take(8),
      2 => take(varint()),
      5 => take(4),
      _ => throw const FormatException('Damaged protobuf'),
    };
    fields.add(ProtoField(key >> 3, value));
  }
  return fields;
}

/// aapt2's `XmlNode { element = 1 }`.
ManifestNode? _parseProtoNode(Uint8List bytes, [int depth = 0]) {
  if (depth > 40) throw const FormatException('The manifest is nested too deeply');
  for (final field in readProto(bytes)) {
    if (field.number != 1) continue;
    final element = readProto(field.asBytes);
    final node = ManifestNode(
      element.where((f) => f.number == 3).map((f) => f.asString).firstOrNull ?? '',
    );
    for (final part in element) {
      if (part.number == 4) {
        _readProtoAttribute(part.asBytes, node);
      } else if (part.number == 5) {
        final child = _parseProtoNode(part.asBytes, depth + 1);
        if (child != null) node.children.add(child);
      }
    }
    return node;
  }
  return null; // A text node.
}

void _readProtoAttribute(Uint8List bytes, ManifestNode node) {
  var name = '';
  var value = '';
  var id = 0;
  Uint8List? compiled;
  for (final field in readProto(bytes)) {
    if (field.number == 2) name = field.asString;
    if (field.number == 3) value = field.asString;
    if (field.number == 5) id = field.asInt;
    if (field.number == 6) compiled = field.asBytes;
  }
  if (value.isEmpty && compiled != null) {
    // `Item { prim = 7 { int decimal = 6, int hex = 7, boolean = 8 } }`
    for (final item in readProto(compiled)) {
      if (item.number != 7) continue;
      for (final primitive in readProto(item.asBytes)) {
        if (primitive.number == 6 || primitive.number == 7) value = '${primitive.asInt}';
        if (primitive.number == 8) value = primitive.asInt != 0 ? 'true' : 'false';
      }
    }
  }
  node.attributes[_attributeIds[id] ?? name] = value;
}

/// Copies what matters from the manifest into [report].
void applyAndroidManifest(AppReport report, ManifestNode manifest) {
  int? number(String? value) => value == null
      ? null
      : (value.startsWith('0x') ? int.tryParse(value.substring(2), radix: 16) : int.tryParse(value));
  bool? flag(String? value) => value == null ? null : value == 'true';

  report
    ..manifestRead = true
    ..appId = manifest['package']
    ..versionName = manifest['versionName']
    ..versionCode = manifest['versionCode']
    ..compileSdk = number(manifest['compileSdkVersion']);

  for (final sdk in manifest.named('uses-sdk')) {
    report.minSdk = number(sdk['minSdkVersion']) ?? report.minSdk;
    report.targetSdk = number(sdk['targetSdkVersion']) ?? report.targetSdk;
  }

  final names = <String>{
    for (final element in manifest.children)
      if (element.name == 'uses-permission' || element.name == 'uses-permission-sdk-23')
        ?element['name'],
  }.toList()
    ..sort();
  report.permissions = [for (final name in names) StoreRules.describePermission(name)];

  for (final application in manifest.named('application')) {
    report
      ..debuggable = flag(application['debuggable']) ?? false
      ..testOnly = flag(application['testOnly']) ?? flag(manifest['testOnly']) ?? false
      ..cleartextTraffic = flag(application['usesCleartextTraffic'])
      ..allowBackup = flag(application['allowBackup'])
      ..networkSecurityConfig = application['networkSecurityConfig'] != null;
    final label = application['label'];
    if (label != null && !label.startsWith('@') && label.isNotEmpty) report.appName = label;

    for (final component in application.children) {
      final type = component.name;
      if (!const {'activity', 'activity-alias', 'service', 'receiver', 'provider'}.contains(type)) {
        continue;
      }
      if (component['exported'] != 'true') continue;
      // The launcher has to be exported.
      final launcher = component.named('intent-filter').any((filter) => filter
          .named('action')
          .any((action) => action['name'] == 'android.intent.action.MAIN'));
      if (launcher) continue;
      final permission = component['permission'] ??
          (type == 'provider'
              ? component['readPermission'] ?? component['writePermission']
              : null);
      report.exported.add(AppComponent(
        type: type,
        name: component['name'] ?? '(unnamed)',
        permission: permission,
      ));
    }
  }
}
