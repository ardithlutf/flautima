import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

/// Builders for the binary formats the analyzers read, so tests need no
/// Android SDK, Xcode or checked-in binaries.

Uint8List _le(int value, int bytes) =>
    Uint8List.fromList([for (var i = 0; i < bytes; i++) (value >> (8 * i)) & 0xFF]);

Uint8List u16(int value) => _le(value, 2);
Uint8List u32(int value) => _le(value, 4);
Uint8List u64(int value) => _le(value, 8);

Uint8List join(Iterable<List<int>> parts) {
  final out = BytesBuilder();
  for (final part in parts) {
    out.add(part);
  }
  return out.takeBytes();
}

/// [stored] names are not compressed; [align] pads those to a boundary, as
/// zipalign does. [beforeDirectory] is where an APK keeps its signing block.
Uint8List zipBytes(
  Map<String, List<int>> files, {
  Set<String> stored = const {},
  int? align,
  List<int> beforeDirectory = const [],
}) {
  final body = BytesBuilder();
  final directory = BytesBuilder();
  for (final entry in files.entries) {
    final name = utf8.encode(entry.key);
    final raw = entry.value;
    final isStored = stored.contains(entry.key);
    final data = isStored ? raw : ZLibEncoder(raw: true).convert(raw);
    final offset = body.length;
    var padding = 0;
    if (isStored && align != null) {
      padding = (align - (offset + 30 + name.length) % align) % align;
    }
    List<int> shared(int extra) => join([
          u16(20), u16(0), u16(isStored ? 0 : 8), u16(0), u16(0), u32(0), //
          u32(data.length), u32(raw.length), u16(name.length), u16(extra),
        ]);
    body.add(join([u32(0x04034b50), shared(padding), name, Uint8List(padding), data]));
    directory.add(join([
      u32(0x02014b50), u16(20), shared(0), u16(0), u16(0), u16(0), u32(0), u32(offset), name, //
    ]));
  }
  body.add(beforeDirectory);
  final start = body.length;
  final entries = directory.takeBytes();
  body.add(entries);
  body.add(join([
    u32(0x06054b50), u16(0), u16(0), u16(files.length), u16(files.length), //
    u32(entries.length), u32(start), u16(0),
  ]));
  return body.takeBytes();
}

/// An APK Signature Scheme v2 block holding one certificate.
Uint8List signingBlock(List<int> certificate) {
  Uint8List lp(List<int> value) => join([u32(value.length), value]);
  final signedData = join([lp(const []), lp(lp(certificate))]);
  final value = lp(lp(lp(signedData)));
  final pair = join([u64(4 + value.length), u32(0x7109871a), value]);
  final size = pair.length + 24;
  return join([u64(size), pair, u64(size), ascii.encode('APK Sig Block 42')]);
}

/// An element for [binaryXml] and [protoXml].
class Xml {
  Xml(this.name, [this.attributes = const {}, this.children = const []]);

  final String name;
  final Map<String, Object> attributes;
  final List<Xml> children;
}

/// Android's compiled XML, as found in an APK. Attributes named in
/// [strippedIds] lose their name and keep only the resource id.
Uint8List binaryXml(Xml root, {bool utf8Strings = false, Map<String, int> strippedIds = const {}}) {
  final strings = <String>[for (final key in strippedIds.keys) key];
  int intern(String value) {
    final found = strings.indexOf(value, strippedIds.length);
    if (found >= 0) return found;
    strings.add(value);
    return strings.length - 1;
  }

  final elements = BytesBuilder();
  void write(Xml node) {
    final attributes = BytesBuilder();
    for (final entry in node.attributes.entries) {
      final value = entry.value;
      final stripped = strippedIds.keys.toList().indexOf(entry.key);
      final name = stripped >= 0 ? stripped : intern(entry.key);
      final (raw, type, data) = switch (value) {
        final bool flag => (0xFFFFFFFF, 0x12, flag ? 0xFFFFFFFF : 0),
        final int number => (0xFFFFFFFF, 0x10, number),
        _ => (intern('$value'), 0x03, intern('$value')),
      };
      attributes.add(join([
        u32(0xFFFFFFFF), u32(name), u32(raw), u16(8), [0, type], u32(data), //
      ]));
    }
    final bytes = attributes.takeBytes();
    final name = intern(node.name);
    elements.add(join([
      u16(0x0102), u16(16), u32(36 + bytes.length), u32(1), u32(0xFFFFFFFF), //
      u32(0xFFFFFFFF), u32(name), u16(20), u16(20), u16(node.attributes.length), //
      u16(0), u16(0), u16(0), bytes,
    ]));
    for (final child in node.children) {
      write(child);
    }
    elements.add(join([
      u16(0x0103), u16(16), u32(24), u32(1), u32(0xFFFFFFFF), u32(0xFFFFFFFF), u32(name), //
    ]));
  }

  write(root);

  // Stripped names are blank in the pool; their ids are in the resource map.
  final pool = [for (var i = 0; i < strings.length; i++) i < strippedIds.length ? '' : strings[i]];
  final offsets = BytesBuilder();
  final data = BytesBuilder();
  for (final value in pool) {
    offsets.add(u32(data.length));
    if (utf8Strings) {
      final encoded = utf8.encode(value);
      data.add(join([
        [value.length, encoded.length],
        encoded,
        [0],
      ]));
    } else {
      data.add(join([u16(value.length), for (final unit in value.codeUnits) u16(unit), u16(0)]));
    }
  }
  while (data.length % 4 != 0) {
    data.addByte(0);
  }
  final offsetBytes = offsets.takeBytes();
  final dataBytes = data.takeBytes();
  final stringChunk = join([
    u16(0x0001), u16(28), u32(28 + offsetBytes.length + dataBytes.length), u32(pool.length), //
    u32(0), u32(utf8Strings ? 0x100 : 0), u32(28 + offsetBytes.length), u32(0),
    offsetBytes, dataBytes,
  ]);
  final resourceMap = join([
    u16(0x0180), u16(8), u32(8 + strippedIds.length * 4), //
    for (final id in strippedIds.values) u32(id),
  ]);
  final chunks = join([stringChunk, resourceMap, elements.takeBytes()]);
  return join([u16(0x0003), u16(8), u32(8 + chunks.length), chunks]);
}

Uint8List _varint(int value) {
  final out = <int>[];
  var rest = value;
  while (rest > 0x7F) {
    out.add((rest & 0x7F) | 0x80);
    rest >>= 7;
  }
  out.add(rest);
  return Uint8List.fromList(out);
}

/// One protobuf field: an int is a varint, bytes are length delimited.
Uint8List proto(int number, Object value) {
  if (value is int) return join([_varint(number << 3), _varint(value)]);
  final bytes = value is String ? utf8.encode(value) : value as List<int>;
  return join([_varint(number << 3 | 2), _varint(bytes.length), bytes]);
}

/// aapt2's protobuf XML, as found in an app bundle.
Uint8List protoXml(Xml node) => proto(
      1,
      join([
        proto(3, node.name),
        for (final entry in node.attributes.entries)
          proto(4, join([proto(2, entry.key), proto(3, '${entry.value}')])),
        for (final child in node.children) proto(5, protoXml(child)),
      ]),
    );

/// `BundleConfig` asking for uncompressed libraries at [alignment] (1 is
/// 4 KB, 2 is 16 KB).
Uint8List bundleConfig(int alignment) =>
    proto(2, proto(2, join([proto(1, 1), proto(2, alignment)])));

class Segment {
  const Segment(this.type, this.address, this.memory, {this.align = 0x4000});

  const Segment.load(int address, int memory, {int align = 0x4000})
      : this(1, address, memory, align: align);

  const Segment.relro(int address, int memory) : this(0x6474e552, address, memory, align: 1);

  final int type;
  final int address;
  final int memory;
  final int align;
}

Uint8List elf(List<Segment> segments, {bool is64 = true}) {
  final header = Uint8List(is64 ? 64 : 52);
  header.setAll(0, [0x7F, 0x45, 0x4C, 0x46, is64 ? 2 : 1, 1, 1]);
  final data = ByteData.sublistView(header);
  if (is64) {
    data.setUint64(0x20, 64, Endian.little);
    data.setUint16(0x36, 56, Endian.little);
    data.setUint16(0x38, segments.length, Endian.little);
  } else {
    data.setUint32(0x1C, 52, Endian.little);
    data.setUint16(0x2A, 32, Endian.little);
    data.setUint16(0x2C, segments.length, Endian.little);
  }
  return join([
    header,
    for (final s in segments)
      if (is64)
        join([
          u32(s.type), u32(0), u64(s.address), u64(s.address), u64(s.address), //
          u64(s.memory), u64(s.memory), u64(s.align),
        ])
      else
        join([
          u32(s.type), u32(s.address), u32(s.address), u32(s.address), //
          u32(s.memory), u32(s.memory), u32(0), u32(s.align),
        ]),
  ]);
}

Uint8List dex({required int methods, int fields = 0, int classes = 0}) {
  final bytes = Uint8List(112)..setAll(0, ascii.encode('dex\n039'));
  final data = ByteData.sublistView(bytes);
  data.setUint32(0x50, fields, Endian.little);
  data.setUint32(0x58, methods, Endian.little);
  data.setUint32(0x60, classes, Endian.little);
  return bytes;
}

/// A throwaway self-signed certificate, made with macOS's own openssl.
class TestSigner {
  TestSigner(this.folder, {String subject = '/C=US/O=Test/CN=Release', int days = 3650}) {
    _run([
      'req', '-x509', '-newkey', 'rsa:2048', '-nodes', '-keyout', '$folder/key.pem', //
      '-out', '$folder/cert.pem', '-days', '$days', '-subj', subject,
    ]);
    _run(['x509', '-in', '$folder/cert.pem', '-outform', 'DER', '-out', '$folder/cert.der']);
  }

  final String folder;

  Uint8List get certificate => File('$folder/cert.der').readAsBytesSync();

  /// A PKCS#7 signature carrying [content], like a `.mobileprovision`.
  Uint8List sign(String content) {
    File('$folder/content').writeAsStringSync(content);
    _run([
      'smime', '-sign', '-nodetach', '-binary', '-outform', 'DER', '-signer', '$folder/cert.pem', //
      '-inkey', '$folder/key.pem', '-in', '$folder/content', '-out', '$folder/signed',
    ]);
    return File('$folder/signed').readAsBytesSync();
  }

  static void _run(List<String> arguments) {
    final result = Process.runSync('/usr/bin/openssl', arguments);
    if (result.exitCode != 0) throw StateError('openssl failed: ${result.stderr}');
  }
}

/// Writes [files] (relative path to content) under [root].
void writeFiles(String root, Map<String, String> files) {
  for (final entry in files.entries) {
    File('$root/${entry.key}')
      ..createSync(recursive: true)
      ..writeAsStringSync(entry.value);
  }
}
