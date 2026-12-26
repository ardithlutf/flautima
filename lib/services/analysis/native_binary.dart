import 'dart:typed_data';

class ElfInfo {
  const ElfInfo({required this.is64, required this.loadAlignment, required this.relroAligned});

  final bool is64;

  /// Smallest `p_align` of the LOAD segments.
  final int loadAlignment;

  /// Whether the read-only-after-relocation range is safe with 16 KB pages.
  final bool relroAligned;
}

const int _page = 0x4000;
const int _ptLoad = 1;
const int _ptGnuRelro = 0x6474e552;

({bool is64, int offset, int entry, int count})? _elfHeader(Uint8List bytes) {
  if (bytes.length < 52 ||
      bytes[0] != 0x7F ||
      bytes[1] != 0x45 ||
      bytes[2] != 0x4C ||
      bytes[3] != 0x46 ||
      bytes[5] != 1) {
    return null; // Not a little-endian ELF file.
  }
  final data = ByteData.sublistView(bytes);
  final is64 = bytes[4] == 2;
  if (is64 && bytes.length < 64) return null;
  return (
    is64: is64,
    offset: is64 ? data.getUint64(0x20, Endian.little) : data.getUint32(0x1C, Endian.little),
    entry: data.getUint16(is64 ? 0x36 : 0x2A, Endian.little),
    count: data.getUint16(is64 ? 0x38 : 0x2C, Endian.little),
  );
}

/// How many bytes [parseElf] needs; null when this is not an ELF file.
int? elfHeadersEnd(Uint8List prefix) {
  final header = _elfHeader(prefix);
  return header == null ? null : header.offset + header.entry * header.count;
}

/// Reads the program headers; null when they are not within [bytes].
ElfInfo? parseElf(Uint8List bytes) {
  final header = _elfHeader(bytes);
  if (header == null) return null;
  final is64 = header.is64;
  final end = header.offset + header.entry * header.count;
  if (header.offset < 0 || header.entry < (is64 ? 56 : 32) || end > bytes.length) return null;

  final data = ByteData.sublistView(bytes);
  int word(int at) =>
      is64 ? data.getUint64(at, Endian.little) : data.getUint32(at, Endian.little);

  final loads = <(int, int)>[]; // (address, size in memory)
  (int, int)? relro;
  int? alignment;
  for (var i = 0; i < header.count; i++) {
    final at = header.offset + i * header.entry;
    final type = data.getUint32(at, Endian.little);
    if (type != _ptLoad && type != _ptGnuRelro) continue;
    final address = word(at + (is64 ? 16 : 8));
    final memory = word(at + (is64 ? 40 : 20));
    if (type == _ptLoad) {
      final align = word(at + (is64 ? 48 : 28));
      if (alignment == null || align < alignment) alignment = align;
      loads.add((address, memory));
    } else {
      relro = (address, memory);
    }
  }
  if (alignment == null) return null;

  var relroAligned = true;
  if (relro != null) {
    final relroEnd = relro.$1 + relro.$2;
    if (relroEnd % _page != 0) {
      // Still fine when nothing writable follows it in the same segment.
      relroAligned = !loads.any(
        (load) => relro!.$1 >= load.$1 && relro.$1 < load.$1 + load.$2 && load.$1 + load.$2 > relroEnd,
      );
    }
  }
  return ElfInfo(is64: is64, loadAlignment: alignment, relroAligned: relroAligned);
}

/// Reference counts from a DEX header; null when this is not a DEX file.
({int methods, int fields, int classes})? parseDexHeader(Uint8List bytes) {
  if (bytes.length < 112 || bytes[0] != 0x64 || bytes[1] != 0x65 || bytes[2] != 0x78) {
    return null;
  }
  final data = ByteData.sublistView(bytes);
  return (
    methods: data.getUint32(0x58, Endian.little),
    fields: data.getUint32(0x50, Endian.little),
    classes: data.getUint32(0x60, Endian.little),
  );
}
