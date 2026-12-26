import 'dart:io';

import 'package:flutter/services.dart';

import 'native_bridge.dart';

class KeychainException implements Exception {
  final String message;
  KeychainException(this.message);

  @override
  String toString() => 'KeychainException: $message';
}

/// Storage contract for secrets. Implementations must never write secrets to
/// plain files managed by Flautima.
abstract class KeychainBackend {
  Future<void> setSecret(String service, String account, String secret);
  Future<String?> getSecret(String service, String account);
  Future<void> deleteSecret(String service, String account);
}

/// macOS Keychain access.
///
/// Primary path is the native `Security.framework` bridge in the Swift runner.
/// When the platform channel is unavailable (e.g. a non-Flutter test context)
/// we fall back to `/usr/bin/security`.
class KeychainService implements KeychainBackend {
  static final KeychainService instance = KeychainService();

  @override
  Future<void> setSecret(String service, String account, String secret) async {
    try {
      await NativeBridge.channel.invokeMethod('keychainSet', {
        'service': service,
        'account': account,
        'secret': secret,
      });
      return;
    } on MissingPluginException {
      // Fall through to the CLI fallback.
    } on PlatformException catch (error) {
      throw KeychainException(error.message ?? error.code);
    }
    final result = await Process.run(
      '/usr/bin/security',
      ['add-generic-password', '-U', '-a', account, '-s', service, '-w', secret],
    );
    if (result.exitCode != 0) {
      throw KeychainException('security add-generic-password failed: ${result.stderr}');
    }
  }

  @override
  Future<String?> getSecret(String service, String account) async {
    try {
      return await NativeBridge.channel.invokeMethod<String>('keychainGet', {
        'service': service,
        'account': account,
      });
    } on MissingPluginException {
      // Fall through to the CLI fallback.
    } on PlatformException catch (error) {
      throw KeychainException(error.message ?? error.code);
    }
    final result = await Process.run(
      '/usr/bin/security',
      ['find-generic-password', '-a', account, '-s', service, '-w'],
    );
    if (result.exitCode == 0) return (result.stdout as String).trim();
    if (result.exitCode == 44) return null; // errSecItemNotFound
    throw KeychainException('security find-generic-password failed: ${result.stderr}');
  }

  @override
  Future<void> deleteSecret(String service, String account) async {
    try {
      await NativeBridge.channel.invokeMethod('keychainDelete', {
        'service': service,
        'account': account,
      });
      return;
    } on MissingPluginException {
      // Fall through to the CLI fallback.
    } on PlatformException catch (error) {
      throw KeychainException(error.message ?? error.code);
    }
    final result = await Process.run(
      '/usr/bin/security',
      ['delete-generic-password', '-a', account, '-s', service],
    );
    if (result.exitCode != 0 && result.exitCode != 44) {
      throw KeychainException('security delete-generic-password failed: ${result.stderr}');
    }
  }
}

/// Test double (also usable from headless contexts without a keychain).
class InMemoryKeychain implements KeychainBackend {
  final Map<String, String> _values = {};

  String _key(String service, String account) => '$service::$account';

  @override
  Future<void> setSecret(String service, String account, String secret) async {
    _values[_key(service, account)] = secret;
  }

  @override
  Future<String?> getSecret(String service, String account) async => _values[_key(service, account)];

  @override
  Future<void> deleteSecret(String service, String account) async {
    _values.remove(_key(service, account));
  }
}
