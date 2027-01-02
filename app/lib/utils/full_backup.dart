import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:cryptography/cryptography.dart';
import 'package:crypto/crypto.dart' as digest;
import 'package:convert/convert.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:sqflite_sqlcipher/sqflite.dart' show DatabaseExecutor;

import '../database/database_helper.dart';
import '../database/dak_repository.dart';
import '../models/dak_record.dart';
import '../models/dak_intake.dart';
import '../database/gd_repository.dart';
import '../models/gd_report.dart';
import '../models/witness_event.dart';
import '../services/attachment_vault_service.dart';
import '../services/document_vault_storage.dart';
import '../services/audit_trail_service.dart';
import 'secure_settings.dart';
import 'backup_manifest.dart';

/// Password-protected, authenticated backup. Restore is intentionally limited
/// to an empty register so an accidental import cannot overwrite live records.
class FullBackup {
  static Future<void> _verifyExportPreflight(DatabaseExecutor db) async {
    final unresolvedWrites = await db.query(
      DatabaseHelper.tableAttachmentWriteJournal,
      columns: ['vault_id', 'status'],
    );
    if (unresolvedWrites.isNotEmpty) {
      throw StateError(
        'अधूरी attachment recovery को पहले पूरा करें; उसके बाद backup बनाएँ।',
      );
    }
    if (!await AuditTrailService.verifyDatabase(db)) {
      throw StateError(
        'Audit trail integrity check failed; backup export was stopped.',
      );
    }
  }
  static Future<void> _verifySnapshotWrites(DatabaseExecutor txn) async {
    final pendingWrites = await txn.query(
      DatabaseHelper.tableAttachmentWriteJournal,
      columns: ['vault_id', 'status'],
    );
    if (pendingWrites.isNotEmpty) {
      throw StateError('अधूरी attachment recovery के दौरान backup नहीं बनाया जा सकता।');
    }
  }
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
    'dak_records',
    'dak_attachments',
    'dak_sequences',
    'dak_intake_batches',
    'dak_intake_sources',
    'dak_intake_drafts',
    'gd_reports',
    'gd_report_items',
    AuditTrailService.tableName,
  ];
  static bool _attachmentTable(String table) =>
      table == 'case_attachments' ||
      table == 'dak_attachments' ||
      table == 'dak_intake_sources';

  static const _maxPayloadBytes = 64 * 1024 * 1024;
  static const _maxAttachmentBytes = BackupManifest.maxAttachmentBytes;
  static const _iterations = 600000;

  static Future<SecretKey> _deriveKey(String password, List<int> salt) {
    if (password.length < 12) {
      throw ArgumentError('पासवर्ड कम से कम 12 अक्षरों का होना चाहिए।');
    }
    return Pbkdf2(
      macAlgorithm: Hmac.sha256(),
      iterations: _iterations,
      bits: 256,
    ).deriveKey(secretKey: SecretKey(utf8.encode(password)), nonce: salt);
  }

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
    final validId =
        backupId.length == 32 &&
        backupId.codeUnits.every(
          (unit) => (unit >= 48 && unit <= 57) || (unit >= 97 && unit <= 102),
        );
    if (!validId) throw ArgumentError('Backup ID अमान्य है।');

    final db = await DatabaseHelper.instance.database;
    await _verifyExportPreflight(db);

    final temporaryDirectory = await getTemporaryDirectory();
    final tableDirectory = Directory(
      p.join(temporaryDirectory.path, 'pairvi_tables_$backupId'),
    );
    await tableDirectory.create(recursive: true);
    final payloadFile = File(
      p.join(temporaryDirectory.path, 'pairvi_payload_$backupId.json'),
    );
    final tableFiles = <String, File>{};
    final tableManifest = <String, dynamic>{};
    var attachmentBytes = 0;
    var tableBytes = 0;
    void reserveTableBytes(int count) {
      if (count > _maxPayloadBytes - tableBytes) {
        throw StateError('बैकअप का कुल आकार 64 MiB से अधिक है।');
      }
      tableBytes += count;
    }

    try {
      final createdAt = DateTime.now().toUtc().toIso8601String();
      final auditKey = AuditTrailService.exportKey();

      await db.transaction((txn) async {
        await _verifySnapshotWrites(txn);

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
          void writeText(String text) {
            final bytes = utf8.encode(text);
            reserveTableBytes(bytes.length);
            sink.add(bytes);
          }

          try {
            writeText('[');
            while (true) {
              final page = await txn.query(
                table,
                orderBy: 'id ASC',
                limit: 200,
                offset: offset,
              );
              for (final sourceRow in page) {
                if (!firstRow) writeText(',');
                firstRow = false;
                final row = Map<String, dynamic>.from(sourceRow);

                if (_attachmentTable(table)) {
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
                      preview = await AttachmentVaultService.instance
                          .createPreview(
                            vaultPath: path,
                            originalFileName:
                                (sourceRow['file_name'] ?? 'attachment')
                                    .toString(),
                          );
                      sourceFile = preview.file;
                    } else {
                      sourceFile = File(path);
                      if (!await sourceFile.exists()) {
                        throw StateError(
                          'एक अटैचमेंट फ़ाइल डिवाइस पर नहीं मिली।',
                        );
                      }
                    }

                    final fileLength = await sourceFile.length();
                    if (fileLength == 0) {
                      throw StateError(
                        'एक अटैचमेंट फ़ाइल खाली है; इसे backup में शामिल नहीं किया जा सकता।',
                      );
                    }
                    if (fileLength > remainingBytes) {
                      throw StateError(
                        'अटैचमेंट का कुल आकार 40 MB से अधिक है।',
                      );
                    }
                    attachmentBytes += fileLength;

                    final encodedRow = jsonEncode(row);
                    if (!encodedRow.endsWith('}')) {
                      throw StateError('अटैचमेंट metadata अमान्य है।');
                    }
                    writeText(encodedRow.substring(0, encodedRow.length - 1));
                    if (row.isNotEmpty) writeText(',');
                    writeText('"content":"');
                    reserveTableBytes(((fileLength + 2) ~/ 3) * 4);
                    await _writeBase64ToJson(sink, sourceFile, fileLength);
                    writeText('"}');
                  } finally {
                    await preview?.dispose();
                  }
                } else {
                  writeText(jsonEncode(row));
                }
                // Drain disk writes before reading more database rows.
                await sink.flush();
                rowCount++;
              }
              if (page.length < 200) break;
              offset += page.length;
            }
            writeText(']');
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

  static Future<void> _writeBase64ToJson(IOSink sink, File file, int expectedLength) async {
    var carry = <int>[];
    var received = 0;
    await for (final chunk in file.openRead()) {
      received += chunk.length;
      if (received > expectedLength) {
        throw StateError('Attachment changed while creating backup.');
      }
      final combined = <int>[...carry, ...chunk];
      final completeLength = combined.length - (combined.length % 3);
      if (completeLength > 0) {
        sink.write(base64Encode(combined.sublist(0, completeLength)));
      }
      carry = combined.sublist(completeLength);
      await sink.flush();
    }
    if (received != expectedLength) {
      throw StateError('Attachment changed while creating backup.');
    }
    if (carry.isNotEmpty) sink.write(base64Encode(carry));
  }

  static Future<File> export(String password) async {
    if (password.length < 12) {
      throw ArgumentError('पासवर्ड कम से कम 12 अक्षरों का होना चाहिए।');
    }
    final db = await DatabaseHelper.instance.database;
    await _verifyExportPreflight(db);
    var attachmentBytes = 0;
    final tables = await db.transaction((txn) async {
      await _verifySnapshotWrites(txn);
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
        )).map((row) => Map<String, dynamic>.from(row)).toList();
        if (_attachmentTable(table)) {
          for (final row in rows) {
            final path = (row.remove('file_path') ?? '').toString();
            if (path.isEmpty) {
              throw StateError('एक अटैचमेंट का फ़ाइल पथ उपलब्ध नहीं है।');
            }
            final remainingBytes = _maxAttachmentBytes - attachmentBytes;
            final storageKind = (row['storage_kind'] ?? 'legacy').toString();
            late final List<int> content;
            if (storageKind == 'vault') {
              final preview = await AttachmentVaultService.instance
                  .createPreview(
                    vaultPath: path,
                    originalFileName: (row['file_name'] ?? 'attachment')
                        .toString(),
                  );
              try {
                // Check the decrypted file's size before loading it into memory.
                // The vault decrypt itself is streaming and writes only to cache.
                final previewLength = await preview.file.length();
                if (previewLength == 0) {
                  throw StateError(
                    'एक अटैचमेंट फ़ाइल खाली है; इसे backup में शामिल नहीं किया जा सकता।',
                  );
                }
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
              if (fileLength == 0) {
                throw StateError(
                  'एक अटैचमेंट फ़ाइल खाली है; इसे backup में शामिल नहीं किया जा सकता।',
                );
              }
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

    final payload = utf8.encode(
      jsonEncode({
        'format': 'court-pairvi-encrypted-backup',
        'version': 2,
        'createdAt': DateTime.now().toUtc().toIso8601String(),
        'auditKey': AuditTrailService.exportKey(),
        'tables': tables,
      }),
    );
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
    final file = File(
      p.join(
        dir.path,
        'court-pairvi-${DateTime.now().microsecondsSinceEpoch}.pairvi',
      ),
    );
    await file.writeAsString(envelope, flush: true);
    try {
      await SecureSettings.write(
        'health_last_full_backup_utc',
        DateTime.now().toUtc().toIso8601String(),
      );
    } catch (_) {
      // Backup bytes are already complete. A health-metadata write failure
      // must not block the user from saving the backup; S07 will report the
      // timestamp as unavailable on the next check.
    }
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
      throw const FormatException(
        'यह समर्थित कोर्ट पैरवी बैकअप फ़ाइल नहीं है।',
      );
    }

    List<int> bytes(String key) {
      final value = envelope[key];
      if (value is! String)
        throw FormatException('बैकअप फ़ील्ड $key अमान्य है।');
      return base64Decode(value);
    }

    final salt = bytes('salt');
    final nonce = bytes('nonce');
    final mac = bytes('mac');
    if (salt.length != 16 || nonce.length != 12 || mac.length != 16) {
      throw const FormatException('बैकअप key parameters अमान्य हैं।');
    }
    final clearText = await AesGcm.with256bits().decrypt(
      SecretBox(bytes('data'), nonce: nonce, mac: Mac(mac)),
      secretKey: await _deriveKey(password, salt),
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

  /// Read-only restore preflight. Never clears or overwrites existing rows.
  static Future<bool> isRegisterEmpty() async {
    final db = await DatabaseHelper.instance.database;
    final unresolvedWrites = await db.query(
      DatabaseHelper.tableAttachmentWriteJournal,
      columns: ['vault_id', 'status'],
    );
    if (unresolvedWrites.isNotEmpty) return false;
    for (final table in _tables) {
      if ((await db.query(table, limit: 1)).isNotEmpty) return false;
    }
    return true;
  }

  /// Validates DAK relations and sequence watermarks before encrypted I/O.
  static void validateDakBackupRows(
    Map<String, List<Map<String, dynamic>>> tables,
    Set<int> caseIds,
  ) {
    final ids = <int>{};
    final serials = <String>{};
    final usedByYear = <int, int>{};
    for (final row in tables[DakRepository.tableRecords] ?? const []) {
      final record = DakRecord.fromMap(row);
      final match = RegExp(r'^DAK/(\d{4})/(\d{6,})$')
          .firstMatch(record.serialNumber);
      if (record.id == null ||
          record.id! <= 0 ||
          !ids.add(record.id!) ||
          !serials.add(record.serialNumber) ||
          match == null ||
          (record.caseId != null && !caseIds.contains(record.caseId)) ||
          DateTime.tryParse(record.createdAt) == null ||
          DateTime.tryParse(record.updatedAt) == null) {
        throw const FormatException(
          'बैकअप में डाक पहचान, क्रमांक या केस लिंक अमान्य है।',
        );
      }
      final year = int.parse(match.group(1)!);
      final number = int.parse(match.group(2)!);
      if (year < 1900 || year > 2100 || number < 1) {
        throw const FormatException('बैकअप में डाक क्रमांक अमान्य है।');
      }
      if (number > (usedByYear[year] ?? 0)) usedByYear[year] = number;
    }
    final sequences = <int>{};
    for (final row in tables[DakRepository.tableSequences] ?? const []) {
      final year = row['id'];
      final next = row['next_value'];
      if (year is! int ||
          year < 1900 ||
          year > 2100 ||
          !sequences.add(year) ||
          next is! int ||
          next <= (usedByYear[year] ?? 0)) {
        throw const FormatException('बैकअप में डाक क्रमांक अनुक्रम अमान्य है।');
      }
    }
    if (usedByYear.keys.any((year) => !sequences.contains(year))) {
      throw const FormatException(
        'बैकअप में डाक क्रमांक अनुक्रम उपलब्ध नहीं है।',
      );
    }
    final attachmentIds = <int>{};
    for (final row in tables[DakRepository.tableAttachments] ?? const []) {
      final id = row['id'];
      final owner = row['dak_id'];
      final name = row['file_name'];
      if (id is! int ||
          id <= 0 ||
          !attachmentIds.add(id) ||
          owner is! int ||
          !ids.contains(owner) ||
          name is! String ||
          name.trim().isEmpty ||
          name.length > 255 ||
          name.contains('/') ||
          name.contains(r'\') ||
          (row['file_type'] != 'image' && row['file_type'] != 'pdf')) {
        throw const FormatException(
          'बैकअप में डाक अटैचमेंट लिंक या metadata अमान्य है।',
        );
      }
    }
  }

  /// Durable AI work is part of the backup, including original documents.
  /// All page links use preserved source row IDs; vault paths are recreated.
  static void validateDakIntakeBackupRows(
    Map<String, List<Map<String, dynamic>>> tables,
    Set<int> caseIds,
  ) {
    const invalid = FormatException(
      'बैकअप में डाक ड्राफ्ट या मूल स्रोत अमान्य है।',
    );
    bool validTime(Object? value) =>
        value is String && DateTime.tryParse(value) != null;
    bool validHash(Object? value) =>
        value is String && RegExp(r'^[a-f0-9]{64}$').hasMatch(value);
    final batches = <int>{};
    for (final row in tables['dak_intake_batches'] ?? const []) {
      final id = row['id'];
      final text = row['input_text'];
      final error = row['error'];
      if (id is! int ||
          id <= 0 ||
          !batches.add(id) ||
          text is! String ||
          text.length > 30000 ||
          error is! String ||
          error.length > 30000 ||
          !validTime(row['created_at_utc']) ||
          !validTime(row['updated_at_utc'])) {
        throw invalid;
      }
    }
    final sources = <int, ({int batch, List<int> pages})>{};
    final fingerprints = <String>{};
    for (final row in tables['dak_intake_sources'] ?? const []) {
      final id = row['id'];
      final batch = row['batch_id'];
      final name = row['file_name'];
      final type = row['file_type'];
      final mime = row['mime_type'];
      final encodedPages = row['original_pages_json'];
      final content = row['content'];
      if (id is! int ||
          id <= 0 ||
          sources.containsKey(id) ||
          batch is! int ||
          !batches.contains(batch) ||
          name is! String ||
          name.trim().isEmpty ||
          name.length > 255 ||
          name.contains('/') ||
          name.contains(r'\') ||
          !const {'image', 'pdf'}.contains(type) ||
          (type == 'pdf'
              ? mime != 'application/pdf'
              : !const {'image/jpeg', 'image/png'}.contains(mime)) ||
          encodedPages is! String ||
          encodedPages.length > 20000 ||
          content is! String ||
          !validHash(row['fingerprint']) ||
          !fingerprints.add('$batch:${row['fingerprint']}')) {
        throw invalid;
      }
      try {
        final rawPages = jsonDecode(encodedPages);
        if (rawPages is! List ||
            rawPages.isEmpty ||
            rawPages.length > 20 ||
            rawPages.any((page) => page is! int || page < 1 || page > 100000) ||
            rawPages.toSet().length != rawPages.length ||
            (type == 'image' && rawPages.length != 1))
          throw invalid;
        final pages = List<int>.from(rawPages);
        final bytes = base64Decode(content);
        if (bytes.isEmpty || bytes.length > _maxAttachmentBytes) throw invalid;
        final output = AccumulatorSink<digest.Digest>();
        final input = digest.sha256.startChunkedConversion(output);
        input.add(bytes);
        input.add(utf8.encode(jsonEncode(pages)));
        input.close();
        if (output.events.single.toString() != row['fingerprint']) throw invalid;
        sources[id] = (batch: batch, pages: pages);
      } on FormatException {
        rethrow;
      } catch (_) {
        throw invalid;
      }
    }
    final draftIds = <int>{};
    fingerprints.clear();
    for (final row in tables['dak_intake_drafts'] ?? const []) {
      final id = row['id'];
      final batch = row['batch_id'];
      final saved = row['saved_dak_id'];
      final error = row['error'];
      if (id is! int ||
          id <= 0 ||
          !draftIds.add(id) ||
          batch is! int ||
          !batches.contains(batch) ||
          !const {0, 1}.contains(row['reviewed']) ||
          (saved != null &&
              (saved is! int || saved <= 0 || row['reviewed'] != 1)) ||
          error is! String ||
          error.length > 30000 ||
          !validTime(row['updated_at_utc']) ||
          !validHash(row['fingerprint']) ||
          !fingerprints.add('$batch:${row['fingerprint']}'))
        throw invalid;
      for (final key in [
        'candidate_json',
        'record_json',
        'source_pages_json',
      ]) {
        final value = row[key];
        if (value is! String || value.length > 2 * 1024 * 1024) throw invalid;
      }
      try {
        final rawMapping = jsonDecode(row['source_pages_json'] as String);
        if (rawMapping is! Map ||
            rawMapping.keys.any(
              (key) =>
                  key is! String ||
                  int.tryParse(key) == null ||
                  '${int.parse(key)}' != key,
            )) {
          throw invalid;
        }
        final draft = DakIntakeDraft.fromMap(row);
        draft.record.validate();
        if (draft.record.id != null ||
            draft.record.serialNumber.isNotEmpty ||
            (draft.record.caseId != null &&
                !caseIds.contains(draft.record.caseId))) {
          throw invalid;
        }
        for (final entry in draft.sourcePages.entries) {
          final source = sources[entry.key];
          if (source == null ||
              source.batch != batch ||
              entry.value.isEmpty ||
              entry.value.toSet().length != entry.value.length ||
              entry.value.any((page) => !source.pages.contains(page)))
            throw invalid;
        }
        // saved_dak_id is a historical idempotency marker. A user may have
        // deleted that live record; restoring must not turn it into a new draft.
      } on FormatException {
        rethrow;
      } catch (_) {
        throw invalid;
      }
    }
  }

  /// GD history is validated before any restored ciphertext or SQL writes.
  /// Null live DAK links are valid; immutable source identity/text must remain.
  static void validateGdBackupRows(
    Map<String, List<Map<String, dynamic>>> tables,
  ) {
    final rawReports = tables[GdRepository.tableReports] ?? const [];
    final rawItems = tables[GdRepository.tableItems] ?? const [];
    final records = <int, DakRecord>{
      for (final row in tables[DakRepository.tableRecords] ?? const [])
        (row['id'] as int): DakRecord.fromMap(row),
    };
    final reportRows = <int, Map<String, dynamic>>{};
    for (final row in rawReports) {
      final id = row['id'];
      if (id is! int || id <= 0 || reportRows.containsKey(id)) {
        throw const FormatException(
          'बैकअप में GD रिपोर्ट पहचान अमान्य या दोहराई गई है।',
        );
      }
      reportRows[id] = row;
    }
    final itemIds = <int>{};
    final byReport = <int, List<GdReportItem>>{};
    for (final row in rawItems) {
      final item = GdReportItem.fromMap(row);
      final live = records[item.dakId];
      if (!itemIds.add(item.id!) ||
          !reportRows.containsKey(item.reportId) ||
          (item.dakId != null &&
              (live == null || live.serialNumber != item.sourceSerial))) {
        throw const FormatException(
          'बैकअप में GD स्रोत लिंक या पहचान अमान्य है।',
        );
      }
      byReport.putIfAbsent(item.reportId!, () => []).add(item);
    }
    final reports = <int, GdReport>{};
    for (final entry in reportRows.entries) {
      final items = byReport[entry.key] ?? <GdReportItem>[];
      items.sort((a, b) => a.position.compareTo(b.position));
      reports[entry.key] = GdReport.fromMap(entry.value, items: items);
    }
    final identities = <int, Set<String>>{
      for (final report in reports.values)
        report.id!: {
          for (final item in report.items) ...[
            'id:${item.sourceDakId}',
            'serial:${item.sourceSerial}',
          ],
        },
    };
    bool overlaps(GdReport first, GdReport second) =>
        identities[first.id]!.any(identities[second.id]!.contains);
    for (final report in reports.values) {
      for (final acknowledgedId in report.acknowledgedConflictingReportIds) {
        final other = reports[acknowledgedId];
        if (other == null ||
            other.status == GdReportStatus.draft ||
            !overlaps(report, other)) {
          throw const FormatException(
            'बैकअप में GD दोहराव पुष्टि का रिपोर्ट लिंक अमान्य है।',
          );
        }
      }
    }
    final enteredByIdentity = <String, Set<int>>{};
    for (final report in reports.values.where(
      (report) => report.status == GdReportStatus.entered,
    )) {
      final conflicts = <int>{
        for (final identity in identities[report.id]!)
          ...?enteredByIdentity[identity],
      };
      for (final otherId in conflicts) {
        if (!report.acknowledgedConflictingReportIds.contains(otherId) &&
            !reports[otherId]!.acknowledgedConflictingReportIds.contains(
              report.id,
            )) {
          throw const FormatException(
            'बैकअप में दोहराई गई दर्ज GD की स्पष्ट पुष्टि उपलब्ध नहीं है।',
          );
        }
      }
      for (final identity in identities[report.id]!) {
        enteredByIdentity.putIfAbsent(identity, () => {}).add(report.id!);
      }
    }
  }

  /// Restores an already-authenticated payload after validating every record
  /// and relation. The final SQL transaction performs post-insert checks before
  /// commit so any mismatch rolls the entire restore back.
  static Future<void> restorePayload(Map<String, dynamic> decoded) async {
    final payloadVersion = decoded['version'];
    if (decoded['format'] != 'court-pairvi-encrypted-backup' ||
        (payloadVersion != 1 && payloadVersion != 2) ||
        decoded['tables'] is! Map) {
      throw const FormatException('बैकअप डेटा अमान्य है।');
    }
    final rawTables = decoded['tables'] as Map;
    const intakeTables = [
      'dak_intake_batches',
      'dak_intake_sources',
      'dak_intake_drafts',
    ];
    if (intakeTables.any((table) => rawTables[table] != null) &&
        intakeTables.any((table) => rawTables[table] is! List)) {
      throw const FormatException(
        'बैकअप में डाक ड्राफ्ट और स्रोत की सभी सूचियाँ आवश्यक हैं।',
      );
    }
    if ((rawTables['gd_reports'] != null ||
            rawTables['gd_report_items'] != null) &&
        (rawTables['gd_reports'] is! List ||
            rawTables['gd_report_items'] is! List)) {
      throw const FormatException(
        'बैकअप में GD रिपोर्ट और स्रोत की दोनों सूचियाँ आवश्यक हैं।',
      );
    }
    // Older v1/v2 payloads predate tasks, checklist and case-draft tables.
    // Missing optional tables are restored as empty collections.
    final requiredTables = _tables.where(
      (table) =>
          table != 'pairvi_tasks' &&
          table != 'case_checklist_items' &&
          table != 'case_drafts' &&
          table != 'case_related_cases' &&
          table != 'dak_records' &&
          table != 'dak_attachments' &&
          table != 'dak_sequences' &&
          !table.startsWith('dak_intake_') &&
          table != 'gd_reports' &&
          table != 'gd_report_items' &&
          (payloadVersion == 2 || table != AuditTrailService.tableName),
    );
    for (final table in requiredTables) {
      if (rawTables[table] is! List) {
        throw FormatException('बैकअप में $table डेटा उपलब्ध नहीं है।');
      }
    }

    if (rawTables.keys.any((key) => !_tables.contains(key)) ||
        rawTables.values.any((rows) => rows != null && rows is! List)) {
      throw const FormatException('बैकअप में अमान्य table data मिला।');
    }
    final rowsByTable = <String, List<Map<String, dynamic>>>{};
    for (final table in _tables) {
      final rawRows =
          (payloadVersion == 1 && table == AuditTrailService.tableName) ||
              ((table == 'pairvi_tasks' ||
                      table == 'case_checklist_items' ||
                      table == 'case_drafts' ||
                      table == 'case_related_cases' ||
                      table.startsWith('dak_') ||
                      table.startsWith('gd_')) &&
                  rawTables[table] == null)
          ? const <dynamic>[]
          : rawTables[table] as List;
      final ids = <int>{};
      rowsByTable[table] = rawRows.map((raw) {
        if (raw is! Map)
          throw const FormatException('बैकअप रिकॉर्ड अमान्य है।');
        final id = raw['id'];
        if (id is! int || id <= 0 || !ids.add(id)) {
          throw FormatException('बैकअप में $table रिकॉर्ड ID अमान्य या दोहराई गई है।');
        }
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
        throw const FormatException(
          'बैकअप की audit history सत्यापित नहीं हुई।',
        );
      }
    }

    final caseIds = <int>{};
    for (final row in rowsByTable['cases']!) {
      if (row['id'] is! int || !caseIds.add(row['id'] as int)) {
        throw const FormatException('बैकअप में केस ID अमान्य या दोहराई गई है।');
      }
    }
    const relatedTables = [
      'hearing_history',
      'witnesses',
      'accused',
      'case_attachments',
      'case_checklist_items',
    ];
    for (final table in relatedTables) {
      for (final row in rowsByTable[table]!) {
        if (row['case_id'] is! int || !caseIds.contains(row['case_id'])) {
          throw FormatException('बैकअप में $table का केस लिंक अमान्य है।');
        }
      }
    }
    validateDakBackupRows(rowsByTable, caseIds);
    validateDakIntakeBackupRows(rowsByTable, caseIds);
    validateGdBackupRows(rowsByTable);

    final witnessHearings = <int, int>{
      for (final row in rowsByTable['hearing_history']!)
        row['id'] as int: row['case_id'] as int,
    };
    final witnessDocuments = <int, int>{
      for (final row in rowsByTable['case_attachments']!)
        row['id'] as int: row['case_id'] as int,
    };
    for (final row in rowsByTable['witnesses']!) {
      WitnessEvent.validateLinks(
        WitnessEvent.decode(row['event_history_json']),
        row['case_id'] as int,
        witnessHearings,
        witnessDocuments,
      );
    }
    for (final row in rowsByTable['case_related_cases']!) {
      final firstId = row['case_id'];
      final secondId = row['related_case_id'];
      if (firstId is! int ||
          secondId is! int ||
          firstId >= secondId ||
          !caseIds.contains(firstId) ||
          !caseIds.contains(secondId)) {
        throw const FormatException(
          'बैकअप में संबंधित मुकदमे का लिंक अमान्य है।',
        );
      }
    }

    // Draft JSON is user-controlled text, but it is only a versioned form
    // payload. Reject malformed/oversized entries before inserting the backup.
    for (final row in rowsByTable['case_drafts']!) {
      final title = row['title'];
      final encoded = row['payload_json'];
      if (title is! String ||
          title.trim().isEmpty ||
          title.length > 120 ||
          encoded is! String ||
          encoded.length > 131072) {
        throw const FormatException('बैकअप में केस ड्राफ्ट अमान्य है।');
      }
      final payload = jsonDecode(encoded);
      if (payload is! Map ||
          payload['version'] != 1 ||
          payload['fields'] is! Map) {
        throw const FormatException(
          'बैकअप में केस ड्राफ्ट का प्रारूप अमान्य है।',
        );
      }
    }

    final db = await DatabaseHelper.instance.database;
    final helper = DatabaseHelper.instance;
    final unresolvedWrites = await db.query(
      DatabaseHelper.tableAttachmentWriteJournal,
      columns: ['vault_id', 'status'],
    );
    if (unresolvedWrites.isNotEmpty) {
      throw StateError(
        'पहले पिछली interrupted attachment recovery पूरी करें; फिर restore करें।',
      );
    }
    // Preflight before creating any restored ciphertext. The transaction below
    // repeats this check to protect against concurrent writes during staging.
    for (final table in _tables) {
      if ((await db.query(table, limit: 1)).isNotEmpty) {
        throw StateError('Restore केवल खाली रजिस्टर में किया जा सकता है।');
      }
    }

    final attemptVaultIds = <String>{};
    final previousAuditKey = AuditTrailService.exportKey();
    try {
    var totalAttachmentBytes = 0;
    final attachmentRows = [
      ...rowsByTable['case_attachments']!,
      ...rowsByTable['dak_attachments']!,
      ...rowsByTable['dak_intake_sources']!,
    ];
    for (final row in attachmentRows) {
      final encoded = row.remove('content');
      if (encoded is! String) {
        throw const FormatException('बैकअप में अटैचमेंट डेटा उपलब्ध नहीं है।');
      }
      final content = base64Decode(encoded);
      if (content.isEmpty) {
        throw const FormatException('बैकअप में खाली अटैचमेंट डेटा मिला।');
      }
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
      final reservedId = AttachmentVaultService.instance.newVaultId();
      attemptVaultIds.add(reservedId); // Track before the first fallible write.
      final staged = await helper.stageVaultBytes(
        bytes: content,
        fileName: fileName,
        fileType: fileType,
        reservedVaultId: reservedId,
      );
      // Legacy names may contain surrounding whitespace; use the exact
      // canonical metadata recorded by staging when consuming its journal.
      row['file_name'] = staged.fileName;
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
          if (_attachmentTable(table)) {
            await helper.commitStagedAttachmentJournal(
              txn,
              vaultId: (row['vault_id'] ?? '').toString(),
              filePath: (row['file_path'] ?? '').toString(),
              fileName: (row['file_name'] ?? '').toString(),
              fileType: (row['file_type'] ?? 'image').toString(),
              caseId: table == 'case_attachments' ? row['case_id'] as int : 0,
            );
          }
        }
      }
      await DatabaseHelper.restoreAuditedRecordIdWatermarks(txn);
      await AuditTrailService.append(
        txn,
        eventType: 'backup.restored',
        entityType: 'backup',
        details: {
          'case_count': rowsByTable['cases']!.length,
          'dak_count': rowsByTable['dak_records']!.length,
          'dak_draft_count': rowsByTable['dak_intake_drafts']!.length,
          'gd_report_count': rowsByTable['gd_reports']!.length,
        },
      );

      for (final table in _tables) {
        final countRows = await txn.rawQuery(
          'SELECT COUNT(*) AS count FROM $table',
        );
        final actualCount = (countRows.first['count'] as num?)?.toInt() ?? -1;
        final expectedCount =
            rowsByTable[table]!.length +
            (table == AuditTrailService.tableName ? 1 : 0);
        if (actualCount != expectedCount) {
          throw StateError(
            'Restore के बाद $table रिकॉर्ड संख्या सत्यापित नहीं हुई।',
          );
        }
      }

      final foreignKeyIssues = await txn.rawQuery('PRAGMA foreign_key_check');
      if (foreignKeyIssues.isNotEmpty) {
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

      final dakIssues = await txn.rawQuery(
        'SELECT COUNT(*) AS count FROM dak_attachments child '
        'LEFT JOIN dak_records parent ON parent.id = child.dak_id WHERE parent.id IS NULL',
      );
      final dakCaseIssues = await txn.rawQuery(
        'SELECT COUNT(*) AS count FROM dak_records child '
        'LEFT JOIN cases parent ON parent.id = child.case_id '
        'WHERE child.case_id IS NOT NULL AND parent.id IS NULL',
      );
      if ((dakIssues.single['count'] as num).toInt() != 0 ||
          (dakCaseIssues.single['count'] as num).toInt() != 0) {
        throw StateError('Restore के बाद डाक लिंक सत्यापित नहीं हुए।');
      }
      for (final table in ['dak_intake_sources', 'dak_intake_drafts']) {
        final issues = await txn.rawQuery(
          'SELECT COUNT(*) AS count FROM $table child '
          'LEFT JOIN dak_intake_batches parent ON parent.id = child.batch_id '
          'WHERE parent.id IS NULL',
        );
        if ((issues.single['count'] as num).toInt() != 0) {
          throw StateError(
            'Restore के बाद डाक ड्राफ्ट के स्रोत सत्यापित नहीं हुए।',
          );
        }
      }
      final gdIssues = await txn.rawQuery(
        'SELECT COUNT(*) AS count FROM gd_report_items item '
        'LEFT JOIN gd_reports report ON report.id = item.report_id '
        'LEFT JOIN dak_records dak ON dak.id = item.dak_id '
        'WHERE report.id IS NULL OR (item.dak_id IS NOT NULL AND '
        '(dak.id IS NULL OR dak.serial_number != item.source_serial OR dak.id != item.source_dak_id))',
      );
      if ((gdIssues.single['count'] as num).toInt() != 0) {
        throw StateError('Restore के बाद GD स्रोत लिंक सत्यापित नहीं हुए।');
      }

      final relatedIssues = await txn.rawQuery(
        'SELECT COUNT(*) AS count FROM case_related_cases link '
        'LEFT JOIN cases first_case ON first_case.id = link.case_id '
        'LEFT JOIN cases second_case ON second_case.id = link.related_case_id '
        'WHERE first_case.id IS NULL OR second_case.id IS NULL',
      );
      if (((relatedIssues.first['count'] as num?)?.toInt() ?? 0) != 0) {
        throw StateError(
          'Restore के बाद संबंधित मुकदमों के लिंक सत्यापित नहीं हुए।',
        );
      }

      if (backupAuditKey is String) {
        if (!await AuditTrailService.verifyDatabase(txn)) {
          throw StateError('Restore के बाद audit history की जाँच असफल हुई।');
        }
      }
    });
    } catch (_) {
      // The SQL transaction has rolled back before this handler runs. Restore
      // the empty destination's key as secure storage is not transactional.
      try { await AuditTrailService.installBackupKey(db, previousAuditKey); } catch (_) {}
      try { await helper.rollbackRestoreAttachments(attemptVaultIds); } catch (_) {}
      rethrow;
    }
  }
}
