import 'dart:convert';

import '../models/environment_profile.dart';
import '../models/models.dart';
import 'keychain_service.dart';

/// App Store Connect API key material.
class AscCredentials {
  final String keyId;
  final String issuerId;
  final String p8Content;

  const AscCredentials({required this.keyId, required this.issuerId, required this.p8Content});

  String get fileName => 'AuthKey_$keyId.p8';

  factory AscCredentials.fromJson(Map<String, dynamic> json) => AscCredentials(
        keyId: asString(json['keyId']).trim(),
        issuerId: asString(json['issuerId']).trim(),
        p8Content: asString(json['p8Content']),
      );

  Map<String, dynamic> toJson() => {
        'keyId': keyId,
        'issuerId': issuerId,
        'p8Content': p8Content,
      };
}

/// Typed access to Flautima's Keychain-backed credentials.
///
/// Keychain layout:
/// * Play service account JSON -> service `com.flautima.play.<projectId>`, account `service-account-json`
/// * App Store Connect key    -> service `com.flautima.asc.<projectId>`, account `api-key`
/// * Firebase service account -> service `com.flautima.firebase.<projectId>`, account `service-account-json`
/// * Android keystore password -> service `env.keychainCredentialRef`, account `keystore-password`
class CredentialService {
  CredentialService({KeychainBackend? keychain}) : keychain = keychain ?? KeychainService.instance;

  final KeychainBackend keychain;

  static const String playAccount = 'service-account-json';
  static const String ascAccount = 'api-key';
  static const String firebaseAccount = 'service-account-json';
  static const String keystoreAccount = 'keystore-password';

  static String playService(String projectId) => 'com.flautima.play.$projectId';
  static String ascService(String projectId) => 'com.flautima.asc.$projectId';
  static String firebaseService(String projectId) => 'com.flautima.firebase.$projectId';

  /// Returns null when valid, otherwise a human-readable problem.
  static String? validatePlayJson(String json) {
    if (json.trim().isEmpty) return 'Service account JSON is empty.';
    Map<String, dynamic> decoded;
    try {
      final parsed = jsonDecode(json);
      if (parsed is! Map) return 'Play Console credential must be a JSON object.';
      decoded = Map<String, dynamic>.from(parsed);
    } catch (_) {
      return 'Play Console credential is not valid JSON.';
    }
    final type = asString(decoded['type']);
    if (type.isNotEmpty && type != 'service_account') {
      return 'Expected a service account key (type: service_account), got "$type".';
    }
    if (asString(decoded['client_email']).isEmpty) return 'Missing client_email in service account JSON.';
    if (asString(decoded['private_key']).isEmpty) return 'Missing private_key in service account JSON.';
    return null;
  }

  Map<String, dynamic>? parsePlayJson(String? json) {
    if (json == null) return null;
    try {
      final parsed = jsonDecode(json);
      return parsed is Map ? Map<String, dynamic>.from(parsed) : null;
    } catch (_) {
      return null;
    }
  }

  /// Returns null when valid, otherwise a human-readable problem.
  static String? validateAsc({required String keyId, required String issuerId, required String p8Content}) {
    if (keyId.trim().isEmpty) return 'Key ID is required.';
    if (issuerId.trim().isEmpty) return 'Issuer ID is required.';
    if (p8Content.trim().isEmpty) return 'The .p8 private key content is required.';
    if (!p8Content.contains('BEGIN PRIVATE KEY')) return 'The .p8 file does not look like an App Store Connect API key.';
    return null;
  }

  Future<void> savePlayJson(String projectId, String json) async {
    final problem = validatePlayJson(json);
    if (problem != null) throw KeychainException(problem);
    await keychain.setSecret(playService(projectId), playAccount, json);
  }

  Future<String?> loadPlayJson(String projectId) =>
      keychain.getSecret(playService(projectId), playAccount);

  Future<bool> hasPlayJson(String projectId) async => (await loadPlayJson(projectId)) != null;

  Future<void> deletePlayJson(String projectId) => keychain.deleteSecret(playService(projectId), playAccount);

  Future<void> saveFirebaseJson(String projectId, String json) async {
    final problem = validatePlayJson(json);
    if (problem != null) {
      throw KeychainException(problem.replaceFirst('Play Console credential', 'Firebase credential'));
    }
    await keychain.setSecret(firebaseService(projectId), firebaseAccount, json);
  }

  Future<String?> loadFirebaseJson(String projectId) =>
      keychain.getSecret(firebaseService(projectId), firebaseAccount);

  Future<bool> hasFirebaseJson(String projectId) async => (await loadFirebaseJson(projectId)) != null;

  Future<void> deleteFirebaseJson(String projectId) =>
      keychain.deleteSecret(firebaseService(projectId), firebaseAccount);

  Future<void> saveAsc(String projectId, AscCredentials credentials) async {
    final problem = validateAsc(
      keyId: credentials.keyId,
      issuerId: credentials.issuerId,
      p8Content: credentials.p8Content,
    );
    if (problem != null) throw KeychainException(problem);
    await keychain.setSecret(
      ascService(projectId),
      ascAccount,
      jsonEncode(credentials.toJson()),
    );
  }

  Future<AscCredentials?> loadAsc(String projectId) async {
    final raw = await keychain.getSecret(ascService(projectId), ascAccount);
    if (raw == null) return null;
    try {
      final decoded = jsonDecode(raw);
      if (decoded is! Map) return null;
      final credentials = AscCredentials.fromJson(Map<String, dynamic>.from(decoded));
      if (validateAsc(keyId: credentials.keyId, issuerId: credentials.issuerId, p8Content: credentials.p8Content) != null) {
        return null;
      }
      return credentials;
    } catch (_) {
      return null;
    }
  }

  Future<bool> hasAsc(String projectId) async => (await loadAsc(projectId)) != null;

  Future<void> deleteAsc(String projectId) => keychain.deleteSecret(ascService(projectId), ascAccount);

  Future<void> saveKeystorePassword(EnvironmentProfile env, String password) async {
    final service = env.keychainCredentialRef.trim().isNotEmpty
        ? env.keychainCredentialRef.trim()
        : EnvironmentProfile.defaultKeychainRef(env.id);
    await keychain.setSecret(service, keystoreAccount, password);
  }

  Future<bool> hasKeystorePassword(EnvironmentProfile env) async {
    final service = env.keychainCredentialRef.trim().isNotEmpty
        ? env.keychainCredentialRef.trim()
        : EnvironmentProfile.defaultKeychainRef(env.id);
    return (await keychain.getSecret(service, keystoreAccount)) != null;
  }
}
