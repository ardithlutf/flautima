import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

class ZipEntry {
  const ZipEntry({
    required this.name,
    required this.method,
    required this.compressedSize,
    required this.size,
    required this.headerOffset,
  });

  final String name;

  /// 0 stored, 8 deflated.
  final int method;
  final int compressedSize;
  final int size;
  final int headerOffset;

  bool get stored => method == 0;
  bool get isDirectory => name.endsWith('/');
}

/// Random access into a zip (APK, AAB, IPA) without loading it whole. Entry
/// names are only ever used as labels; nothing is extracted to disk.
class ZipReader {
  ZipReader._(this._file, this.length);

  static const int maxEntryBytes = 256 * 1024 * 1024;
  static const int _chunk = 64 * 1024;

  final RandomAccessFile _file;
  final int length;
  final List<ZipEntry> entries = [];
  final Map<String, ZipEntry> _byName = {};

  /// An APK's signing block ends right before this.
  int centralDirectoryOffset = 0;

  static ZipReader open(String path) {
    final file = File(path).openSync();
    try {
      final reader = ZipReader._(file, file.lengthSync());
      reader._readDirectory();
      return reader;
    } on RangeError {
      file.closeSync();
      throw const FormatException('The zip file is damaged');
    } catch (_) {
      file.closeSync();
      rethrow;
    }
  }

  void close() => _file.closeSync();

  ZipEntry? operator [](String name) => _byName[name];

  Uint8List readAt(int offset, int count) {
    if (offset < 0 || count < 0 || offset + count > length) {
      throw const FormatException('The zip file is truncated');
    }
    _file.setPositionSync(offset);
    final bytes = _file.readSync(count);
    if (bytes.length != count) throw const FormatException('The zip file is truncated');
    return bytes;
  }

  void _readDirectory() {
    if (length < 22) throw const FormatException('Not a zip file');
    // The end record is last, followed by a comment of at most 64 KB.
    final tailStart = length > 65557 ? length - 65557 : 0;
    final tail = readAt(tailStart, length - tailStart);
    final view = ByteData.sublistView(tail);
    var end = -1;
    for (var i = tail.length - 22; i >= 0; i--) {
      if (view.getUint32(i, Endian.little) == 0x06054b50) {
        end = i;
        break;
      }
    }
    if (end < 0) throw const FormatException('Not a zip file');
    var count = view.getUint16(end + 10, Endian.little);
    var size = view.getUint32(end + 12, Endian.little);
    var offset = view.getUint32(end + 16, Endian.little);
    if (count == 0xFFFF || size == 0xFFFFFFFF || offset == 0xFFFFFFFF) {
      final locator = tailStart + end - 20;
      final pointer = ByteData.sublistView(readAt(locator, 20));
      if (pointer.getUint32(0, Endian.little) != 0x07064b50) {
        throw const FormatException('The ZIP64 directory is missing');
      }
      final record = ByteData.sublistView(readAt(pointer.getUint64(8, Endian.little), 56));
      if (record.getUint32(0, Endian.little) != 0x06064b50) {
        throw const FormatException('The ZIP64 directory is damaged');
      }
      count = record.getUint64(32, Endian.little);
      size = record.getUint64(40, Endian.little);
      offset = record.getUint64(48, Endian.little);
    }
    centralDirectoryOffset = offset;

    final directory = readAt(offset, size);
    final data = ByteData.sublistView(directory);
    var at = 0;
    for (var i = 0; i < count; i++) {
      if (at + 46 > directory.length || data.getUint32(at, Endian.little) != 0x02014b50) {
        throw const FormatException('The zip directory is damaged');
      }
      final method = data.getUint16(at + 10, Endian.little);
      var compressed = data.getUint32(at + 20, Endian.little);
      var full = data.getUint32(at + 24, Endian.little);
      final nameLength = data.getUint16(at + 28, Endian.little);
      final extraLength = data.getUint16(at + 30, Endian.little);
      final commentLength = data.getUint16(at + 32, Endian.little);
      var header = data.getUint32(at + 42, Endian.little);
      final name = utf8.decode(
        Uint8List.sublistView(directory, at + 46, at + 46 + nameLength),
        allowMalformed: true,
      );
      // ZIP64 keeps the values that did not fit in an extra field, in order.
      var extra = at + 46 + nameLength;
      final extraEnd = extra + extraLength;
      while (extra + 4 <= extraEnd) {
        final id = data.getUint16(extra, Endian.little);
        final fieldLength = data.getUint16(extra + 2, Endian.little);
        if (id == 0x0001) {
          var value = extra + 4;
          int next() {
            final read = data.getUint64(value, Endian.little);
            value += 8;
            return read;
          }

          if (full == 0xFFFFFFFF) full = next();
          if (compressed == 0xFFFFFFFF) compressed = next();
          if (header == 0xFFFFFFFF) header = next();
        }
        extra += 4 + fieldLength;
      }
      final entry = ZipEntry(
        name: name,
        method: method,
        compressedSize: compressed,
        size: full,
        headerOffset: header,
      );
      if (!entry.isDirectory) {
        entries.add(entry);
        _byName[name] = entry;
      }
      at = extraEnd + commentLength;
    }
  }

  /// Where the entry's bytes start; the local header's lengths may differ from
  /// the directory's (that is how alignment padding is added).
  int dataOffset(ZipEntry entry) {
    final header = ByteData.sublistView(readAt(entry.headerOffset, 30));
    if (header.getUint32(0, Endian.little) != 0x04034b50) {
      throw FormatException('Damaged entry ${entry.name}');
    }
    return entry.headerOffset +
        30 +
        header.getUint16(26, Endian.little) +
        header.getUint16(28, Endian.little);
  }

  /// The entry's content, or only about its first [limit] bytes.
  Uint8List read(ZipEntry entry, {int? limit}) {
    final wanted = limit == null || limit > entry.size ? entry.size : limit;
    if (wanted > maxEntryBytes) throw FormatException('${entry.name} is too large to read');
    final start = dataOffset(entry);
    if (entry.stored) return readAt(start, wanted);
    if (entry.method != 8) throw FormatException('${entry.name} uses an unknown compression');

    final filter = RawZLibFilter.inflateFilter(raw: true);
    final output = BytesBuilder(copy: false);
    var consumed = 0;
    while (consumed < entry.compressedSize && output.length < wanted) {
      final left = entry.compressedSize - consumed;
      final chunk = readAt(start + consumed, left < _chunk ? left : _chunk);
      consumed += chunk.length;
      filter.process(chunk, 0, chunk.length);
      List<int>? out;
      while ((out = filter.processed(flush: true)) != null) {
        output.add(out!);
        if (output.length > entry.size) {
          throw FormatException('${entry.name} is larger than it claims');
        }
      }
    }
    if (output.length < wanted) throw FormatException('${entry.name} is damaged');
    final bytes = output.takeBytes();
    return bytes.length == wanted ? bytes : Uint8List.sublistView(bytes, 0, wanted);
  }

  /// What a stored entry would take once compressed for download.
  int deflatedSize(ZipEntry entry) {
    final filter = RawZLibFilter.deflateFilter(level: 6, raw: true);
    final start = dataOffset(entry);
    var total = 0;
    var consumed = 0;
    void drain({required bool end}) {
      List<int>? out;
      while ((out = filter.processed(flush: false, end: end)) != null) {
        total += out!.length;
      }
    }

    while (consumed < entry.compressedSize) {
      final left = entry.compressedSize - consumed;
      final chunk = readAt(start + consumed, left < _chunk ? left : _chunk);
      consumed += chunk.length;
      filter.process(chunk, 0, chunk.length);
      drain(end: false);
    }
    drain(end: true);
    return total;
  }
}
