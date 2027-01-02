import 'register_profile.dart';
import 'dart:convert';
import 'dart:math';

import 'package:cryptography/cryptography.dart';
import 'package:sqflite_sqlcipher/sqflite.dart';

import '../utils/secure_settings.dart';
import 'app_access_guard.dart';

/// Local tamper-evident audit log. This is not tamper-proof or externally
/// anchored: a compromised device may expose both the database and key.
class AuditTrailService {
  AuditTrailService._();

  static const String tableName = 'audit_events';
  static const String _keyName = 'audit_hmac_key_v1';
  static const String _genesis = 'GENESIS';
  static final Hmac _hmac = Hmac.sha256();
  static final _keys = <String, List<int>>{};
  static List<int>? get _key => _keys[RegisterProfile.current];
  static set _key(List<int>? value) {
    if (value == null) { _keys.remove(RegisterProfile.current); }
    else { _keys[RegisterProfile.current] = value; }
  }

  static Future<void> initialize(Database db, {SecureValueStore? store}) async {
    _key = null;
    final keyStore = store ?? SecureSettings.valueStore;
    final stored = await keyStore.read(_keyName);
    final count = Sqflite.firstIntValue(
      await db.rawQuery('SELECT COUNT(*) FROM $tableName'),
    ) ?? 0;

    if (stored == null) {
      if (count != 0) {
        throw StateError(
          'Audit signing key is missing while audit records exist. Restore a verified encrypted backup.',
        );
      }
      final random = Random.secure();
      final generated = List<int>.generate(32, (_) => random.nextInt(256));
      final encoded = base64UrlEncode(generated);
      await keyStore.write(_keyName, encoded);
      if (await keyStore.read(_keyName) != encoded) {
        throw StateError('Audit signing key could not be persisted safely.');
      }
      _key = generated;
    } else {
      _key = _decodeKey(stored);
    }

    // Never append to a chain whose existing records fail authentication.
    if (!await verifyDatabase(db)) {
      _key = null;
      throw StateError(
        'Audit trail integrity verification failed. Do not continue modifying this register.',
      );
    }
  }

  static Future<void> installBackupKey(
    DatabaseExecutor db,
    String encodedKey, {
    SecureValueStore? store,
  }) async {
    final key = _decodeKey(encodedKey);
    final count = Sqflite.firstIntValue(
      await db.rawQuery('SELECT COUNT(*) FROM $tableName'),
    ) ?? 0;
    if (count != 0) {
      throw StateError('An audit key cannot be replaced after audit events exist.');
    }
    final keyStore = store ?? SecureSettings.valueStore;
    await keyStore.write(_keyName, encodedKey);
    if (await keyStore.read(_keyName) != encodedKey) {
      throw StateError('Restored audit signing key could not be persisted safely.');
    }
    _key = key;
  }

  static String exportKey() {
    final key = _key;
    if (key == null) {
      throw StateError('Audit signing key has not been initialized.');
    }
    return base64UrlEncode(key);
  }

  static Future<void> append(
    DatabaseExecutor db, {
    required String eventType,
    required String entityType,
    String? entityId,
    Map<String, Object?> details = const {},
  }) async {
    final key = _key;
    if (key == null) {
      throw StateError('Audit signing key has not been initialized.');
    }

    final previousRows = await db.query(
      tableName,
      columns: ['id', 'digest'],
      orderBy: 'id DESC',
      limit: 1,
    );
    final previousId = previousRows.isEmpty ? 0 : previousRows.first['id'] as int;
    final previousDigest = previousRows.isEmpty
        ? _genesis
        : previousRows.first['digest'] as String;
    final id = previousId + 1;
    final occurredAt = DateTime.now().toUtc().toIso8601String();
    final operator = OperatorSettings.instance.operatorLabel;
    final detailsJson = jsonEncode({...details, if (operator.isNotEmpty) 'operator_label':operator});
    final digest = await calculateDigest(
      key: key,
      id: id,
      occurredAtUtc: occurredAt,
      eventType: eventType,
      entityType: entityType,
      entityId: entityId,
      detailsJson: detailsJson,
      previousDigest: previousDigest,
    );

    await db.insert(tableName, {
      'id': id,
      'occurred_at_utc': occurredAt,
      'event_type': eventType,
      'entity_type': entityType,
      'entity_id': entityId,
      'details_json': detailsJson,
      'previous_digest': previousDigest,
      'digest': digest,
    });
  }

  static Future<bool> verifyDatabase(DatabaseExecutor db) async {
    final key = _key;
    if (key == null) return false;
    return verifyPages(encodedKey: base64UrlEncode(key),
        loadPage: (afterId, size) => db.query(tableName,
          // Start at the actual first row so tampered non-positive IDs cannot
          // disappear from verification behind the pagination predicate.
          where: afterId == 0 ? null : 'id > ?',
          whereArgs: afterId == 0 ? null : [afterId], orderBy: 'id ASC', limit: size));
  }

  static Future<bool> verifyPages({
    required String encodedKey,
    required Future<List<Map<String, Object?>>> Function(int afterId, int size) loadPage,
    int pageSize = 256,
  }) {
    if (pageSize < 1 || pageSize > 1000) throw ArgumentError.value(pageSize);
    Stream<Map<String, Object?>> rows() async* {
      var afterId = 0;
      while (true) {
        final page = await loadPage(afterId, pageSize);
        if (page.isEmpty) break;
        if (page.length > pageSize) throw StateError('Audit page exceeds limit');
        for (final row in page) { yield row; }
        afterId = page.last['id'] as int;
      }
    }
    return _verifyStream(rows(), encodedKey: encodedKey);
  }

  static Future<bool> verifyRows(List<Map<String, Object?>> rows, {
    required String encodedKey,
  }) => _verifyStream(Stream.fromIterable(rows), encodedKey: encodedKey);

  static Future<bool> _verifyStream(Stream<Map<String, Object?>> rows, {
    required String encodedKey,
  }) async {
    late final List<int> key;
    try {
      key = _decodeKey(encodedKey);
    } on StateError {
      return false;
    }

    var expectedId = 1;
    var previousDigest = _genesis;
    await for (final row in rows) {
      final id = row['id'];
      final occurredAt = row['occurred_at_utc'];
      final eventType = row['event_type'];
      final entityType = row['entity_type'];
      final entityId = row['entity_id'];
      final detailsJson = row['details_json'];
      final storedPrevious = row['previous_digest'];
      final storedDigest = row['digest'];
      if (id is! int ||
          id != expectedId ||
          occurredAt is! String ||
          eventType is! String ||
          entityType is! String ||
          (entityId != null && entityId is! String) ||
          detailsJson is! String ||
          storedPrevious != previousDigest ||
          storedDigest is! String) {
        return false;
      }

      final calculated = await calculateDigest(
        key: key,
        id: id,
        occurredAtUtc: occurredAt,
        eventType: eventType,
        entityType: entityType,
        entityId: entityId as String?,
        detailsJson: detailsJson,
        previousDigest: previousDigest,
      );
      if (calculated != storedDigest) return false;
      previousDigest = storedDigest;
      expectedId++;
    }
    return true;
  }

  static Future<String> calculateDigest({
    required List<int> key,
    required int id,
    required String occurredAtUtc,
    required String eventType,
    required String entityType,
    required String? entityId,
    required String detailsJson,
    required String previousDigest,
  }) async {
    final canonical = jsonEncode([
      id,
      occurredAtUtc,
      eventType,
      entityType,
      entityId,
      detailsJson,
      previousDigest,
    ]);
    final mac = await _hmac.calculateMac(
      utf8.encode(canonical),
      secretKey: SecretKey(key),
    );
    return base64UrlEncode(mac.bytes);
  }

  static List<int> _decodeKey(String encoded) {
    try {
      final key = base64Url.decode(base64Url.normalize(encoded));
      if (key.length != 32) {
        throw const FormatException('Wrong key length.');
      }
      return key;
    } on FormatException {
      throw StateError('Stored audit signing key is invalid; it will not be replaced.');
    }
  }
}
