import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:court_pairvi_register/utils/secure_settings.dart';

class _MemorySecureValueStore implements SecureValueStore {
  final Map<String, String> values = {};
  int writeCount = 0;

  @override
  Future<String?> read(String key) async => values[key];

  @override
  Future<void> write(String key, String value) async {
    writeCount++;
    values[key] = value;
  }
}

class _DroppingStore extends _MemorySecureValueStore {
  @override
  Future<void> write(String key, String value) async { writeCount++; }
}

void main() {
  group('SQLCipher key lifecycle', () {
    test('creates a random 256-bit key once and reuses the stored value',
        () async {
      final store = _MemorySecureValueStore();

      final first = await SecureSettings.databaseKey(
        existing: false,
        store: store,
      );
      final second = await SecureSettings.databaseKey(
        existing: true,
        store: store,
      );

      expect(base64Url.decode(base64Url.normalize(first)), hasLength(32));
      expect(second, first);
      expect(store.values['sqlcipher_key'], first);
      expect(store.writeCount, 1);
    });

    test('refuses to create a replacement key for an existing database',
        () async {
      final store = _MemorySecureValueStore();

      await expectLater(
        SecureSettings.databaseKey(existing: true, store: store),
        throwsA(
          isA<StateError>().having(
            (error) => error.message,
            'message',
            contains('restore from a portable backup'),
          ),
        ),
      );

      expect(store.values, isEmpty);
      expect(store.writeCount, 0);
    });

    test('does not silently rotate a malformed stored key', () async {
      final store = _MemorySecureValueStore()..values['sqlcipher_key'] = 'bad-key';

      await expectLater(
        SecureSettings.databaseKey(existing: false, store: store),
        throwsA(
          isA<StateError>().having(
            (error) => error.message,
            'message',
            contains('Stored encrypted database key is invalid'),
          ),
        ),
      );

      expect(store.values['sqlcipher_key'], 'bad-key');
      expect(store.writeCount, 0);
    });

    test('refuses empty stored keys and writes that do not persist', () async {
      final empty = _MemorySecureValueStore()..values['sqlcipher_key'] = '';
      await expectLater(SecureSettings.databaseKey(existing: false, store: empty),
          throwsStateError);
      expect(empty.writeCount, 0);
      final dropped = _DroppingStore();
      await expectLater(SecureSettings.databaseKey(existing: false, store: dropped),
          throwsStateError);
      expect(dropped.writeCount, 1);
    });

    test('keeps an existing key unchanged even when caller sees no DB file',
        () async {
      final originalKey = base64UrlEncode(List<int>.generate(32, (i) => i));
      final store = _MemorySecureValueStore()
        ..values['sqlcipher_key'] = originalKey;

      final returned = await SecureSettings.databaseKey(
        existing: false,
        store: store,
      );

      expect(returned, originalKey);
      expect(store.values['sqlcipher_key'], originalKey);
      expect(store.writeCount, 0);
    });
  });
}
