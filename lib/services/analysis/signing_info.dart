import 'dart:convert';
import 'dart:typed_data';

import '../../models/analysis/app_report.dart';
import 'plist_reader.dart';
import 'system_tool.dart';
import 'zip_reader.dart';

/// Reads who signed a build. It reads certificates; it does not verify that
/// the signature matches the content.
class SigningInfo {
  static const Map<int, String> _schemes = {
    0x1b93ad61: 'APK Signature Scheme v3.1',
    0xf05368c0: 'APK Signature Scheme v3',
    0x7109871a: 'APK Signature Scheme v2',
  };

  /// The signer's certificate from the block ahead of the zip directory.
  static ({Uint8List certificate, String scheme})? fromSigningBlock(ZipReader zip) {
    final directory = zip.centralDirectoryOffset;
    if (directory < 32) return null;
    final footer = zip.readAt(directory - 24, 24);
    if (ascii.decode(footer.sublist(8), allowInvalid: true) != 'APK Sig Block 42') return null;
    final size = ByteData.sublistView(footer).getUint64(0, Endian.little);
    final start = directory - size - 8;
    if (size < 24 || size > 32 * 1024 * 1024 || start < 0) return null;
    final block = zip.readAt(start + 8, size - 24);
    final data = ByteData.sublistView(block);

    final found = <int, Uint8List>{};
    var at = 0;
    while (at + 12 <= block.length) {
      final length = data.getUint64(at, Endian.little);
      if (length < 4 || at + 8 + length > block.length) break;
      final id = data.getUint32(at + 8, Endian.little);
      if (_schemes.containsKey(id)) {
        found[id] = Uint8List.sublistView(block, at + 12, at + 8 + length);
      }
      at += 8 + length;
    }
    // v2 is checked first: it carries the key that older devices see.
    for (final id in const [0x7109871a, 0xf05368c0, 0x1b93ad61]) {
      final certificate = found[id] == null ? null : _firstCertificate(found[id]!);
      if (certificate != null) return (certificate: certificate, scheme: _schemes[id]!);
    }
    return null;
  }

  /// `signers { signer { signed data { digests, certificates { cert } } } }`,
  /// every level prefixed with its 32-bit length.
  static Uint8List? _firstCertificate(Uint8List value) {
    Uint8List prefixed(Uint8List from, [int offset = 0]) {
      final length = ByteData.sublistView(from).getUint32(offset, Endian.little);
      return Uint8List.sublistView(from, offset + 4, offset + 4 + length);
    }

    try {
      final signedData = prefixed(prefixed(prefixed(value)));
      final digests = prefixed(signedData);
      return prefixed(prefixed(signedData, 4 + digests.length));
    } on RangeError {
      return null;
    }
  }

  static Future<CertificateInfo?> readCertificate(Uint8List der, String scheme) =>
      _describe(der, 'DER', scheme);

  /// The `META-INF/*.RSA` of a JAR-signed APK or app bundle.
  static Future<CertificateInfo?> readPkcs7(Uint8List bytes, String scheme) async {
    final pem = await runSystemTool(
      '/usr/bin/openssl',
      ['pkcs7', '-inform', 'DER', '-print_certs'],
      bytes,
    );
    return _describe(pem, 'PEM', scheme);
  }

  static Future<CertificateInfo?> _describe(Uint8List input, String form, String scheme) async {
    final output = await runSystemTool('/usr/bin/openssl', [
      'x509', '-inform', form, '-noout', //
      '-subject', '-issuer', '-startdate', '-enddate', '-fingerprint', '-sha256',
    ], input);
    return parseCertificateText(utf8.decode(output, allowMalformed: true), scheme);
  }

  static CertificateInfo? parseCertificateText(String text, String scheme) {
    String? line(String prefix) {
      for (final row in text.split('\n')) {
        if (row.toLowerCase().startsWith(prefix.toLowerCase())) {
          return row.substring(row.indexOf('=') + 1).trim();
        }
      }
      return null;
    }

    final subject = line('subject');
    final fingerprint = line('SHA256 Fingerprint');
    if (subject == null || fingerprint == null) return null;
    String name(String value) => value
        .replaceFirst(RegExp(r'^/'), '')
        .replaceAll(RegExp(r'/(?=[A-Za-z0-9.]+=)'), ', ');
    return CertificateInfo(
      subject: name(subject),
      issuer: name(line('issuer') ?? ''),
      sha256: fingerprint,
      notBefore: parseOpensslDate(line('notBefore')),
      notAfter: parseOpensslDate(line('notAfter')),
      scheme: scheme,
    );
  }

  /// `Jan  5 05:09:10 2027 GMT`
  static DateTime? parseOpensslDate(String? value) {
    final match = RegExp(r'^([A-Z][a-z]{2})\s+(\d+)\s+(\d+):(\d+):(\d+)\s+(\d{4})')
        .firstMatch(value ?? '');
    if (match == null) return null;
    const months = 'JanFebMarAprMayJunJulAugSepOctNovDec';
    final month = months.indexOf(match.group(1)!) ~/ 3 + 1;
    int at(int group) => int.parse(match.group(group)!);
    return DateTime.utc(at(6), month, at(2), at(3), at(4), at(5));
  }

  /// `embedded.mobileprovision`: a signed property list.
  static Future<({ProvisioningProfile profile, List<String> certificates})> readProfile(
    Uint8List bytes,
  ) async {
    final xml = await runSystemTool('/usr/bin/security', ['cms', '-D'], bytes);
    return profileFromPlist(parseXmlPlist(utf8.decode(xml, allowMalformed: true)));
  }

  static ({ProvisioningProfile profile, List<String> certificates}) profileFromPlist(
    Map<String, dynamic> plist,
  ) {
    final rawEntitlements = plist['Entitlements'];
    final entitlements = rawEntitlements is Map ? rawEntitlements : const {};
    final devices = plist['ProvisionedDevices'];
    final teams = plist['TeamIdentifier'];
    final type = entitlements['get-task-allow'] == true
        ? ProfileType.development
        : plist['ProvisionsAllDevices'] == true
            ? ProfileType.enterprise
            : devices is List
                ? ProfileType.adHoc
                : ProfileType.appStore;
    String show(Object? value) => value is List ? value.join(', ') : '$value';
    final expires = plist['ExpirationDate'];
    return (
      profile: ProvisioningProfile(
        name: '${plist['Name'] ?? ''}',
        type: type,
        teamName: '${plist['TeamName'] ?? ''}',
        teamId: teams is List && teams.isNotEmpty ? '${teams.first}' : '',
        expires: expires is DateTime ? expires : null,
        deviceCount: devices is List ? devices.length : 0,
        entitlements: {
          for (final entry in entitlements.entries) '${entry.key}': show(entry.value),
        },
      ),
      certificates: [
        for (final item in (plist['DeveloperCertificates'] as List? ?? const [])) '$item',
      ],
    );
  }
}
