import 'dart:convert';
import 'package:sqflite_sqlcipher/sqflite.dart';
import '../utils/dak_search.dart';
import '../utils/dak_identity.dart';
import '../utils/dak_quick_edit.dart';

import '../models/case_model.dart';
import '../models/dak_record.dart';
import '../services/attachment_vault_service.dart';
import '../services/audit_trail_service.dart';
import '../utils/constants.dart';
import 'database_helper.dart';
import 'gd_repository.dart';
import 'dak_intake_repository.dart';

/// All DAK writes share the register's SQLCipher connection and audit chain.
/// Files use the existing durable vault journal, never public file paths.
class DakRepository {
  DakRepository._();
  static final instance = DakRepository._();
  static const tableRecords = 'dak_records';
  static const tableAttachments = 'dak_attachments';
  static const tableSequences = 'dak_sequences';
  static const informationColumnDefinition =
      "TEXT NOT NULL DEFAULT '' CHECK(length(information_text) <= 20000)";
  static const sourceTextColumnDefinition =
      "TEXT NOT NULL DEFAULT '' CHECK(length(source_text) <= 200000)";

  static const createRecordsSql = '''
    CREATE TABLE IF NOT EXISTS dak_records (
      id INTEGER PRIMARY KEY AUTOINCREMENT,
      serial_number TEXT NOT NULL UNIQUE,
      received_date TEXT NOT NULL,
      category TEXT NOT NULL CHECK(category IN ('surrenderApplication','surrenderNotice','highCourt','mediation','suretyVerification','witnessSummons','anticipatoryBail','application1734','vehicleRelease','other')),
      status TEXT NOT NULL CHECK(status IN ('received','pending','actionCompleted','disposed')),
      fields_json TEXT NOT NULL DEFAULT '{}',
      due_date TEXT NOT NULL DEFAULT '',
      case_id INTEGER,
      notes TEXT NOT NULL DEFAULT '',
      information_text TEXT NOT NULL DEFAULT '' CHECK(length(information_text) <= 20000),
      source_text TEXT NOT NULL DEFAULT '' CHECK(length(source_text) <= 200000),
      reminder_at_utc TEXT,
      created_at_utc TEXT NOT NULL,
      updated_at_utc TEXT NOT NULL,
      FOREIGN KEY(case_id) REFERENCES cases(id) ON DELETE SET NULL
    )
  ''';
  static const createAttachmentsSql = '''
    CREATE TABLE IF NOT EXISTS dak_attachments (
      id INTEGER PRIMARY KEY AUTOINCREMENT,
      dak_id INTEGER NOT NULL,
      file_name TEXT NOT NULL,
      file_path TEXT NOT NULL UNIQUE,
      file_type TEXT NOT NULL CHECK(file_type IN ('image','pdf')),
      storage_kind TEXT NOT NULL DEFAULT 'vault' CHECK(storage_kind = 'vault'),
      vault_id TEXT NOT NULL UNIQUE,
      FOREIGN KEY(dak_id) REFERENCES dak_records(id) ON DELETE CASCADE
    )
  ''';
  static const createSequencesSql = '''
    CREATE TABLE IF NOT EXISTS dak_sequences (
      id INTEGER PRIMARY KEY CHECK(id BETWEEN 1900 AND 2100),
      next_value INTEGER NOT NULL CHECK(next_value > 0)
    )
  ''';

  static Future<void> createSchema(DatabaseExecutor db) async {
    await db.execute(createRecordsSql);
    await db.execute(createAttachmentsSql);
    await db.execute(createSequencesSql);
    await db.execute(
      'CREATE INDEX IF NOT EXISTS idx_dak_received ON dak_records(received_date, id)',
    );
    await db.execute(
      'CREATE INDEX IF NOT EXISTS idx_dak_due ON dak_records(status, due_date)',
    );
    await db.execute(
      'CREATE INDEX IF NOT EXISTS idx_dak_case ON dak_records(case_id)',
    );
    await db.execute(
      'CREATE INDEX IF NOT EXISTS idx_dak_attachment_owner ON dak_attachments(dak_id)',
    );
  }

  /// Keep optimistic versions strictly increasing even after clock rollback.
  static String nextVersion(String previous, {DateTime? clock}) {
    final now = (clock ?? DateTime.now()).toUtc();
    final last = DateTime.tryParse(previous)?.toUtc();
    return (last != null && !now.isAfter(last)
        ? last.add(const Duration(microseconds: 1)) : now).toIso8601String();
  }

  Future<int> save(
    DakRecord record, {
    List<AttachmentItem> stagedAttachments = const [],
    int? intakeDraftId,
    String? intakeDraftVersion,
  }) async {
    // Freeze caller-owned drafts before asynchronous vault checks.
    record = record.copyWith(fields: Map<String, String>.of(record.fields));
    stagedAttachments = List<AttachmentItem>.unmodifiable(stagedAttachments);
    record.validate();
    if (stagedAttachments.length > 20)
      throw ArgumentError('एक डाक में अधिकतम 20 अटैचमेंट जोड़ें।');
    final seen = <String>{};
    for (final file in stagedAttachments) {
      if (file.storageKind != 'vault' ||
          file.vaultId == null ||
          !seen.add(file.vaultId!) ||
          !await AttachmentVaultService.instance.isAvailableVaultFile(
            file.filePath,
          )) {
        throw StateError('डाक अटैचमेंट का सुरक्षित डेटा उपलब्ध नहीं है।');
      }
    }
    final db = await DatabaseHelper.instance.database;
    return db.transaction((txn) async {
      if (intakeDraftId != null) {
        final drafts = await txn.query(
          DakIntakeRepository.tableDrafts,
          where: 'id = ?',
          whereArgs: [intakeDraftId],
        );
        if (record.id != null ||
            drafts.length != 1 ||
            drafts.single['saved_dak_id'] != null ||
            drafts.single['reviewed'] != 1 ||
            drafts.single['updated_at_utc'] != intakeDraftVersion) {
          throw StateError(
            'ड्राफ्ट बदल चुका है या पहले सुरक्षित हो चुका है। सूची दोबारा खोलें।',
          );
        }
      }
      DakRecord? previous;
      if (record.id != null) {
        final rows = await txn.query(
          tableRecords,
          where: 'id = ?',
          whereArgs: [record.id],
          limit: 1,
        );
        if (rows.isEmpty) throw StateError('डाक प्रविष्टि अब उपलब्ध नहीं है।');
        previous = DakRecord.fromMap(rows.single);
        if (record.updatedAt != previous.updatedAt) {
          throw StateError(
            'इस डाक में दूसरे बदलाव हो चुके हैं; दोबारा खोलकर जाँचें।',
          );
        }
      }
      final now = nextVersion(previous?.updatedAt ?? '');
      if (stagedAttachments.isNotEmpty) {
        final attachedCount =
            Sqflite.firstIntValue(
              await txn.rawQuery(
                'SELECT COUNT(*) FROM dak_attachments WHERE dak_id = ?',
                [record.id ?? 0],
              ),
            ) ??
            0;
        if (attachedCount + stagedAttachments.length > 20) {
          throw ArgumentError('एक डाक में अधिकतम 20 अटैचमेंट जोड़ें।');
        }
      }
      if (record.caseId != null && record.caseId != previous?.caseId) {
        final cases = await txn.query(
          DatabaseHelper.tableCases,
          columns: ['id'],
          where:
              'id = ? AND archived_at_utc IS NULL AND deleted_at_utc IS NULL',
          whereArgs: [record.caseId],
          limit: 1,
        );
        if (cases.isEmpty)
          throw StateError('लिंक करने के लिए सक्रिय मुकदमा चुनें।');
      }
      var serial = previous?.serialNumber;
      if (serial == null) {
        final year = int.parse(record.receivedDate.substring(0, 4));
        final sequence = await txn.query(
          tableSequences,
          where: 'id = ?',
          whereArgs: [year],
          limit: 1,
        );
        final number = sequence.isEmpty
            ? 1
            : sequence.single['next_value'] as int;
        serial = 'DAK/$year/${number.toString().padLeft(6, '0')}';
        await txn.insert(tableSequences, {
          'id': year,
          'next_value': number + 1,
        }, conflictAlgorithm: ConflictAlgorithm.replace);
      }
      final due = record.effectiveDueDate;
      final normalized = record.copyWith(
        serialNumber: serial,
        fields: {
          for (final entry in record.fields.entries)
            entry.key: entry.value.trim(),
        },
        dueDate: due,
        createdAt: previous?.createdAt ?? now,
        updatedAt: now,
        clearReminder: !record.status.isOpen,
      );
      final row = normalized.toMap()..remove('id');
      final int id;
      if (previous == null) {
        id = await txn.insert(
          tableRecords,
          row,
          conflictAlgorithm: ConflictAlgorithm.abort,
        );
      } else {
        id = previous.id!;
        if (await txn.update(
              tableRecords,
              row,
              where: 'id = ?',
              whereArgs: [id],
            ) !=
            1) {
          throw StateError('डाक प्रविष्टि सुरक्षित नहीं हुई।');
        }
      }
      for (final file in stagedAttachments) {
        final caseOwner = await txn.query(
          DatabaseHelper.tableAttachments,
          columns: ['id'],
          where: 'vault_id = ?',
          whereArgs: [file.vaultId],
          limit: 1,
        );
        if (caseOwner.isNotEmpty)
          throw StateError('यह अटैचमेंट पहले से मुकदमे से जुड़ा है।');
        await txn.insert(tableAttachments, {
          'dak_id': id,
          'file_name': file.fileName,
          'file_path': file.filePath,
          'file_type': file.fileType,
          'storage_kind': 'vault',
          'vault_id': file.vaultId,
        }, conflictAlgorithm: ConflictAlgorithm.abort);
        await DatabaseHelper.instance.commitStagedAttachmentJournal(
          txn,
          vaultId: file.vaultId!,
          filePath: file.filePath,
          fileName: file.fileName,
          fileType: file.fileType,
          caseId: 0,
        );
      }
      await AuditTrailService.append(
        txn,
        eventType: previous == null ? 'dak.created' : 'dak.updated',
        entityType: 'dak',
        entityId: '$id',
        details: {
          'category': record.category.name,
          'status': record.status.name,
          'attachment_count': stagedAttachments.length,
          if (record.caseId != previous?.caseId) 'case_link_changed': true,
        },
      );
      if (intakeDraftId != null) {
        final changed = await txn.rawUpdate(DakIntakeRepository.markSavedSql, [
          id,
          nextVersion(intakeDraftVersion ?? ''),
          intakeDraftId,
          intakeDraftVersion,
        ]);
        if (changed != 1)
          throw StateError(
            'ड्राफ्ट का Save परिणाम सुरक्षित नहीं हुआ। फिर प्रयास करें।',
          );
      }
      return id;
    });
  }

  /// A single safe, non-identity field. Optimistic version and old value are
  /// checked inside the audit transaction; an undo cannot overwrite newer work.
  Future<DakRecord> updateNote({
    required DakRecord expected,
    required String note,
    bool undo = false,
  }) => updateQuickField(expected: expected, key: 'notes', value: note, undo: undo);

  Future<DakRecord> updateQuickField({
    required DakRecord expected,
    required String key,
    required String value,
    bool undo = false,
  }) async {
    final previous = DakQuickEdit.value(expected, key);
    final id = expected.id;
    if (id == null || expected.updatedAt.isEmpty) {
      throw StateError('डाक फिर खोलकर जाँचें।');
    }
    final db = await DatabaseHelper.instance.database;
    return db.transaction((txn) async {
      final rows = await txn.query(tableRecords,
        where: 'id = ?', whereArgs: [id], limit: 1);
      if (rows.length != 1) throw StateError('डाक अब उपलब्ध नहीं है।');
      final current = DakRecord.fromMap(rows.single);
      if (current.updatedAt != expected.updatedAt || DakQuickEdit.value(current, key) != previous) {
        throw StateError('डाक में नया बदलाव हो चुका है। पुराना मान वापस नहीं किया गया।');
      }
      if (previous == value) return current;
      final version = nextVersion(current.updatedAt);
      final next = DakQuickEdit.apply(current, key, value, version);
      final changed = await txn.update(tableRecords,
        {key: DakQuickEdit.value(next, key), 'updated_at_utc': version},
        where: 'id = ? AND updated_at_utc = ? AND $key = ?',
        whereArgs: [id, current.updatedAt, previous]);
      if (changed != 1) throw StateError('डाक बदल गई। फिर से खोलें।');
      await AuditTrailService.append(txn,
        eventType: 'dak.updated', entityType: 'dak', entityId: '$id',
        details: {'category': current.category.name, 'status': current.status.name,
          'field': key, 'source': undo ? 'quick_undo' : 'quick_edit'});
      return next;
    });
  }

  /// Existing court spellings only. Never creates a new case or field.
  Future<List<String>> courtSuggestions() async {
    final db = await DatabaseHelper.instance.database;
    final rows = await db.rawQuery("""
      SELECT DISTINCT TRIM(court_name) AS name FROM cases
      WHERE archived_at_utc IS NULL AND deleted_at_utc IS NULL
        AND TRIM(court_name) <> ''
      ORDER BY name LIMIT 200
    """);
    return rows.map((row) => row['name'] as String).toList();
  }

  Future<List<String>> priorRoleSuggestions(DakRecord record, String key) async {
    if (record.caseId == null) return const [];
    final records = await list(category: record.category, caseId: record.caseId, limit: 100);
    return DakIdentity.priorRoleValues(record, key, records);
  }

  Future<DakRecord?> get(int id) async {
    final db = await DatabaseHelper.instance.database;
    final rows = await db.query(
      tableRecords,
      where: 'id = ?',
      whereArgs: [id],
      limit: 1,
    );
    return rows.isEmpty ? null : DakRecord.fromMap(rows.single);
  }

  Future<List<DakRecord>> list({
    String query = '',
    DakCategory? category,
    bool musannaOnly = false,
    String? warrantGroup,
    DakStatus? status,
    bool openOnly = false,
    bool? gdEntered,
    bool newestFirst = true,
    String? receivedFrom,
    String? receivedTo,
    String? dueDate,
    int? caseId,
    int limit = 100,
    int offset = 0,
  }) async {
    final where = <String>[];
    final args = <Object?>[];
    void add(String clause, Object? value) {
      where.add(clause);
      args.add(value);
    }

    final variants = DakSearch.variants(query);
    const searchable = "serial_number || ' ' || fields_json || ' ' || information_text || ' ' || notes";
    final normalizedSql = DakSearch.sqlNormalize(searchable);
    if (variants.isNotEmpty) {
      where.add('(${List.filled(variants.length, 'instr($normalizedSql, ?) > 0').join(' OR ')})');
      args.addAll(variants);
    }
    if (gdEntered != null) {
      where.add(gdEntered ? enteredGdExists : 'NOT ($enteredGdExists)');
    }
    if (category != null) add('category = ?', category.name);
    if (warrantGroup != null) {
      if (!const {'NBW', 'BW'}.contains(warrantGroup)) throw ArgumentError('Unknown warrant group');
      add('category = ?', DakCategory.other.name);
    }
    if (musannaOnly) {
      where.add("category IN ('surrenderApplication','surrenderNotice','anticipatoryBail','application1734','vehicleRelease','other')");
    }
    if (openOnly) where.add("status IN ('received','pending')");
    if (status != null) add('status = ?', status.name);
    if (receivedFrom != null) add('received_date >= ?', receivedFrom);
    if (receivedTo != null) add('received_date <= ?', receivedTo);
    if (dueDate != null) add('due_date = ?', dueDate);
    if (caseId != null) add('case_id = ?', caseId);
    final db = await DatabaseHelper.instance.database;
    final direction = newestFirst ? 'DESC' : 'ASC';
    final matchOrder = variants.length > 1
        ? 'CASE WHEN instr($normalizedSql, ?) > 0 THEN 0 ELSE 1 END, ' : '';
    final pageLimit = limit.clamp(1, 500).toInt();
    final start = offset < 0 ? 0 : offset;
    Future<List<Map<String, Object?>>> readPage(DatabaseExecutor executor, int skip, int count) => executor.query(
      tableRecords,
      where: where.isEmpty ? null : where.join(' AND '),
      whereArgs: [...args, if (variants.length > 1) variants.first],
      orderBy: '${matchOrder}received_date $direction, id $direction',
      limit: count,
      offset: skip,
    );
    if (!musannaOnly && warrantGroup == null) {
      final rows = await readPage(db, start, pageLimit);
      return rows.map(DakRecord.fromMap).toList();
    }
    // Match legacy Other subjects with exactly the display grouping rule,
    // before offset and limit. No SQL schema change or JSON1 dependency.
    return db.transaction((txn) async {
      final result = <DakRecord>[];
      var scanned = 0;
      var matched = 0;
      const batchSize = 200;
      while (result.length < pageLimit) {
        final rows = await readPage(txn, scanned, batchSize);
        for (final row in rows) {
          final record = DakRecord.fromMap(row);
          if (record.mainCategoryLabel != (warrantGroup ?? 'मुसन्ना')) continue;
          if (matched++ < start) continue;
          result.add(record);
          if (result.length == pageLimit) break;
        }
        if (rows.length < batchSize) break;
        scanned += rows.length;
      }
      return result;
    });
  }

  Future<List<DakRecord>> dueInMonth(int year, int month) async {
    final start = AppConstants.toYmd(DateTime(year, month));
    final end = AppConstants.toYmd(DateTime(year, month + 1));
    final db = await DatabaseHelper.instance.database;
    final rows = await db.query(
      tableRecords,
      where:
          "due_date >= ? AND due_date < ? AND status IN ('received','pending')",
      whereArgs: [start, end],
      orderBy: 'due_date ASC, id ASC',
    );
    return rows.map(DakRecord.fromMap).toList();
  }

  Future<List<DakRecord>> pendingReminders() async {
    final db = await DatabaseHelper.instance.database;
    final rows = await db.query(
      tableRecords,
      where: "status IN ('received','pending') AND reminder_at_utc IS NOT NULL",
      orderBy: 'reminder_at_utc ASC, id ASC',
    );
    return rows.map(DakRecord.fromMap).toList();
  }

  /// Only finalized, non-void GD reports count; EXISTS prevents duplicates.
  static const enteredGdExists = """
    EXISTS (SELECT 1 FROM gd_report_items i
      JOIN gd_reports r ON r.id = i.report_id
      WHERE r.status = 'entered'
        AND i.dak_id = dak_records.id
        AND i.source_dak_id = dak_records.id
        AND i.source_serial = dak_records.serial_number)
  """;

  static const reconciliationSql = """
    SELECT COUNT(*) AS total,
      SUM(CASE WHEN $enteredGdExists THEN 1 ELSE 0 END) AS entered
      FROM dak_records WHERE received_date = ?
  """;

  Future<({int total, int entered, int reviewPending})> reconciliation(String day) async {
    if (!DakRecord.validDate(day)) throw ArgumentError('Invalid receipt date');
    final db = await DatabaseHelper.instance.database;
    return db.transaction((txn) async {
      final rows = await txn.rawQuery(reconciliationSql, [day]);
      var pending = 0;
      var offset = 0;
      const limit = 200;
      while (true) {
        final drafts = await txn.query(
          DakIntakeRepository.tableDrafts, columns: ['record_json'],
          where: 'saved_dak_id IS NULL AND reviewed = 0',
          orderBy: 'id ASC', limit: limit, offset: offset,
        );
        for (final draft in drafts) {
          final data = jsonDecode(draft['record_json'] as String);
          if (data is Map && data['received_date'] == day) pending++;
        }
        if (drafts.length < limit) break;
        offset += drafts.length;
      }
      return (
        total: (rows.single['total'] as num?)?.toInt() ?? 0,
        entered: (rows.single['entered'] as num?)?.toInt() ?? 0,
        reviewPending: pending,
      );
    });
  }

  // Named separately from reconciliationSql: dashboard counts and GD
  // reconciliation have different bind parameters and result contracts.
  static const summarySql = '''
      SELECT COUNT(*) AS total,
      SUM(CASE WHEN received_date = ? THEN 1 ELSE 0 END) AS received_today,
      SUM(CASE WHEN status IN ('received','pending') THEN 1 ELSE 0 END) AS pending,
      SUM(CASE WHEN due_date = ? AND status IN ('received','pending') THEN 1 ELSE 0 END) AS due_today,
      SUM(CASE WHEN status = 'disposed' THEN 1 ELSE 0 END) AS disposed
      FROM dak_records
    ''';

  Future<DakSummary> summary({String? today}) async {
    final day = today ?? AppConstants.todayYmd();
    final db = await DatabaseHelper.instance.database;
    final rows = await db.rawQuery(summarySql, [day, day]);
    int value(String key) => (rows.single[key] as num?)?.toInt() ?? 0;
    return DakSummary(
      total: value('total'),
      receivedToday: value('received_today'),
      pending: value('pending'),
      dueToday: value('due_today'),
      disposed: value('disposed'),
    );
  }

  /// Advisory only: repeated correspondence on one case can be legitimate.
  Future<List<DakRecord>> findDuplicates(DakRecord record) async {
    final db = await DatabaseHelper.instance.database;
    final rows = await db.query(
      tableRecords,
      where: 'category = ? AND received_date = ? AND id != ?',
      whereArgs: [record.category.name, record.receivedDate, record.id ?? 0],
    );
    return rows.map(DakRecord.fromMap)
      .where((candidate) => DakIdentity.possibleDuplicate(record, candidate)).toList();
  }

  Future<List<DakAttachment>> attachments(int id) async {
    final db = await DatabaseHelper.instance.database;
    return (await db.query(
      tableAttachments,
      where: 'dak_id = ?',
      whereArgs: [id],
      orderBy: 'id ASC',
    )).map(DakAttachment.fromMap).toList();
  }

  Future<void> renameAttachment(int id, String name) async {
    final clean = name.trim();
    if (clean.isEmpty ||
        clean.length > 255 ||
        clean.contains('/') ||
        clean.contains(r'\')) {
      throw ArgumentError('अटैचमेंट का नाम अमान्य है।');
    }
    final db = await DatabaseHelper.instance.database;
    await db.transaction((txn) async {
      final rows = await txn.query(
        tableAttachments,
        columns: ['dak_id'],
        where: 'id = ?',
        whereArgs: [id],
        limit: 1,
      );
      if (rows.isEmpty) throw StateError('अटैचमेंट उपलब्ध नहीं है।');
      await txn.update(
        tableAttachments,
        {'file_name': clean},
        where: 'id = ?',
        whereArgs: [id],
      );
      await AuditTrailService.append(
        txn,
        eventType: 'dak.attachment_renamed',
        entityType: 'dak',
        entityId: '${rows.single['dak_id']}',
        details: {'attachment_id': id},
      );
    });
  }

  Future<void> _queueFiles(
    DatabaseExecutor txn,
    List<Map<String, Object?>> files,
  ) async {
    for (final file in files) {
      await txn.insert(DatabaseHelper.tableAttachmentFileJournal, {
        'file_path': file['file_path'],
        'storage_kind': 'vault',
        'created_at': DateTime.now().toUtc().toIso8601String(),
      });
    }
  }

  Future<void> deleteAttachment(int id) async {
    final db = await DatabaseHelper.instance.database;
    await db.transaction((txn) async {
      final rows = await txn.query(
        tableAttachments,
        where: 'id = ?',
        whereArgs: [id],
        limit: 1,
      );
      if (rows.isEmpty) return;
      await _queueFiles(txn, rows);
      await txn.delete(tableAttachments, where: 'id = ?', whereArgs: [id]);
      await AuditTrailService.append(
        txn,
        eventType: 'dak.attachment_deleted',
        entityType: 'dak',
        entityId: '${rows.single['dak_id']}',
        details: {'attachment_id': id},
      );
    });
    await DatabaseHelper.instance.processPendingAttachmentFileDeletions();
  }

  Future<void> deleteRecord(int id) async {
    final db = await DatabaseHelper.instance.database;
    await db.transaction((txn) async {
      if ((await txn.query(
        tableRecords,
        columns: ['id'],
        where: 'id = ?',
        whereArgs: [id],
        limit: 1,
      )).isEmpty)
        return;
      final files = await txn.query(
        tableAttachments,
        where: 'dak_id = ?',
        whereArgs: [id],
      );
      await _queueFiles(txn, files);
      await txn.delete(tableAttachments, where: 'dak_id = ?', whereArgs: [id]);
      // The register inherits foreign_keys=OFF. Detach the live reference
      // explicitly while keeping every report's original identity and text.
      final reports = await txn.rawQuery(
        'SELECT DISTINCT report_id FROM gd_report_items WHERE dak_id = ?',
        [id],
      );
      await txn.update(
        GdRepository.tableItems,
        {'dak_id': null},
        where: 'dak_id = ?',
        whereArgs: [id],
      );
      for (final report in reports) {
        await AuditTrailService.append(
          txn,
          eventType: 'gd.source_unlinked',
          entityType: 'gd_report',
          entityId: '${report['report_id']}',
          details: {'source_dak_id': id},
        );
      }
      await txn.delete(tableRecords, where: 'id = ?', whereArgs: [id]);
      await AuditTrailService.append(
        txn,
        eventType: 'dak.deleted',
        entityType: 'dak',
        entityId: '$id',
        details: {'attachment_count': files.length},
      );
    });
    await DatabaseHelper.instance.processPendingAttachmentFileDeletions();
  }

  Future<List<Map<String, Object?>>> audit(int id) async {
    final db = await DatabaseHelper.instance.database;
    return db.query(
      AuditTrailService.tableName,
      where: "entity_type = 'dak' AND entity_id = ?",
      whereArgs: ['$id'],
      orderBy: 'id DESC',
      limit: 200,
    );
  }
}
