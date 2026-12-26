import 'dart:convert';

import 'package:flautima/models/environment_profile.dart';
import 'package:flautima/services/credential_service.dart';
import 'package:flautima/services/keychain_service.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  group('CredentialService.validatePlayJson', () {
    final valid = jsonEncode({
      'type': 'service_account',
      'client_email': 'deploy@demo.iam.gserviceaccount.com',
      'private_key': '-----BEGIN PRIVATE KEY-----\nabc\n-----END PRIVATE KEY-----\n',
    });

    test('accepts a service account key', () {
      expect(CredentialService.validatePlayJson(valid), isNull);
    });

    test('rejects empty and non-object payloads', () {
      expect(CredentialService.validatePlayJson('   '), contains('empty'));
      expect(CredentialService.validatePlayJson('[]'), contains('JSON object'));
      expect(CredentialService.validatePlayJson('nope'), contains('not valid JSON'));
    });

    test('rejects the wrong type and missing fields', () {
      expect(
        CredentialService.validatePlayJson(
            jsonEncode({'type': 'authorized_user', 'client_email': 'a@b.c', 'private_key': 'k'})),
        contains('service_account'),
      );
      expect(
        CredentialService.validatePlayJson(jsonEncode({'type': 'service_account', 'private_key': 'k'})),
        contains('client_email'),
      );
      expect(
        CredentialService.validatePlayJson(jsonEncode({'type': 'service_account', 'client_email': 'a@b.c'})),
        contains('private_key'),
      );
    });
  });

  group('CredentialService.validateAsc', () {
    const p8 = '-----BEGIN PRIVATE KEY-----\nabc\n-----END PRIVATE KEY-----\n';

    test('accepts complete credentials', () {
      expect(CredentialService.validateAsc(keyId: 'ABC123', issuerId: 'issuer', p8Content: p8), isNull);
    });

    test('rejects missing or malformed inputs', () {
      expect(CredentialService.validateAsc(keyId: '', issuerId: 'i', p8Content: p8), contains('Key ID'));
      expect(CredentialService.validateAsc(keyId: 'k', issuerId: ' ', p8Content: p8), contains('Issuer ID'));
      expect(CredentialService.validateAsc(keyId: 'k', issuerId: 'i', p8Content: ''), contains('.p8'));
      expect(CredentialService.validateAsc(keyId: 'k', issuerId: 'i', p8Content: 'hello'), contains('.p8'));
    });
  });
  group('CredentialService with InMemoryKeychain', () {
    late InMemoryKeychain keychain;
    late CredentialService credentials;

    setUp(() {
      keychain = InMemoryKeychain();
      credentials = CredentialService(keychain: keychain);
    });

    test('play json round-trips under the project-scoped service', () async {
      final json = jsonEncode({
        'type': 'service_account',
        'client_email': 'deploy@demo.iam.gserviceaccount.com',
        'private_key': '-----BEGIN PRIVATE KEY-----\nabc\n-----END PRIVATE KEY-----\n',
      });
      expect(await credentials.hasPlayJson('p1'), isFalse);
      await credentials.savePlayJson('p1', json);
      expect(await credentials.hasPlayJson('p1'), isTrue);
      expect(await credentials.loadPlayJson('p1'), json);
      // Stored under com.flautima.play.<projectId>, not a shared key.
      expect(await keychain.getSecret('com.flautima.play.p1', CredentialService.playAccount), json);
      expect(await keychain.getSecret('com.flautima.play.p2', CredentialService.playAccount), isNull);

      await credentials.deletePlayJson('p1');
      expect(await credentials.loadPlayJson('p1'), isNull);
    });

    test('savePlayJson rejects invalid payloads without touching the keychain', () async {
      await expectLater(
        credentials.savePlayJson('p1', '{"type":"authorized_user"}'),
        throwsA(isA<KeychainException>()),
      );
      expect(await credentials.hasPlayJson('p1'), isFalse);
    });

    test('asc credentials round-trip and invalid records read back as null', () async {
      const asc = AscCredentials(
        keyId: 'ABC123',
        issuerId: '11111111-2222-3333-4444-555555555555',
        p8Content: '-----BEGIN PRIVATE KEY-----\nabc\n-----END PRIVATE KEY-----\n',
      );
      expect(await credentials.hasAsc('p1'), isFalse);
      await credentials.saveAsc('p1', asc);
      final loaded = await credentials.loadAsc('p1');
      expect(loaded, isNotNull);
      expect(loaded!.keyId, 'ABC123');
      expect(loaded.fileName, 'AuthKey_ABC123.p8');
      expect(loaded.p8Content, asc.p8Content);

      // A corrupted record in the keychain must read as "not configured".
      await keychain.setSecret(
        CredentialService.ascService('p2'),
        CredentialService.ascAccount,
        jsonEncode({'keyId': 'X', 'issuerId': 'Y', 'p8Content': 'not a key'}),
      );
      expect(await credentials.loadAsc('p2'), isNull);

      await credentials.deleteAsc('p1');
      expect(await credentials.hasAsc('p1'), isFalse);
    });

    test('keystore password uses the environment keychain reference', () async {
      final env = EnvironmentProfile.defaults().firstWhere((e) => e.id == 'staging');
      expect(await credentials.hasKeystorePassword(env), isFalse);
      await credentials.saveKeystorePassword(env, 'keystore-pass');
      expect(await credentials.hasKeystorePassword(env), isTrue);
      expect(
        await keychain.getSecret(EnvironmentProfile.defaultKeychainRef('staging'),
            CredentialService.keystoreAccount),
        'keystore-pass',
      );

      final custom = env.copyWith(keychainCredentialRef: 'my.custom.ref');
      await credentials.saveKeystorePassword(custom, 'other');
      expect(await keychain.getSecret('my.custom.ref', CredentialService.keystoreAccount), 'other');
    });

    test('InMemoryKeychain isolates services and accounts', () async {
      await keychain.setSecret('svc', 'acct', 'v1');
      expect(await keychain.getSecret('svc', 'acct'), 'v1');
      expect(await keychain.getSecret('svc', 'other'), isNull);
      expect(await keychain.getSecret('other', 'acct'), isNull);
      await keychain.deleteSecret('svc', 'acct');
      expect(await keychain.getSecret('svc', 'acct'), isNull);
    });
  });
}
