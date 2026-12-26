import 'dart:convert';

import 'package:flautima/services/asc_verifier.dart';
import 'package:flautima/services/credential_service.dart';
import 'package:flutter_test/flutter_test.dart';

/// Records the request it was given and answers with [status]/[body].
class _FakeHttp implements AscHttpClient {
  _FakeHttp(this.status, [this.body = '']);

  final int status;
  final String body;
  Uri? lastUri;
  Map<String, String>? lastHeaders;

  @override
  Future<AscHttpResponse> get(Uri uri, {required Map<String, String> headers}) async {
    lastUri = uri;
    lastHeaders = headers;
    return AscHttpResponse(status, body);
  }
}

class _OfflineHttp implements AscHttpClient {
  @override
  Future<AscHttpResponse> get(Uri uri, {required Map<String, String> headers}) async {
    throw const FormatException('offline');
  }
}

Map<String, dynamic> _decodeSegment(String segment) {
  final padded = segment.padRight(segment.length + (4 - segment.length % 4) % 4, '=');
  return jsonDecode(utf8.decode(base64Url.decode(padded))) as Map<String, dynamic>;
}

void main() {
  const asc = AscCredentials(
    keyId: 'AJZLUY2Z3A',
    issuerId: '57246542-96fe-1a63-e053-0824d011072a',
    p8Content: '-----BEGIN PRIVATE KEY-----\nAAAA\n-----END PRIVATE KEY-----\n',
  );
  final fixedSignature = List<int>.filled(64, 7);
  Future<List<int>> fixedSigner(String input, String p8) async => fixedSignature;
  final now = DateTime.utc(2026, 12, 25, 18, 38);

  group('AscVerifier.verify', () {
    test('accepts a 200 from App Store Connect and sends the fastlane token', () async {
      final http = _FakeHttp(200, '{"data":[]}');
      final verdict = await AscVerifier.verify(asc, http: http, signer: fixedSigner, now: now);

      expect(verdict.ok, isTrue);
      expect(verdict.status, 200);
      expect(verdict.rejected, isFalse);
      expect(verdict.detail, contains('AJZLUY2Z3A'));

      expect(http.lastUri.toString(), 'https://api.appstoreconnect.apple.com/v1/apps?limit=1');
      final auth = http.lastHeaders!['Authorization']!;
      expect(auth, startsWith('Bearer '));
      final parts = auth.substring('Bearer '.length).split('.');
      expect(parts, hasLength(3));

      expect(_decodeSegment(parts[0]), {'alg': 'ES256', 'kid': 'AJZLUY2Z3A', 'typ': 'JWT'});
      final payload = _decodeSegment(parts[1]);
      expect(payload['iss'], asc.issuerId);
      expect(payload['aud'], 'appstoreconnect-v1');
      expect(payload['iat'], now.subtract(const Duration(seconds: 60)).millisecondsSinceEpoch ~/ 1000);
      expect(payload['exp'], now.add(AscVerifier.tokenLifetime).millisecondsSinceEpoch ~/ 1000);
      expect(payload.containsKey('sub'), isFalse);
      expect(base64Url.decode(parts[2].padRight(88, '=')), fixedSignature);
    });

    test('reports a 401 as a rejected key that blocks the upload', () async {
      final http = _FakeHttp(
        401,
        '{"errors":[{"status":"401","code":"NOT_AUTHORIZED",'
            '"title":"Authentication credentials are missing or invalid."}]}',
      );
      final verdict = await AscVerifier.verify(asc, http: http, signer: fixedSigner, now: now);

      expect(verdict.ok, isFalse);
      expect(verdict.rejected, isTrue);
      expect(verdict.detail, contains('401'));
      expect(verdict.detail, contains('NOT_AUTHORIZED'));
      expect(verdict.message, contains('Issuer ID'));
    });

    test('reports a 403 as a role problem', () async {
      final verdict = await AscVerifier.verify(asc, http: _FakeHttp(403), signer: fixedSigner, now: now);

      expect(verdict.ok, isFalse);
      expect(verdict.rejected, isTrue);
      expect(verdict.hint, contains('App Manager'));
    });

    test('does not block the build when App Store Connect is unreachable', () async {
      final verdict = await AscVerifier.verify(asc, http: _OfflineHttp(), signer: fixedSigner, now: now);

      expect(verdict.ok, isFalse);
      expect(verdict.status, isNull);
      expect(verdict.rejected, isFalse);
      expect(verdict.detail, contains('Could not reach App Store Connect'));
    });

    test('reports an unusable .p8 without calling Apple', () async {
      final http = _FakeHttp(200);
      final verdict = await AscVerifier.verify(
        const AscCredentials(keyId: 'AJZLUY2Z3A', issuerId: 'id', p8Content: 'not a key'),
        http: http,
        signer: fixedSigner,
        now: now,
      );

      expect(verdict.ok, isFalse);
      expect(verdict.detail, contains('.p8 file'));
      expect(http.lastUri, isNull);
    });
  });

  group('AscVerifier.derToRawSignature', () {
    test('strips the sign padding and left-pads both components to 32 bytes', () {
      // SEQUENCE { INTEGER 00 8c… (33 bytes), INTEGER 07… (1 byte) }
      final r = [0x00, 0x8c, ...List<int>.filled(31, 0x11)];
      final s = [0x07];
      final der = [
        0x30,
        r.length + s.length + 4,
        0x02,
        r.length,
        ...r,
        0x02,
        s.length,
        ...s,
      ];

      final raw = AscVerifier.derToRawSignature(der);
      expect(raw, hasLength(64));
      expect(raw.sublist(0, 32), [0x8c, ...List<int>.filled(31, 0x11)]);
      expect(raw.sublist(32, 63), everyElement(0));
      expect(raw.last, 0x07);
    });

    test('rejects a component that is wider than 32 bytes', () {
      final r = List<int>.filled(33, 0x22);
      final der = [0x30, r.length + 4, 0x02, r.length, ...r, 0x02, 0x01, 0x03];
      expect(() => AscVerifier.derToRawSignature(der), throwsFormatException);
    });

    test('rejects data that is not a DER sequence', () {
      expect(() => AscVerifier.derToRawSignature([0x01, 0x00]), throwsFormatException);
    });
  });
}
