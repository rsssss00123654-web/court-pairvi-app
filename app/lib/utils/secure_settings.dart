import 'dart:convert';
import '../services/register_profile.dart';
import 'dart:math';

import 'package:flutter_secure_storage/flutter_secure_storage.dart';

/// Minimal key/value contract so key lifecycle rules can be tested without
/// invoking platform storage in unit tests.
abstract interface class SecureValueStore {
  Future<String?> read(String key);
  Future<void> write(String key, String value);
}

class _FlutterSecureValueStore implements SecureValueStore {
  const _FlutterSecureValueStore(this._storage);

  final FlutterSecureStorage _storage;

  @override
  Future<String?> read(String key) => _storage.read(key: RegisterProfile.secretKey(key));

  @override
  Future<void> write(String key, String value) =>
      _storage.write(key: RegisterProfile.secretKey(key), value: value);
}

/// Central access point for Android-protected application secrets.
///
/// The SQLCipher key is generated once, persisted in Android-backed encrypted
/// storage, and never silently replaced when an encrypted database may depend
/// on it. Callers should not log or display returned secret values.
class SecureSettings {
  static const _storage = FlutterSecureStorage(
    aOptions: AndroidOptions(encryptedSharedPreferences: true),
  );

  static const SecureValueStore _defaultStore =
      _FlutterSecureValueStore(_storage);

  /// Existing protected store shared by independent key managers.
  static SecureValueStore get valueStore => _defaultStore;

  static Future<String?> read(String key) => _defaultStore.read(key);

  static Future<void> delete(String key) => _storage.delete(key: RegisterProfile.secretKey(key));

  static Future<void> write(String key, String value) =>
      _defaultStore.write(key, value);

  static Future<String> databaseKey({
    required bool existing,
    SecureValueStore? store,
  }) async {
    final keyStore = store ?? _defaultStore;
    final stored = await keyStore.read('sqlcipher_key');

    if (stored != null) {
      if (!_isValidDatabaseKey(stored)) {
        // A malformed stored secret may indicate corruption. Do not rotate it:
        // an existing encrypted database could still depend on its old value.
        throw StateError(
          'Stored encrypted database key is invalid; restore from a portable backup.',
        );
      }
      return stored;
    }

    if (existing) {
      throw StateError(
        'Encrypted database key is unavailable; restore from a portable backup.',
      );
    }

    final random = Random.secure();
    final bytes = List<int>.generate(32, (_) => random.nextInt(256));
    final key = base64UrlEncode(bytes);
    await keyStore.write('sqlcipher_key', key);
    if (await keyStore.read('sqlcipher_key') != key) {
      throw StateError('Encrypted database key could not be persisted safely.');
    }
    return key;
  }

  static bool _isValidDatabaseKey(String value) {
    try {
      return base64Url.decode(base64Url.normalize(value)).length == 32;
    } on FormatException {
      return false;
    }
  }
}
