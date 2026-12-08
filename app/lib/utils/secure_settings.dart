import 'dart:convert';
import 'dart:math';

import 'package:flutter_secure_storage/flutter_secure_storage.dart';

/// Stores the SQLCipher key in Android-backed encrypted storage.
class SecureSettings {
  static const storage = FlutterSecureStorage(
    aOptions: AndroidOptions(encryptedSharedPreferences: true),
  );

  static Future<String> databaseKey({required bool existing}) async {
    final stored = await storage.read(key: 'sqlcipher_key');
    if (stored != null && stored.isNotEmpty) return stored;

    if (existing) {
      throw StateError(
        'Encrypted database key is unavailable; restore from a portable backup.',
      );
    }

    final random = Random.secure();
    final key = base64UrlEncode(
      List<int>.generate(32, (_) => random.nextInt(256)),
    );
    await storage.write(key: 'sqlcipher_key', value: key);
    return key;
  }
}
