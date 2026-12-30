import 'dart:convert';

import 'package:cryptography/cryptography.dart';

import '../services/audit_trail_service.dart';
import 'portable_preferences.dart';
import 'dak_learning.dart';

/// Metadata returned after a portable backup has been authenticated and its
/// encrypted payload manifest has been checked, but before any DB mutation.
class BackupInspection {
  const BackupInspection({
    required this.backupId,
    required this.createdAtUtc,
    required this.schemaVersion,
    required this.formatVersion,
    required this.caseCount,
    required this.hearingCount,
    required this.witnessCount,
    required this.accusedCount,
    required this.attachmentCount,
    required this.taskCount,
    required this.auditEventCount,
    this.dakCount = 0,
    this.dakAttachmentCount = 0,
    this.dakBatchCount = 0,
    this.dakDraftCount = 0,
    this.dakSourceCount = 0,
    this.gdReportCount = 0,
    this.gdItemCount = 0,
  });

  final String backupId;
  final String createdAtUtc;
  final int schemaVersion;
  final int formatVersion;
  final int caseCount;
  final int hearingCount;
  final int witnessCount;
  final int accusedCount;
  final int attachmentCount;
  final int taskCount;
  final int auditEventCount;
  final int dakCount;
  final int dakAttachmentCount;
  final int dakBatchCount;
  final int dakDraftCount;
  final int dakSourceCount;
  final int gdReportCount;
  final int gdItemCount;
}

/// Versioned, per-table integrity manifest. The manifest is embedded inside
/// the authenticated Tink Streaming AEAD payload; SHA-256 checks each logical
/// table entry after decryption and before restore can touch the database.
class BackupManifest {
  BackupManifest._();

  static const int maxAttachmentBytes = 40 * 1024 * 1024;
  static const String format = 'court-pairvi-entry-manifest';
  static const List<String> tableNames = [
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

  static Future<Map<String, dynamic>> create({
    required Map<String, dynamic> payload,
    required String backupId,
    required int schemaVersion,
  }) async {
    final rawTables = payload['tables'];
    if (rawTables is! Map) {
      throw const FormatException('बैकअप में table डेटा उपलब्ध नहीं है।');
    }

    final entries = <String, dynamic>{};
    for (final table in tableNames) {
      final rows = rawTables[table];
      if (rows is! List) {
        throw FormatException('बैकअप में $table डेटा उपलब्ध नहीं है।');
      }
      final hashSink = Sha256().newHashSink();
      final countingSink = _HashCountingSink(hashSink);
      final jsonSink = JsonUtf8Encoder().startChunkedConversion(countingSink);
      jsonSink.add(rows);
      jsonSink.close();
      final digest = await hashSink.hash();
      entries[table] = {
        'record_count': rows.length,
        'byte_length': countingSink.byteLength,
        'sha256': base64Encode(digest.bytes),
      };
    }

    return {
      'format': format,
      'version': 1,
      'backup_id': backupId,
      'schema_version': schemaVersion,
      'entries': entries,
    };
  }

  static Future<BackupInspection> verify({
    required Map<String, dynamic> payload,
    required String expectedBackupId,
    required int maximumSchemaVersion,
    int maximumAttachmentBytes = maxAttachmentBytes,
  }) async {
    if (payload['format'] != 'court-pairvi-encrypted-backup' ||
        payload['version'] != 3 ||
        payload['backupId'] != expectedBackupId ||
        payload['schemaVersion'] is! int ||
        (payload['schemaVersion'] as int) < 1 ||
        (payload['schemaVersion'] as int) > maximumSchemaVersion) {
      throw const FormatException(
        'बैकअप संस्करण या schema metadata अमान्य है।',
      );
    }

    final portableSettings = payload['portableSettings'];
    if (portableSettings != null) {
      if (portableSettings is! Map ||
          portableSettings.keys.any((key) => !const {'backupRetentionCount','caseParserRules','dakParserRules','preferences'}.contains(key)) ||
          (portableSettings['preferences'] != null && !PortablePreferences.validMap(portableSettings['preferences'])) ||
          ['caseParserRules','dakParserRules'].any((key) => portableSettings[key] != null &&
              (portableSettings[key] is! String || (portableSettings[key] as String).length >
                  (key == 'dakParserRules' ? DakLearning.maxEncodedLength : 100000))) ||
          (portableSettings['backupRetentionCount'] != null &&
              (portableSettings['backupRetentionCount'] is! int ||
                  (portableSettings['backupRetentionCount'] as int) < 1 ||
                  (portableSettings['backupRetentionCount'] as int) > 10))) {
        throw const FormatException('बैकअप में portable settings अमान्य हैं।');
      }
    }

    final rawManifest = payload['manifest'];
    final rawTables = payload['tables'];
    if (rawManifest is! Map ||
        rawTables is! Map ||
        rawManifest['format'] != format ||
        rawManifest['version'] != 1 ||
        rawManifest['backup_id'] != expectedBackupId ||
        rawManifest['schema_version'] != payload['schemaVersion'] ||
        rawManifest['entries'] is! Map) {
      throw const FormatException('बैकअप manifest अमान्य है।');
    }

    final caseAttachments = rawTables['case_attachments'];
    final dakAttachments = rawTables['dak_attachments'];
    final dakSources = rawTables['dak_intake_sources'];
    if (caseAttachments is! List ||
        (dakAttachments != null && dakAttachments is! List) ||
        (dakSources != null && dakSources is! List)) {
      throw const FormatException('बैकअप में अटैचमेंट डेटा उपलब्ध नहीं है।');
    }
    final attachmentRows = [
      ...caseAttachments,
      ...?(dakAttachments as List?),
      ...?(dakSources as List?),
    ];
    if (attachmentRows.length > 100000) {
      throw const FormatException('बैकअप में अटैचमेंट डेटा उपलब्ध नहीं है।');
    }
    if (maximumAttachmentBytes < 0) {
      throw ArgumentError.value(
        maximumAttachmentBytes,
        'maximumAttachmentBytes',
        'अटैचमेंट आकार सीमा ऋणात्मक नहीं हो सकती।',
      );
    }
    var totalAttachmentBytes = 0;
    for (final attachment in attachmentRows) {
      if (attachment is! Map || attachment['content'] is! String) {
        throw const FormatException('बैकअप में अटैचमेंट डेटा अमान्य है।');
      }
      List<int> attachmentBytes;
      try {
        attachmentBytes = base64Decode(attachment['content'] as String);
      } on FormatException {
        throw const FormatException('बैकअप में अटैचमेंट encoding अमान्य है।');
      }
      if (attachmentBytes.isEmpty) {
        throw const FormatException('बैकअप में खाली अटैचमेंट डेटा मिला।');
      }
      totalAttachmentBytes += attachmentBytes.length;
      if (totalAttachmentBytes > maximumAttachmentBytes) {
        throw const FormatException(
          'बैकअप में अटैचमेंट का कुल आकार 40 MB से अधिक है।',
        );
      }
    }

    final manifestEntries = rawManifest['entries'] as Map;
    for (final table in tableNames) {
      final rows = rawTables[table];
      final entry = manifestEntries[table];
      if (((table.startsWith('dak_intake_') &&
                  (payload['schemaVersion'] as int) < 21) ||
              (table.startsWith('dak_') &&
                  (payload['schemaVersion'] as int) < 19) ||
              (table.startsWith('gd_') &&
                  (payload['schemaVersion'] as int) < 20)) &&
          rows == null &&
          entry == null)
        continue;
      if (rows is! List ||
          entry is! Map ||
          entry['record_count'] != rows.length ||
          entry['byte_length'] is! int ||
          entry['sha256'] is! String) {
        throw FormatException('बैकअप में $table manifest entry अमान्य है।');
      }
      final hashSink = Sha256().newHashSink();
      final countingSink = _HashCountingSink(hashSink);
      final jsonSink = JsonUtf8Encoder().startChunkedConversion(countingSink);
      jsonSink.add(rows);
      jsonSink.close();
      final digest = await hashSink.hash();
      if (countingSink.byteLength != entry['byte_length']) {
        throw FormatException('$table डेटा का आकार manifest से मेल नहीं खाता।');
      }
      if (base64Encode(digest.bytes) != entry['sha256']) {
        throw FormatException('$table डेटा की integrity जाँच असफल हुई।');
      }
    }

    final allowed = tableNames.toSet();
    if (manifestEntries.keys.any(
          (key) => key is! String || !allowed.contains(key),
        ) ||
        rawTables.keys.any((key) => key is! String || !allowed.contains(key))) {
      throw const FormatException('बैकअप में अनजान table entry मिली।');
    }

    final counts = <String, int>{
      for (final table in tableNames)
        table: (rawTables[table] as List?)?.length ?? 0,
    };
    final createdAt = payload['createdAt'];
    if (createdAt is! String || DateTime.tryParse(createdAt) == null) {
      throw const FormatException('बैकअप निर्माण समय अमान्य है।');
    }
    return BackupInspection(
      backupId: expectedBackupId,
      createdAtUtc: createdAt,
      schemaVersion: payload['schemaVersion'] as int,
      formatVersion: 3,
      caseCount: counts['cases']!,
      hearingCount: counts['hearing_history']!,
      witnessCount: counts['witnesses']!,
      accusedCount: counts['accused']!,
      attachmentCount:
          counts['case_attachments']! +
          counts['dak_attachments']! +
          counts['dak_intake_sources']!,
      dakCount: counts['dak_records']!,
      dakBatchCount: counts['dak_intake_batches']!,
      dakDraftCount: counts['dak_intake_drafts']!,
      dakSourceCount: counts['dak_intake_sources']!,
      dakAttachmentCount: counts['dak_attachments']!,
      gdReportCount: counts['gd_reports']!,
      gdItemCount: counts['gd_report_items']!,
      taskCount: counts['pairvi_tasks']!,
      auditEventCount: counts[AuditTrailService.tableName]!,
    );
  }
}

class _HashCountingSink implements Sink<List<int>> {
  _HashCountingSink(this._hashSink);

  final HashSink _hashSink;
  int byteLength = 0;

  @override
  void add(List<int> chunk) {
    byteLength += chunk.length;
    _hashSink.add(chunk);
  }

  @override
  void close() => _hashSink.close();
}
