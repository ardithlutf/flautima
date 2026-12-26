import 'dart:io';
import 'dart:typed_data';

import 'package:flautima/services/analysis/android_manifest.dart';
import 'package:flautima/services/analysis/native_binary.dart';
import 'package:flautima/services/analysis/plist_reader.dart';
import 'package:flautima/services/analysis/signing_info.dart';
import 'package:flautima/services/analysis/zip_reader.dart';
import 'package:flutter_test/flutter_test.dart';

import 'fixtures.dart';

void main() {
  late Directory temp;

  setUp(() => temp = Directory.systemTemp.createTempSync('flautima_bin_'));
  tearDown(() => temp.deleteSync(recursive: true));

  String write(List<int> bytes, [String name = 'file.zip']) =>
      (File('${temp.path}/$name')..writeAsBytesSync(bytes)).path;

  group('ZipReader', () {
    final text = List.generate(300000, (i) => i % 7);

    test('reads stored and deflated entries, whole or in part', () {
      final zip = ZipReader.open(write(zipBytes(
        {'a.txt': text, 'b.bin': text, 'dir/': const []},
        stored: {'b.bin'},
        align: 16384,
      )));
      addTearDown(zip.close);
      expect(zip.entries.map((e) => e.name), ['a.txt', 'b.bin']);
      expect(zip.read(zip['a.txt']!), text);
      expect(zip.read(zip['a.txt']!, limit: 10), text.sublist(0, 10));
      expect(zip.read(zip['b.bin']!, limit: 10), text.sublist(0, 10));
      expect(zip['b.bin']!.stored, isTrue);
      expect(zip.dataOffset(zip['b.bin']!) % 16384, 0);
      expect(zip.deflatedSize(zip['b.bin']!), lessThan(text.length ~/ 10));
    });

    test('rejects files that are not zips, or cut short', () {
      expect(() => ZipReader.open(write('hello'.codeUnits)), throwsFormatException);
      expect(() => ZipReader.open(write(List.filled(100, 1))), throwsFormatException);
      final whole = zipBytes({'a.txt': text});
      expect(() => ZipReader.open(write(whole.sublist(0, whole.length - 30))),
          throwsFormatException);
    });

    test('rejects damaged content', () {
      final bytes = zipBytes({'a.txt': text});
      bytes.fillRange(40, 60, 0xFF);
      final zip = ZipReader.open(write(bytes));
      addTearDown(zip.close);
      expect(() => zip.read(zip['a.txt']!), throwsA(isA<Exception>()));
    });
  });

  group('manifest', () {
    final manifest = Xml('manifest', {'package': 'com.example.app', 'versionCode': 7}, [
      Xml('uses-sdk', {'minSdkVersion': 24, 'targetSdkVersion': 36}),
      Xml('application', {'debuggable': true}, [
        Xml('activity', {'name': '.Main', 'exported': true}),
      ]),
    ]);

    void check(ManifestNode root) {
      expect(root['package'], 'com.example.app');
      expect(root['versionCode'], '7');
      expect(root.named('uses-sdk').single['targetSdkVersion'], '36');
      final application = root.named('application').single;
      expect(application['debuggable'], 'true');
      expect(application.children.single['name'], '.Main');
    }

    test('reads the binary XML of an APK, in both string encodings', () {
      check(parseManifest(binaryXml(manifest)));
      check(parseManifest(binaryXml(manifest, utf8Strings: true)));
    });

    test('names attributes by resource id when the names were stripped', () {
      check(parseManifest(binaryXml(
        manifest,
        strippedIds: {'debuggable': 0x0101000f, 'targetSdkVersion': 0x01010270},
      )));
    });

    test('reads the protobuf XML of an app bundle', () {
      check(parseManifest(protoXml(manifest)));
    });

    test('rejects anything else', () {
      expect(() => parseManifest(Uint8List.fromList([3, 0, 8, 0, 9])), throwsFormatException);
      expect(() => parseManifest(protoXml(Xml('other'))), throwsFormatException);
    });
  });

  group('ELF', () {
    bool relro(List<Segment> segments) => parseElf(elf(segments))!.relroAligned;

    test('takes the smallest LOAD alignment, 32 and 64 bit', () {
      const segments = [
        Segment.load(0, 0x1000),
        Segment.load(0x4000, 0x1000, align: 0x1000),
      ];
      for (final is64 in [true, false]) {
        final info = parseElf(elf(segments, is64: is64))!;
        expect(info.is64, is64);
        expect(info.loadAlignment, 0x1000);
      }
    });

    // The four examples of developer.android.com/guide/practices/page-sizes.
    test('writable data sharing the RELRO page fails', () {
      expect(
        relro(const [
          Segment.load(0, 0xcfaf0),
          Segment.load(0xdfaf0, 0x4510),
          Segment.relro(0xdfaf0, 0x1510),
        ]),
        isFalse,
      );
    });

    test('RELRO ending on a page boundary passes', () {
      expect(
        relro(const [Segment.load(0xdfaf0, 0x3510), Segment.relro(0xdfaf0, 0x510)]),
        isTrue,
      );
    });

    test('no RELRO, or RELRO filling its segment, passes', () {
      expect(relro(const [Segment.load(0, 0x680), Segment.load(0x4680, 0x1d8)]), isTrue);
      expect(relro(const [Segment.load(0x4680, 0x980), Segment.relro(0x4680, 0x980)]), isTrue);
    });

    test('knows how much of the file it needs, and refuses other files', () {
      final bytes = elf(const [Segment.load(0, 1)]);
      expect(elfHeadersEnd(bytes), 64 + 56);
      expect(parseElf(Uint8List.sublistView(bytes, 0, 80)), isNull);
      expect(elfHeadersEnd(Uint8List(100)), isNull);
    });
  });

  test('DEX header counts', () {
    final header = parseDexHeader(dex(methods: 65000, fields: 30, classes: 4))!;
    expect(header.methods, 65000);
    expect(header.fields, 30);
    expect(header.classes, 4);
    expect(parseDexHeader(Uint8List(112)), isNull);
  });

  group('plist and signing', () {
    const plist = '''
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
<key>Name</key><string>Fish &amp; &lt;Chips&gt; &#65;</string>
<key>Empty</key><string/>
<key>None</key><dict/>
<key>List</key><array><integer>2</integer><true/><false/><array/></array>
<key>When</key><date>2027-03-01T10:00:00Z</date>
<key>Blob</key><data>
  aGVs
  bG8=
</data>
</dict></plist>
''';

    test('parses XML property lists', () {
      final result = parseXmlPlist(plist);
      expect(result['Name'], 'Fish & <Chips> A');
      expect(result['Empty'], '');
      expect(result['None'], <String, dynamic>{});
      expect(result['List'], [2, true, false, <dynamic>[]]);
      expect(result['When'], DateTime.utc(2027, 3, 1, 10));
      expect(result['Blob'], 'aGVsbG8=');
      expect(() => parseXmlPlist('<html/>'), throwsFormatException);
      expect(() => parseXmlPlist('<plist><dict><key>a</key>'), throwsFormatException);
    });

    test('converts binary property lists through plutil', () async {
      final source = write(plist.codeUnits, 'a.plist');
      Process.runSync('/usr/bin/plutil', ['-convert', 'binary1', source]);
      final result = await readPlist(File(source).readAsBytesSync());
      expect(result['Name'], 'Fish & <Chips> A');
    });

    test('reads a certificate through openssl', () async {
      final signer = TestSigner(temp.path, subject: '/C=US/O=Android/CN=Android Debug', days: 10);
      final certificate = (await SigningInfo.readCertificate(signer.certificate, 'test'))!;
      expect(certificate.subject, 'C=US, O=Android, CN=Android Debug');
      expect(certificate.isDebug, isTrue);
      expect(certificate.sha256.split(':'), hasLength(32));
      expect(certificate.notAfter!.difference(certificate.notBefore!).inDays, 10);
    });

    test('parses openssl dates with a padded day', () {
      expect(SigningInfo.parseOpensslDate('Jan  5 05:09:10 2027 GMT'),
          DateTime.utc(2027, 1, 5, 5, 9, 10));
      expect(SigningInfo.parseOpensslDate('soon'), isNull);
    });

    test('tells the profile types apart', () {
      String type(Map<String, dynamic> plist) =>
          SigningInfo.profileFromPlist(plist).profile.type.name;
      expect(type({}), 'appStore');
      expect(type({'ProvisionedDevices': ['x']}), 'adHoc');
      expect(type({'ProvisionsAllDevices': true}), 'enterprise');
      expect(
        type({
          'ProvisionedDevices': ['x'],
          'Entitlements': {'get-task-allow': true},
        }),
        'development',
      );
    });
  });
}
