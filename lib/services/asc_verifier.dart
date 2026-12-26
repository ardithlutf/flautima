import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'credential_service.dart';
import 'process_runner.dart';
import 'secret_files.dart';

/// Result of a live App Store Connect authentication check.
///
/// The credential is verified the same way fastlane does: an ES256 JWT is
/// signed with the `.p8` key and sent as a bearer token to `GET /v1/apps`.
class AscVerification {
  final bool ok;

  /// HTTP status returned by App Store Connect, or null when unreachable.
  final int? status;
  final String detail;
  final String? hint;

  const AscVerification({required this.ok, this.status, required this.detail, this.hint});

  /// True when Apple actively refused the credentials (revoked key, issuer
  /// mismatch, or a key whose role cannot use the API). Network problems are
  /// not a refusal, so they never block a build.
  bool get rejected => status == 401 || status == 403;

  /// One-line summary for snackbars and blocker lists.
  String get message => hint == null ? detail : '$detail. $hint';
}

/// Minimal HTTP contract so the verifier can be unit-tested without network.
class AscHttpResponse {
  final int status;
  final String body;

  const AscHttpResponse(this.status, this.body);
}

abstract class AscHttpClient {
  Future<AscHttpResponse> get(Uri uri, {required Map<String, String> headers});
}

/// Signs `signingInput` with ES256 and returns the raw 64-byte `R||S` signature.
typedef Es256Signer = Future<List<int>> Function(String signingInput, String p8Content);

class AscVerifier {
  static const String apiBase = 'https://api.appstoreconnect.apple.com';
  static const String opensslPath = '/usr/bin/openssl';

  /// Apple rejects tokens whose lifetime exceeds 20 minutes; 15 leaves room
  /// for slow uploads and for clock skew between this Mac and Apple.
  static const Duration tokenLifetime = Duration(minutes: 15);

  /// Checks [asc] against App Store Connect. Never throws.
  static Future<AscVerification> verify(
    AscCredentials asc, {
    AscHttpClient? http,
    Es256Signer? signer,
    Uri? endpoint,
    Duration timeout = const Duration(seconds: 20),
    DateTime? now,
  }) async {
    final problem = CredentialService.validateAsc(
      keyId: asc.keyId,
      issuerId: asc.issuerId,
      p8Content: asc.p8Content,
    );
    if (problem != null) {
      return AscVerification(
        ok: false,
        detail: problem,
        hint: 'Add the App Store Connect API key under Settings → Credentials.',
      );
    }

    final issuedAt = (now ?? DateTime.now()).toUtc();
    final signingInput = '${jwtHeader(asc.keyId)}.${jwtPayload(issuerId: asc.issuerId, now: issuedAt)}';
    final List<int> signature;
    try {
      signature = await (signer ?? signWithOpenssl)(signingInput, asc.p8Content);
    } catch (error) {
      return AscVerification(
        ok: false,
        detail: 'Could not sign the API token with the .p8 key: $error',
        hint: 'Re-import the .p8 file under Settings → Credentials.',
      );
    }

    final token = '$signingInput.${_base64Url(signature)}';
    final uri = endpoint ?? Uri.parse('$apiBase/v1/apps?limit=1');
    try {
      final response = await (http ?? _IoAscHttpClient())
          .get(uri, headers: {
            'Authorization': 'Bearer $token',
            'Accept': 'application/json',
          })
          .timeout(timeout);
      return classify(response, keyId: asc.keyId);
    } on TimeoutException {
      return const AscVerification(
        ok: false,
        detail: 'App Store Connect did not answer in time',
        hint: 'Check your network connection and retry.',
      );
    } catch (error) {
      return AscVerification(
        ok: false,
        detail: 'Could not reach App Store Connect: $error',
        hint: 'Check your network connection and retry.',
      );
    }
  }

  /// Maps an App Store Connect response to a verdict.
  static AscVerification classify(AscHttpResponse response, {required String keyId}) {
    switch (response.status) {
      case 200:
        return AscVerification(ok: true, status: 200, detail: 'Key $keyId accepted by App Store Connect');
      case 401:
        return AscVerification(
          ok: false,
          status: 401,
          detail: 'App Store Connect rejected key $keyId (HTTP 401 NOT_AUTHORIZED)',
          hint: 'The key was revoked, the Issuer ID does not match this key, or the .p8 '
              'file belongs to a different key. Copy the Key ID and the Issuer ID from '
              'the same page in App Store Connect → Users and Access → Integrations, '
              'then save them again under Settings → Credentials.',
        );
      case 403:
        return AscVerification(
          ok: false,
          status: 403,
          detail: 'Key $keyId is valid but cannot use the App Store Connect API (HTTP 403)',
          hint: 'Give the key the App Manager role in App Store Connect → Users and Access → Integrations.',
        );
      default:
        final title = _appleErrorTitle(response.body);
        return AscVerification(
          ok: false,
          status: response.status,
          detail: 'App Store Connect answered HTTP ${response.status}${title == null ? '' : ': $title'}',
        );
    }
  }

  /// `{"alg":"ES256","kid":…,"typ":"JWT"}` as unpadded base64url.
  static String jwtHeader(String keyId) =>
      _base64Url(utf8.encode(jsonEncode({'alg': 'ES256', 'kid': keyId, 'typ': 'JWT'})));

  /// Team-key payload: `iss` is the issuer ID, `iat` is back-dated 60 s so a
  /// slightly fast local clock does not get the token rejected.
  static String jwtPayload({required String issuerId, required DateTime now}) {
    final iat = now.subtract(const Duration(seconds: 60)).millisecondsSinceEpoch ~/ 1000;
    final exp = now.add(tokenLifetime).millisecondsSinceEpoch ~/ 1000;
    return _base64Url(utf8.encode(jsonEncode({
      'iss': issuerId,
      'iat': iat,
      'exp': exp,
      'aud': 'appstoreconnect-v1',
    })));
  }

  /// `openssl dgst` emits a DER `SEQUENCE { INTEGER r, INTEGER s }`; a JWT
  /// needs the fixed-width 64-byte `R||S` form.
  static List<int> derToRawSignature(List<int> der) {
    final sequence = _DerReader(der).readValue(0x30);
    final inner = _DerReader(sequence);
    final r = inner.readValue(0x02);
    final s = inner.readValue(0x02);
    return [..._unsigned32(r, 'r'), ..._unsigned32(s, 's')];
  }

  /// Signs the token with `/usr/bin/openssl`, which needs the key on disk.
  /// The temporary directory is 0700 and every file in it 0600, and it is
  /// always removed again.
  static Future<List<int>> signWithOpenssl(String signingInput, String p8Content) async {
    final dir = await SecretFiles.materialize({'AuthKey.p8': p8Content});
    try {
      final inputPath = '${dir.path}/token.txt';
      final signaturePath = '${dir.path}/signature.der';
      await SecretFiles.write(inputPath, signingInput);
      final outcome = await ProcessRunner.run(
        opensslPath,
        ['dgst', '-sha256', '-sign', '${dir.path}/AuthKey.p8', '-out', signaturePath, inputPath],
        workingDirectory: dir.path,
        timeout: const Duration(seconds: 20),
      );
      if (!outcome.success) {
        throw ProcessException(opensslPath, const [], outcome.output.trim(), outcome.exitCode);
      }
      return derToRawSignature(await File(signaturePath).readAsBytes());
    } finally {
      await SecretFiles.deleteDirectory(dir);
    }
  }

  static String? _appleErrorTitle(String body) {
    if (body.trim().isEmpty) return null;
    try {
      final decoded = jsonDecode(body);
      if (decoded is! Map) return null;
      final errors = decoded['errors'];
      if (errors is! List || errors.isEmpty) return null;
      final first = errors.first;
      if (first is! Map) return null;
      final title = first['title'];
      final detail = first['detail'];
      if (title is String && title.isNotEmpty) return title;
      if (detail is String && detail.isNotEmpty) return detail;
      return null;
    } catch (_) {
      return null;
    }
  }

  static List<int> _unsigned32(List<int> integer, String name) {
    var start = 0;
    while (start < integer.length - 1 && integer[start] == 0) {
      start++;
    }
    final value = integer.sublist(start);
    if (value.length > 32) {
      throw FormatException('ES256 signature component "$name" is longer than 32 bytes.');
    }
    return [...List<int>.filled(32 - value.length, 0), ...value];
  }

  static String _base64Url(List<int> bytes) => base64Url.encode(bytes).replaceAll('=', '');
}

/// Reads the tiny ASN.1 subset OpenSSL produces for an ECDSA signature.
class _DerReader {
  _DerReader(this.bytes);

  final List<int> bytes;
  int offset = 0;

  List<int> readValue(int tag) {
    if (offset >= bytes.length || bytes[offset] != tag) {
      throw FormatException('Unexpected ASN.1 tag (wanted 0x${tag.toRadixString(16)}).');
    }
    offset++;
    final length = _readLength();
    if (offset + length > bytes.length) {
      throw const FormatException('Truncated ASN.1 value.');
    }
    final value = bytes.sublist(offset, offset + length);
    offset += length;
    return value;
  }

  int _readLength() {
    if (offset >= bytes.length) throw const FormatException('Truncated ASN.1 length.');
    final first = bytes[offset++];
    if (first & 0x80 == 0) return first;
    final count = first & 0x7f;
    var length = 0;
    for (var i = 0; i < count; i++) {
      if (offset >= bytes.length) throw const FormatException('Truncated ASN.1 length.');
      length = (length << 8) | bytes[offset++];
    }
    return length;
  }
}

class _IoAscHttpClient implements AscHttpClient {
  @override
  Future<AscHttpResponse> get(Uri uri, {required Map<String, String> headers}) async {
    final client = HttpClient()..connectionTimeout = const Duration(seconds: 15);
    try {
      final request = await client.getUrl(uri);
      headers.forEach((name, value) => request.headers.set(name, value));
      final response = await request.close();
      final body = await response.transform(utf8.decoder).join();
      return AscHttpResponse(response.statusCode, body);
    } finally {
      client.close(force: true);
    }
  }
}

