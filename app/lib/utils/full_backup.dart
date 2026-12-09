import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:cryptography/cryptography.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import '../database/database_helper.dart';
import '../services/attachment_vault_service.dart';
import '../services/audit_trail_service.dart';

/// Password-protected, authenticated backup. Restore is intentionally limited
/// to an empty register so an accidental import cannot overwrite live records.
class FullBackup {
  static const _tables = [
    'cases',
    'case_related_cases',
    'hearing_history',
    'witnesses',
    'accused',
    'case_attachments',
    'pairvi_tasks',
    'case_checklist_items',
    'case_drafts',
    AuditTrailService.tableName,
  ];
  static const _maxPayloadBytes = 64 * 1024 * 1024;
  static const _maxAttachmentBytes = 40 * 1024 * 1024;
  static const _iterations = 600000;

  static Future<SecretKey> _deriveKey(String password, List<int> salt) {
    if (password.length < 12) {
      throw ArgumentError('पासवर्ड कम से कम 12 अक्षरों का होना चाहिए।');
    }
    return Pbkdf2(
      macAlgorithm: Hmac.sha256(),
      iterations: _iterations,
      bits: 256,
    ).deriveKey(
      secretKey: SecretKey(utf8.encode(password)),
      nonce: salt,
    );
  }


  /// Builds the authenticated logical payload using disk-backed table streams.
  /// Only one DB page and one 64 KiB base64 chunk are held while exporting.
  /// The returned plaintext file is app-private and must be deleted by caller.
  /// Creates an authenticated, disk-backed JSON payload for the portable
  /// streaming container. Database rows are read in bounded pages and
  /// attachment bytes are base64 encoded in bounded chunks.
  static Future<File> exportPayload(
    String password, {
    required String backupId,
    Map<String, dynamic> portableSettings = const {},
  }) async {
    if (password.length < 12) {
      throw ArgumentError('पासवर्ड कम से कम 12 अक्षरों का होना चाहिए।');
    }
    final validId = backupId.length == 32 &&
        backupId.codeUnits.every((unit) =>
            (unit >= 48 && unit <= 57) || (unit >= 97 && unit <= 102));
    if (!validId) throw ArgumentError('Backup ID अमान्य है।');

    final db = await DatabaseHelper.instance.database;
    final unresolvedWrites = await db.query(
      DatabaseHelper.tableAttachmentWriteJournal,
      columns: ['vault_id', 'status'],
    );
    if (unresolvedWrites.isNotEmpty) {
      throw StateError('अधूरी attachment recovery को पहले पूरा करें; उसके बाद backup बनाएँ।');
    }
    if (!await AuditTrailService.verifyDatabase(db)) {
      throw StateError('Audit trail integrity check failed; backup export was stopped.');
    }

    final temporaryDirectory = await getTemporaryDirectory();
    final tableDirectory = Directory(
      p.join(temporaryDirectory.path, 'pairvi_tables_' + backupId),
    );
    await tableDirectory.create(recursive: true);
    final payloadFile = File(
      p.join(temporaryDirectory.path, 'pairvi_payload_' + backupId + '.json'),
    );
    final tableFiles = <String, File>{};
    final tableManifest = <String, dynamic>{};
    var attachmentBytes = 0;

    try {
      final createdAt = DateTime.now().toUtc().toIso8601String();
      final auditKey = AuditTrailService.exportKey();

      await db.transaction((txn) async {
        final pendingWrites = await txn.query(
          DatabaseHelper.tableAttachmentWriteJournal,
          columns: ['vault_id', 'status'],
        );
        if (pendingWrites.isNotEmpty) {
          throw StateError('अधूरी attachment recovery के दौरान backup नहीं बनाया जा सकता।');
        }

        await AuditTrailService.append(
          txn,
          eventType: 'backup.export',
          entityType: 'backup',
          details: const {'format': 'pairvi', 'version': 3},
        );

        for (final table in _tables) {
          final tableFile = File(p.join(tableDirectory.path, table + '.json'));
          final sink = tableFile.openWrite();
          var firstRow = true;
          var offset = 0;
          var rowCount = 0;
          sink.write('[');

          try {
            while (true) {
              final page = await txn.query(
                table,
                orderBy: 'id ASC',
                limit: 200,
                offset: offset,
              );
              for (final sourceRow in page) {
                if (!firstRow) sink.write(',');
                firstRow = false;
                final row = Map<String, dynamic>.from(sourceRow);

                if (table == 'case_attachments') {
                  final path = (row.remove('file_path') ?? '').toString();
                  row.remove('storage_kind');
                  row.remove('vault_id');
                  if (path.isEmpty) {
                    throw StateError('एक अटैचमेंट का फ़ाइल पथ उपलब्ध नहीं है।');
                  }

                  final remainingBytes = _maxAttachmentBytes - attachmentBytes;
                  VaultPreviewFile? preview;
                  late final File sourceFile;
                  try {
                    if ((sourceRow['storage_kind'] ?? 'legacy') == 'vault') {
                      preview = await AttachmentVaultService.instance.createPreview(
                        vaultPath: path,
                        originalFileName:
                            (sourceRow['file_name'] ?? 'attachment').toString(),
                      );
                      sourceFile = preview.file;
                    } else {
                      sourceFile = File(path);
                      if (!await sourceFile.exists()) {
                        throw StateError('एक अटैचमेंट फ़ाइल डिवाइस पर नहीं मिली।');
                      }
                    }

                    final fileLength = await sourceFile.length();
                    if (fileLength > remainingBytes) {
                      throw StateError('अटैचमेंट का कुल आकार 40 MB से अधिक है।');
                    }
                    attachmentBytes += fileLength;

                    final encodedRow = jsonEncode(row);
                    if (!encodedRow.endsWith('}')) {
                      throw StateError('अटैचमेंट metadata अमान्य है।');
                    }
                    sink.write(encodedRow.substring(0, encodedRow.length - 1));
                    if (row.isNotEmpty) sink.write(',');
                    sink.write('"content":"');
                    await _writeBase64ToJson(sink, sourceFile);
                    sink.write('"}');
                  } finally {
                    await preview?.dispose();
                  }
                } else {
                  sink.write(jsonEncode(row));
                }
                rowCount++;
              }
              if (page.length < 200) break;
              offset += page.length;
            }
            sink.write(']');
            await sink.flush();
          } finally {
            await sink.close();
          }

          final hashSink = Sha256().newHashSink();
          await for (final chunk in tableFile.openRead()) {
            hashSink.add(chunk);
          }
          hashSink.close();
          final digest = await hashSink.hash();

          tableFiles[table] = tableFile;
          tableManifest[table] = {
            'record_count': rowCount,
            'byte_length': await tableFile.length(),
            'sha256': base64Encode(digest.bytes),
          };
        }
      });

      final metadata = <String, dynamic>{
        'format': 'court-pairvi-encrypted-backup',
        'version': 3,
        'createdAt': createdAt,
        'backupId': backupId,
        'schemaVersion': DatabaseHelper.schemaVersion,
        'auditKey': auditKey,
        'portableSettings': Map<String, dynamic>.from(portableSettings),
        'manifest': {
          'format': 'court-pairvi-entry-manifest',
          'version': 1,
          'backup_id': backupId,
          'schema_version': DatabaseHelper.schemaVersion,
          'entries': tableManifest,
        },
      };

      final metadataJson = jsonEncode(metadata);
      final sink = payloadFile.openWrite();
      try {
        sink.write(metadataJson.substring(0, metadataJson.length - 1));
        sink.write(',"tables":{');
        var firstTable = true;
        for (final table in _tables) {
          if (!firstTable) sink.write(',');
          firstTable = false;
          sink.write(jsonEncode(table));
          sink.write(':');
          await sink.addStream(tableFiles[table]!.openRead());
        }
        sink.write('}}');
        await sink.flush();
      } finally {
        await sink.close();
      }

      if (await payloadFile.length() > _maxPayloadBytes) {
        throw StateError('बैकअप का कुल आकार 64 MiB से अधिक है।');
      }
      return payloadFile;
    } catch (_) {
      if (await payloadFile.exists()) await payloadFile.delete();
      rethrow;
    } finally {
      for (final file in tableFiles.values) {
        if (await file.exists()) await file.delete();
      }
      if (await tableDirectory.exists()) {
        await tableDirectory.delete(recursive: true);
      }
    }
  }

  static Future<void> _writeBase64ToJson(IOSink sink, File file) async {
    var carry = <int>[];
    await for (final chunk in file.openRead()) {
      final combined = <int>[...carry, ...chunk];
      final completeLength = combined.length - (combined.length % 3);
      if (completeLength > 0) {
        sink.write(base64Encode(combined.sublist(0, completeLength)));
      }
      carry = combined.sublist(completeLength);
    }
    if (carry.isNotEmpty) sink.write(base64Encode(carry));
  }

  /// Compatibility entry point retained for the legacy password validation
  /// test. New UI exports must use PortableBackupService.
  @Deprecated('Use PortableBackupService.export for new backups.')
  static Future<File> export(String password) async {
    if (password.length < 12) {
      throw ArgumentError('पासवर्ड कम से कम 12 अक्षरों का होना चाहिए।');
    }
    throw StateError('नया बैकअप PortableBackupService से बनाएँ।');
  }

  static Future<void> restore(File file, String password) async {
    if (password.length < 12) {
      throw ArgumentError('पासवर्ड कम से कम 12 अक्षरों का होना चाहिए।');
    }
    final length = await file.length();
    if (length == 0 || length > _maxPayloadBytes * 2) {
      throw const FormatException('बैकअप फ़ाइल का आकार अमान्य है।');
    }
    final envelope = jsonDecode(await file.readAsString());
    if (envelope is! Map ||
        envelope['format'] != 'court-pairvi-encrypted-backup' ||
        envelope['version'] != 1 ||
        envelope['kdf'] != 'PBKDF2-HMAC-SHA256' ||
        envelope['iterations'] != _iterations ||
        envelope['cipher'] != 'AES-256-GCM') {
      throw const FormatException('यह समर्थित कोर्ट पैरवी बैकअप फ़ाइल नहीं है।');
    }

    List<int> bytes(String key) {
      final value = envelope[key];
      if (value is! String) throw FormatException('बैकअप फ़ील्ड $key अमान्य है।');
      return base64Decode(value);
    }

    final clearText = await AesGcm.with256bits().decrypt(
      SecretBox(
        bytes('data'),
        nonce: bytes('nonce'),
        mac: Mac(bytes('mac')),
      ),
      secretKey: await _deriveKey(password, bytes('salt')),
    );
    if (clearText.length > _maxPayloadBytes) {
      throw const FormatException('बैकअप का खुला हुआ आकार सीमा से अधिक है।');
    }
    final decoded = jsonDecode(utf8.decode(clearText));
    if (decoded is! Map) {
      throw const FormatException('बैकअप डेटा अमान्य है।');
    }
    await restorePayload(Map<String, dynamic>.from(decoded));
  }

  /// Restores an already-authenticated JSON payload after validation. This
  /// avoids re-encrypting/re-deriving a throwaway password envelope when a
  /// streamed portable backup has already passed its manifest authentication.
  static Future<void> restorePayload(Map<String, dynamic> decoded) async {
    final payloadVersion = decoded is Map ? decoded['version'] : null;
    if (decoded is! Map ||
        decoded['format'] != 'court-pairvi-encrypted-backup' ||
        (payloadVersion != 1 && payloadVersion != 2) ||
        decoded['tables'] is! Map) {
      throw const FormatException('बैकअप डेटा अमान्य है।');
    }
    final rawTables = decoded['tables'] as Map;
    // Older v1/v2 payloads predate tasks, checklist and case-draft tables.
    // Missing optional tables are restored as empty collections.
    final requiredTables = _tables.where((table) =>
        table != 'pairvi_tasks' &&
        table != 'case_checklist_items' &&
        table != 'case_drafts' &&
        table != 'case_related_cases' &&
        (payloadVersion == 2 || table != AuditTrailService.tableName));
    for (final table in requiredTables) {
      if (rawTables[table] is! List) {
        throw FormatException('बैकअप में $table डेटा उपलब्ध नहीं है।');
      }
    }

    final rowsByTable = <String, List<Map<String, dynamic>>>{};
    for (final table in _tables) {
      final rawRows = (payloadVersion == 1 && table == AuditTrailService.tableName) ||
              ((table == 'pairvi_tasks' || table == 'case_checklist_items' || table == 'case_drafts' || table == 'case_related_cases') && rawTables[table] == null)
          ? const <dynamic>[]
          : rawTables[table] as List;
      rowsByTable[table] = rawRows.map((raw) {
        if (raw is! Map) throw const FormatException('बैकअप रिकॉर्ड अमान्य है।');
        return Map<String, dynamic>.from(raw);
      }).toList();
    }

    final backupAuditKey = payloadVersion == 2 ? decoded['auditKey'] : null;
    if (payloadVersion == 2) {
      if (backupAuditKey is! String ||
          !await AuditTrailService.verifyRows(
            rowsByTable[AuditTrailService.tableName]!,
            encodedKey: backupAuditKey,
          )) {
        throw const FormatException('बैकअप की audit history सत्यापित नहीं हुई।');
      }
    }

    final caseIds = <int>{};
    for (final row in rowsByTable['cases']!) {
      if (row['id'] is! int || !caseIds.add(row['id'] as int)) {
        throw const FormatException('बैकअप में केस ID अमान्य या दोहराई गई है।');
      }
    }
    const relatedTables = [
      'hearing_history', 'witnesses', 'accused', 'case_attachments',
      'case_checklist_items',
    ];
    for (final table in relatedTables) {
      for (final row in rowsByTable[table]!) {
        if (row['case_id'] is! int || !caseIds.contains(row['case_id'])) {
          throw FormatException('बैकअप में $table का केस लिंक अमान्य है।');
        }
      }
    }
    for (final row in rowsByTable['case_related_cases']!) {
      final firstId = row['case_id'];
      final secondId = row['related_case_id'];
      if (firstId is! int || secondId is! int || firstId >= secondId ||
          !caseIds.contains(firstId) || !caseIds.contains(secondId)) {
        throw const FormatException('बैकअप में संबंधित मुकदमे का लिंक अमान्य है।');
      }
    }

    // Draft JSON is user-controlled text, but it is only a versioned form
    // payload. Reject malformed/oversized entries before inserting the backup.
    for (final row in rowsByTable['case_drafts']!) {
      final title = row['title'];
      final encoded = row['payload_json'];
      if (title is! String || title.trim().isEmpty || title.length > 120 ||
          encoded is! String || encoded.length > 131072) {
        throw const FormatException('बैकअप में केस ड्राफ्ट अमान्य है।');
      }
      final payload = jsonDecode(encoded);
      if (payload is! Map || payload['version'] != 1 || payload['fields'] is! Map) {
        throw const FormatException('बैकअप में केस ड्राफ्ट का प्रारूप अमान्य है।');
      }
    }

    final db = await DatabaseHelper.instance.database;
    final helper = DatabaseHelper.instance;
    final unresolvedWrites = await db.query(
      DatabaseHelper.tableAttachmentWriteJournal,
      columns: ['vault_id', 'status'],
    );
    if (unresolvedWrites.isNotEmpty) {
      throw StateError('पहले पिछली interrupted attachment recovery पूरी करें; फिर restore करें।');
    }
    // Preflight before creating any restored ciphertext. The transaction below
    // repeats this check to protect against concurrent writes during staging.
    for (final table in _tables) {
      if ((await db.query(table, limit: 1)).isNotEmpty) {
        throw StateError('Restore केवल खाली रजिस्टर में किया जा सकता है।');
      }
    }

    var totalAttachmentBytes = 0;
    final attachmentRows = rowsByTable['case_attachments']!;
    for (final row in attachmentRows) {
      final encoded = row.remove('content');
      if (encoded is! String) {
        throw const FormatException('बैकअप में अटैचमेंट डेटा उपलब्ध नहीं है।');
      }
      final content = base64Decode(encoded);
      totalAttachmentBytes += content.length;
      if (totalAttachmentBytes > _maxAttachmentBytes) {
        throw const FormatException('अटैचमेंट का कुल आकार 40 MB से अधिक है।');
      }
      final fileName = (row['file_name'] ?? '').toString();
      final rawType = (row['file_type'] ?? 'image').toString();
      final fileType = rawType == 'pdf' ? 'pdf' : 'image';
      // This writes a durable pending row before encrypted bytes are created.
      // On interruption the startup reconciler can preserve/offer the file
      // instead of leaving an untracked vault artifact.
      final staged = await helper.stageVaultBytes(
        bytes: content,
        fileName: fileName,
        fileType: fileType,
      );
      row['file_path'] = staged.filePath;
      row['storage_kind'] = 'vault';
      row['vault_id'] = staged.vaultId;
      row['file_type'] = fileType;
    }

    await db.transaction((txn) async {
      for (final table in _tables) {
        if ((await txn.query(table, limit: 1)).isNotEmpty) {
          throw StateError('Restore केवल खाली रजिस्टर में किया जा सकता है।');
        }
      }
      if (backupAuditKey is String) {
        await AuditTrailService.installBackupKey(txn, backupAuditKey);
      }

      for (final table in _tables) {
        for (final row in rowsByTable[table]!) {
          await txn.insert(table, row);
          if (table == 'case_attachments') {
            await helper.commitStagedAttachmentJournal(
              txn,
              vaultId: (row['vault_id'] ?? '').toString(),
              filePath: (row['file_path'] ?? '').toString(),
              fileName: (row['file_name'] ?? '').toString(),
              fileType: (row['file_type'] ?? 'image').toString(),
              caseId: row['case_id'] as int,
            );
          }
        }
      }
      await AuditTrailService.append(
        txn,
        eventType: 'backup.restored',
        entityType: 'backup',
        details: {'case_count': rowsByTable['cases']!.length},
      );

      // Verify all inserted row counts and application-managed relationships
      // before SQLite commits. Any mismatch throws and rolls back the full
      // restore transaction, leaving the original empty register unchanged.
      for (final table in _tables) {
        final countRows = await txn.rawQuery('SELECT COUNT(*) AS count FROM $table');
        final actualCount = (countRows.first['count'] as num?)?.toInt() ?? -1;
        final expectedCount = rowsByTable[table]!.length +
            (table == AuditTrailService.tableName ? 1 : 0);
        if (actualCount != expectedCount) {
          throw StateError('Restore के बाद $table रिकॉर्ड संख्या सत्यापित नहीं हुई।');
        }
      }

      final sqlForeignKeyIssues = await txn.rawQuery('PRAGMA foreign_key_check');
      if (sqlForeignKeyIssues.isNotEmpty) {
        throw StateError('Restore के बाद database foreign-key जाँच असफल हुई।');
      }

      const childTables = [
        'hearing_history',
        'witnesses',
        'accused',
        'case_attachments',
        'case_checklist_items',
      ];
      for (final table in childTables) {
        final result = await txn.rawQuery(
          'SELECT COUNT(*) AS count FROM $table child '
          'LEFT JOIN cases parent ON parent.id = child.case_id '
          'WHERE parent.id IS NULL',
        );
        if (((result.first['count'] as num?)?.toInt() ?? 0) != 0) {
          throw StateError('Restore के बाद $table केस लिंक सत्यापित नहीं हुआ।');
        }
      }
      final relatedIssues = await txn.rawQuery(
        'SELECT COUNT(*) AS count FROM case_related_cases link '
        'LEFT JOIN cases first_case ON first_case.id = link.case_id '
        'LEFT JOIN cases second_case ON second_case.id = link.related_case_id '
        'WHERE first_case.id IS NULL OR second_case.id IS NULL',
      );
      if (((relatedIssues.first['count'] as num?)?.toInt() ?? 0) != 0) {
        throw StateError('Restore के बाद संबंधित मुकदमों के लिंक सत्यापित नहीं हुए।');
      }

      if (backupAuditKey is String) {
        final restoredAuditRows = await txn.query(
          AuditTrailService.tableName,
          orderBy: 'id ASC',
        );
        if (!await AuditTrailService.verifyRows(
          restoredAuditRows,
          encodedKey: backupAuditKey,
        )) {
          throw StateError('Restore के बाद audit history की जाँच असफल हुई।');
        }
      }
    });
  }
}
).hasMatch(backupId)) {
      throw ArgumentError('Backup ID अमान्य है।');
    }

    final db = await DatabaseHelper.instance.database;
    final unresolvedWrites = await db.query(
      DatabaseHelper.tableAttachmentWriteJournal,
      columns: ['vault_id', 'status'],
    );
    if (unresolvedWrites.isNotEmpty) {
      throw StateError('अधूरी attachment recovery को पहले पूरा करें; उसके बाद backup बनाएँ।');
    }

    final tempDirectory = await getTemporaryDirectory();
    final tableDirectory = Directory(p.join(tempDirectory.path, 'pairvi_tables_$backupId'));
    await tableDirectory.create(recursive: true);
    final payloadFile = File(p.join(tempDirectory.path, 'pairvi_payload_$backupId.json'));
    final tableFiles = <String, File>{};
    final tableManifest = <String, dynamic>{};
    var attachmentBytes = 0;

    try {
      final createdAt = DateTime.now().toUtc().toIso8601String();
      final auditKey = AuditTrailService.exportKey();
      await db.transaction((txn) async {
        final pendingWrites = await txn.query(
          DatabaseHelper.tableAttachmentWriteJournal,
          columns: ['vault_id', 'status'],
        );
        if (pendingWrites.isNotEmpty) {
          throw StateError('अधूरी attachment recovery के दौरान backup नहीं बनाया जा सकता।');
        }
        await AuditTrailService.append(
          txn,
          eventType: 'backup.export',
          entityType: 'backup',
          details: const {'format': 'pairvi', 'version': 3},
        );

        for (final table in _tables) {
          final tableFile = File(p.join(tableDirectory.path, '$table.json'));
          final sink = tableFile.openWrite();
          var firstRow = true;
          var offset = 0;
          var rowCount = 0;
          sink.write('[');

          try {
            while (true) {
              final page = await txn.query(
                table,
                orderBy: 'id ASC',
                limit: 200,
                offset: offset,
              );
              for (final sourceRow in page) {
                if (!firstRow) sink.write(',');
                firstRow = false;
                final row = Map<String, dynamic>.from(sourceRow);

                if (table == 'case_attachments') {
                  final path = (row.remove('file_path') ?? '').toString();
                  if (path.isEmpty) {
                    throw StateError('एक अटैचमेंट का फ़ाइल पथ उपलब्ध नहीं है।');
                  }
                  row.remove('storage_kind');
                  row.remove('vault_id');
                  final remaining = _maxAttachmentBytes - attachmentBytes;
                  final storageKind = (sourceRow['storage_kind'] ?? 'legacy').toString();
                  VaultPreviewFile? preview;
                  late final File sourceFile;
                  try {
                    if (storageKind == 'vault') {
                      preview = await AttachmentVaultService.instance.createPreview(
                        vaultPath: path,
                        originalFileName: (sourceRow['file_name'] ?? 'attachment').toString(),
                      );
                      sourceFile = preview.file;
                    } else {
                      sourceFile = File(path);
                      if (!await sourceFile.exists()) {
                        throw StateError('एक अटैचमेंट फ़ाइल डिवाइस पर नहीं मिली।');
                      }
                    }
                    final length = await sourceFile.length();
                    if (length > remaining) {
                      throw StateError('अटैचमेंट का कुल आकार 40 MB से अधिक है।');
                    }
                    attachmentBytes += length;

                    final encodedRow = jsonEncode(row);
                    if (!encodedRow.endsWith('}')) {
                      throw StateError('अटैचमेंट metadata अमान्य है।');
                    }
                    sink.write(encodedRow.substring(0, encodedRow.length - 1));
                    if (row.isNotEmpty) sink.write(',');
                    sink.write('"content":"');
                    await _writeBase64ToJson(sink, sourceFile);
                    sink.write('"}');
                  } finally {
                    await preview?.dispose();
                  }
                } else {
                  sink.write(jsonEncode(row));
                }
                rowCount++;
              }
              if (page.length < 200) break;
              offset += page.length;
            }
            sink.write(']');
            await sink.flush();
          } finally {
            await sink.close();
          }

          final hashSink = Sha256().newHashSink();
          await for (final chunk in tableFile.openRead()) {
            hashSink.add(chunk);
          }
          hashSink.close();
          final digest = await hashSink.hash();
          tableFiles[table] = tableFile;
          tableManifest[table] = {
            'record_count': rowCount,
            'byte_length': await tableFile.length(),
            'sha256': base64Encode(digest.bytes),
          };
        }
      });

      final metadata = <String, dynamic>{
        'format': 'court-pairvi-encrypted-backup',
        'version': 3,
        'createdAt': createdAt,
        'backupId': backupId,
        'schemaVersion': DatabaseHelper.schemaVersion,
        'auditKey': auditKey,
        'portableSettings': Map<String, dynamic>.from(portableSettings),
        'manifest': {
          'format': 'court-pairvi-entry-manifest',
          'version': 1,
          'backup_id': backupId,
          'schema_version': DatabaseHelper.schemaVersion,
          'entries': tableManifest,
        },
      };
      final metadataJson = jsonEncode(metadata);
      final sink = payloadFile.openWrite();
      try {
        sink.write(metadataJson.substring(0, metadataJson.length - 1));
        sink.write(',"tables":{');
        var firstTable = true;
        for (final table in _tables) {
          if (!firstTable) sink.write(',');
          firstTable = false;
          sink.write(jsonEncode(table));
          sink.write(':');
          await sink.addStream(tableFiles[table]!.openRead());
        }
        sink.write('}}');
        await sink.flush();
      } finally {
        await sink.close();
      }

      if (await payloadFile.length() > _maxPayloadBytes) {
        throw StateError('बैकअप का कुल आकार 64 MiB से अधिक है।');
      }
      return payloadFile;
    } catch (_) {
      if (await payloadFile.exists()) await payloadFile.delete();
      rethrow;
    } finally {
      for (final file in tableFiles.values) {
        if (await file.exists()) await file.delete();
      }
      if (await tableDirectory.exists()) {
        await tableDirectory.delete(recursive: true);
      }
    }
  }

  static Future<void> _writeBase64ToJson(IOSink sink, File file) async {
    var carry = <int>[];
    await for (final chunk in file.openRead()) {
      final combined = <int>[...carry, ...chunk];
      final completeLength = combined.length - (combined.length % 3);
      if (completeLength > 0) {
        sink.write(base64Encode(combined.sublist(0, completeLength)));
      }
      carry = combined.sublist(completeLength);
    }
    if (carry.isNotEmpty) sink.write(base64Encode(carry));
  }

  static Future<File> export(String password) async {
    if (password.length < 12) {
      throw ArgumentError('पासवर्ड कम से कम 12 अक्षरों का होना चाहिए।');
    }
    final db = await DatabaseHelper.instance.database;
    final unresolvedWrites = await db.query(
      DatabaseHelper.tableAttachmentWriteJournal,
      columns: ['vault_id', 'status'],
    );
    if (unresolvedWrites.isNotEmpty) {
      throw StateError('अधूरी attachment recovery को पहले पूरा करें; उसके बाद backup बनाएँ।');
    }
    if (!await AuditTrailService.verifyDatabase(db)) {
      throw StateError('Audit trail integrity check failed; backup export was stopped.');
    }
    var attachmentBytes = 0;
    final tables = await db.transaction((txn) async {
      final pendingWrites = await txn.query(
        DatabaseHelper.tableAttachmentWriteJournal,
        columns: ['vault_id', 'status'],
      );
      if (pendingWrites.isNotEmpty) {
        throw StateError('अधूरी attachment recovery के दौरान backup नहीं बनाया जा सकता।');
      }
      await AuditTrailService.append(
        txn,
        eventType: 'backup.export',
        entityType: 'backup',
        details: const {'format': 'pairvi', 'version': 2},
      );
      final result = <String, dynamic>{};
      for (final table in _tables) {
        final rows = (await txn.query(
          table,
          orderBy: table == AuditTrailService.tableName ? 'id ASC' : null,
        ))
            .map((row) => Map<String, dynamic>.from(row))
            .toList();
        if (table == 'case_attachments') {
          for (final row in rows) {
            final path = (row.remove('file_path') ?? '').toString();
            if (path.isEmpty) {
              throw StateError('एक अटैचमेंट का फ़ाइल पथ उपलब्ध नहीं है।');
            }
            final remainingBytes = _maxAttachmentBytes - attachmentBytes;
            final storageKind = (row['storage_kind'] ?? 'legacy').toString();
            late final List<int> content;
            if (storageKind == 'vault') {
              final preview = await AttachmentVaultService.instance.createPreview(
                vaultPath: path,
                originalFileName: (row['file_name'] ?? 'attachment').toString(),
              );
              try {
                // Check the decrypted file's size before loading it into memory.
                // The vault decrypt itself is streaming and writes only to cache.
                final previewLength = await preview.file.length();
                if (previewLength > remainingBytes) {
                  throw StateError('अटैचमेंट का कुल आकार 40 MB से अधिक है।');
                }
                content = await preview.file.readAsBytes();
              } finally {
                await preview.dispose();
              }
            } else {
              final file = File(path);
              if (!await file.exists()) {
                throw StateError('एक अटैचमेंट फ़ाइल डिवाइस पर नहीं मिली।');
              }
              final fileLength = await file.length();
              if (fileLength > remainingBytes) {
                throw StateError('अटैचमेंट का कुल आकार 40 MB से अधिक है।');
              }
              content = await file.readAsBytes();
            }
            attachmentBytes += content.length;
            row['content'] = base64Encode(content);
          }
        }
        result[table] = rows;
      }
      return result;
    });

    final payload = utf8.encode(jsonEncode({
      'format': 'court-pairvi-encrypted-backup',
      'version': 2,
      'createdAt': DateTime.now().toUtc().toIso8601String(),
      'auditKey': AuditTrailService.exportKey(),
      'tables': tables,
    }));
    if (payload.length > _maxPayloadBytes) {
      throw StateError('बैकअप का कुल आकार 64 MB से अधिक है।');
    }

    final random = Random.secure();
    final salt = List<int>.generate(16, (_) => random.nextInt(256));
    final box = await AesGcm.with256bits().encrypt(
      payload,
      secretKey: await _deriveKey(password, salt),
    );
    final envelope = jsonEncode({
      'format': 'court-pairvi-encrypted-backup',
      'version': 1,
      'kdf': 'PBKDF2-HMAC-SHA256',
      'iterations': _iterations,
      'cipher': 'AES-256-GCM',
      'salt': base64Encode(salt),
      'nonce': base64Encode(box.nonce),
      'mac': base64Encode(box.mac.bytes),
      'data': base64Encode(box.cipherText),
    });

    final dir = await getTemporaryDirectory();
    final file = File(p.join(
      dir.path,
      'court-pairvi-${DateTime.now().microsecondsSinceEpoch}.pairvi',
    ));
    await file.writeAsString(envelope, flush: true);
    // The portable wrapper records a successful timestamp only after the
    // streamed container has been independently reopened and verified.
    return file;
  }

  static Future<void> restore(File file, String password) async {
    if (password.length < 12) {
      throw ArgumentError('पासवर्ड कम से कम 12 अक्षरों का होना चाहिए।');
    }
    final length = await file.length();
    if (length == 0 || length > _maxPayloadBytes * 2) {
      throw const FormatException('बैकअप फ़ाइल का आकार अमान्य है।');
    }
    final envelope = jsonDecode(await file.readAsString());
    if (envelope is! Map ||
        envelope['format'] != 'court-pairvi-encrypted-backup' ||
        envelope['version'] != 1 ||
        envelope['kdf'] != 'PBKDF2-HMAC-SHA256' ||
        envelope['iterations'] != _iterations ||
        envelope['cipher'] != 'AES-256-GCM') {
      throw const FormatException('यह समर्थित कोर्ट पैरवी बैकअप फ़ाइल नहीं है।');
    }

    List<int> bytes(String key) {
      final value = envelope[key];
      if (value is! String) throw FormatException('बैकअप फ़ील्ड $key अमान्य है।');
      return base64Decode(value);
    }

    final clearText = await AesGcm.with256bits().decrypt(
      SecretBox(
        bytes('data'),
        nonce: bytes('nonce'),
        mac: Mac(bytes('mac')),
      ),
      secretKey: await _deriveKey(password, bytes('salt')),
    );
    if (clearText.length > _maxPayloadBytes) {
      throw const FormatException('बैकअप का खुला हुआ आकार सीमा से अधिक है।');
    }
    final decoded = jsonDecode(utf8.decode(clearText));
    final payloadVersion = decoded is Map ? decoded['version'] : null;
    if (decoded is! Map ||
        decoded['format'] != 'court-pairvi-encrypted-backup' ||
        (payloadVersion != 1 && payloadVersion != 2) ||
        decoded['tables'] is! Map) {
      throw const FormatException('बैकअप डेटा अमान्य है।');
    }
    final rawTables = decoded['tables'] as Map;
    // Older v1/v2 payloads predate tasks, checklist and case-draft tables.
    // Missing optional tables are restored as empty collections.
    final requiredTables = _tables.where((table) =>
        table != 'pairvi_tasks' &&
        table != 'case_checklist_items' &&
        table != 'case_drafts' &&
        table != 'case_related_cases' &&
        (payloadVersion == 2 || table != AuditTrailService.tableName));
    for (final table in requiredTables) {
      if (rawTables[table] is! List) {
        throw FormatException('बैकअप में $table डेटा उपलब्ध नहीं है।');
      }
    }

    final rowsByTable = <String, List<Map<String, dynamic>>>{};
    for (final table in _tables) {
      final rawRows = (payloadVersion == 1 && table == AuditTrailService.tableName) ||
              ((table == 'pairvi_tasks' || table == 'case_checklist_items' || table == 'case_drafts' || table == 'case_related_cases') && rawTables[table] == null)
          ? const <dynamic>[]
          : rawTables[table] as List;
      rowsByTable[table] = rawRows.map((raw) {
        if (raw is! Map) throw const FormatException('बैकअप रिकॉर्ड अमान्य है।');
        return Map<String, dynamic>.from(raw);
      }).toList();
    }

    final backupAuditKey = payloadVersion == 2 ? decoded['auditKey'] : null;
    if (payloadVersion == 2) {
      if (backupAuditKey is! String ||
          !await AuditTrailService.verifyRows(
            rowsByTable[AuditTrailService.tableName]!,
            encodedKey: backupAuditKey,
          )) {
        throw const FormatException('बैकअप की audit history सत्यापित नहीं हुई।');
      }
    }

    final caseIds = <int>{};
    for (final row in rowsByTable['cases']!) {
      if (row['id'] is! int || !caseIds.add(row['id'] as int)) {
        throw const FormatException('बैकअप में केस ID अमान्य या दोहराई गई है।');
      }
    }
    const relatedTables = [
      'hearing_history', 'witnesses', 'accused', 'case_attachments',
      'case_checklist_items',
    ];
    for (final table in relatedTables) {
      for (final row in rowsByTable[table]!) {
        if (row['case_id'] is! int || !caseIds.contains(row['case_id'])) {
          throw FormatException('बैकअप में $table का केस लिंक अमान्य है।');
        }
      }
    }
    for (final row in rowsByTable['case_related_cases']!) {
      final firstId = row['case_id'];
      final secondId = row['related_case_id'];
      if (firstId is! int || secondId is! int || firstId >= secondId ||
          !caseIds.contains(firstId) || !caseIds.contains(secondId)) {
        throw const FormatException('बैकअप में संबंधित मुकदमे का लिंक अमान्य है।');
      }
    }

    // Draft JSON is user-controlled text, but it is only a versioned form
    // payload. Reject malformed/oversized entries before inserting the backup.
    for (final row in rowsByTable['case_drafts']!) {
      final title = row['title'];
      final encoded = row['payload_json'];
      if (title is! String || title.trim().isEmpty || title.length > 120 ||
          encoded is! String || encoded.length > 131072) {
        throw const FormatException('बैकअप में केस ड्राफ्ट अमान्य है।');
      }
      final payload = jsonDecode(encoded);
      if (payload is! Map || payload['version'] != 1 || payload['fields'] is! Map) {
        throw const FormatException('बैकअप में केस ड्राफ्ट का प्रारूप अमान्य है।');
      }
    }

    final db = await DatabaseHelper.instance.database;
    final helper = DatabaseHelper.instance;
    final unresolvedWrites = await db.query(
      DatabaseHelper.tableAttachmentWriteJournal,
      columns: ['vault_id', 'status'],
    );
    if (unresolvedWrites.isNotEmpty) {
      throw StateError('पहले पिछली interrupted attachment recovery पूरी करें; फिर restore करें।');
    }
    // Preflight before creating any restored ciphertext. The transaction below
    // repeats this check to protect against concurrent writes during staging.
    for (final table in _tables) {
      if ((await db.query(table, limit: 1)).isNotEmpty) {
        throw StateError('Restore केवल खाली रजिस्टर में किया जा सकता है।');
      }
    }

    var totalAttachmentBytes = 0;
    final attachmentRows = rowsByTable['case_attachments']!;
    for (final row in attachmentRows) {
      final encoded = row.remove('content');
      if (encoded is! String) {
        throw const FormatException('बैकअप में अटैचमेंट डेटा उपलब्ध नहीं है।');
      }
      final content = base64Decode(encoded);
      totalAttachmentBytes += content.length;
      if (totalAttachmentBytes > _maxAttachmentBytes) {
        throw const FormatException('अटैचमेंट का कुल आकार 40 MB से अधिक है।');
      }
      final fileName = (row['file_name'] ?? '').toString();
      final rawType = (row['file_type'] ?? 'image').toString();
      final fileType = rawType == 'pdf' ? 'pdf' : 'image';
      // This writes a durable pending row before encrypted bytes are created.
      // On interruption the startup reconciler can preserve/offer the file
      // instead of leaving an untracked vault artifact.
      final staged = await helper.stageVaultBytes(
        bytes: content,
        fileName: fileName,
        fileType: fileType,
      );
      row['file_path'] = staged.filePath;
      row['storage_kind'] = 'vault';
      row['vault_id'] = staged.vaultId;
      row['file_type'] = fileType;
    }

    await db.transaction((txn) async {
      for (final table in _tables) {
        if ((await txn.query(table, limit: 1)).isNotEmpty) {
          throw StateError('Restore केवल खाली रजिस्टर में किया जा सकता है।');
        }
      }
      if (backupAuditKey is String) {
        await AuditTrailService.installBackupKey(txn, backupAuditKey);
      }

      for (final table in _tables) {
        for (final row in rowsByTable[table]!) {
          await txn.insert(table, row);
          if (table == 'case_attachments') {
            await helper.commitStagedAttachmentJournal(
              txn,
              vaultId: (row['vault_id'] ?? '').toString(),
              filePath: (row['file_path'] ?? '').toString(),
              fileName: (row['file_name'] ?? '').toString(),
              fileType: (row['file_type'] ?? 'image').toString(),
              caseId: row['case_id'] as int,
            );
          }
        }
      }
      await AuditTrailService.append(
        txn,
        eventType: 'backup.restored',
        entityType: 'backup',
        details: {'case_count': rowsByTable['cases']!.length},
      );

      // Verify all inserted row counts and application-managed relationships
      // before SQLite commits. Any mismatch throws and rolls back the full
      // restore transaction, leaving the original empty register unchanged.
      for (final table in _tables) {
        final countRows = await txn.rawQuery('SELECT COUNT(*) AS count FROM $table');
        final actualCount = (countRows.first['count'] as num?)?.toInt() ?? -1;
        final expectedCount = rowsByTable[table]!.length +
            (table == AuditTrailService.tableName ? 1 : 0);
        if (actualCount != expectedCount) {
          throw StateError('Restore के बाद $table रिकॉर्ड संख्या सत्यापित नहीं हुई।');
        }
      }

      final sqlForeignKeyIssues = await txn.rawQuery('PRAGMA foreign_key_check');
      if (sqlForeignKeyIssues.isNotEmpty) {
        throw StateError('Restore के बाद database foreign-key जाँच असफल हुई।');
      }

      const childTables = [
        'hearing_history',
        'witnesses',
        'accused',
        'case_attachments',
        'case_checklist_items',
      ];
      for (final table in childTables) {
        final result = await txn.rawQuery(
          'SELECT COUNT(*) AS count FROM $table child '
          'LEFT JOIN cases parent ON parent.id = child.case_id '
          'WHERE parent.id IS NULL',
        );
        if (((result.first['count'] as num?)?.toInt() ?? 0) != 0) {
          throw StateError('Restore के बाद $table केस लिंक सत्यापित नहीं हुआ।');
        }
      }
      final relatedIssues = await txn.rawQuery(
        'SELECT COUNT(*) AS count FROM case_related_cases link '
        'LEFT JOIN cases first_case ON first_case.id = link.case_id '
        'LEFT JOIN cases second_case ON second_case.id = link.related_case_id '
        'WHERE first_case.id IS NULL OR second_case.id IS NULL',
      );
      if (((relatedIssues.first['count'] as num?)?.toInt() ?? 0) != 0) {
        throw StateError('Restore के बाद संबंधित मुकदमों के लिंक सत्यापित नहीं हुए।');
      }

      if (backupAuditKey is String) {
        final restoredAuditRows = await txn.query(
          AuditTrailService.tableName,
          orderBy: 'id ASC',
        );
        if (!await AuditTrailService.verifyRows(
          restoredAuditRows,
          encodedKey: backupAuditKey,
        )) {
          throw StateError('Restore के बाद audit history की जाँच असफल हुई।');
        }
      }
    });
  }
}
