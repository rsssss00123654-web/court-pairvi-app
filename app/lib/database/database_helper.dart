import 'dart:convert';
import 'dart:io';
import 'package:path/path.dart';
import 'package:path_provider/path_provider.dart';
import 'package:sqflite_sqlcipher/sqflite.dart';
import '../utils/secure_settings.dart';
import '../models/case_model.dart';
import '../models/case_checklist_item.dart';
import '../models/case_draft.dart';
import '../models/pairvi_task.dart';
import '../utils/constants.dart';
import '../utils/case_identity.dart';
import '../utils/attachment_storage.dart';
import '../services/document_vault_storage.dart';
import '../services/attachment_vault_service.dart';
import '../services/audit_trail_service.dart';

class DashboardSummary {
  final int totalCount;
  final int todayCount;
  final int next7DaysCount;
  final int overdueCount;
  final int unknownStatusCount;
  final int unknownDateCount;
  final List<CaseModel> todayCases;
  final List<CaseModel> upcomingCases;

  const DashboardSummary({
    required this.totalCount, required this.todayCount,
    required this.next7DaysCount, required this.overdueCount,
    required this.unknownStatusCount, required this.unknownDateCount,
    required this.todayCases, required this.upcomingCases,
  });
}

class StatItem {
  final String label;
  final int count;
  const StatItem({required this.label, required this.count});
}

class DatabaseHelper {
  DatabaseHelper._privateConstructor();
  static final DatabaseHelper instance = DatabaseHelper._privateConstructor();

  static Database? _database;
  static Future<Database>? _databaseOpening;
  static const String _dbName = 'court_pairvi_register_v2.db';
  static const int _dbVersion = 14;
  static const String tableCases = 'cases';
  static const String tableHistory = 'hearing_history';
  static const String tableWitnesses = 'witnesses';
  static const String tableAccused = 'accused';
  static const String tableAttachments = 'case_attachments';
  static const String tableAttachmentFileJournal = 'attachment_file_journal';
  static const String tableAttachmentWriteJournal = 'attachment_write_journal';
  static const String tablePairviTasks = 'pairvi_tasks';
  static const String tableCaseChecklistItems = 'case_checklist_items';
  static const String tableCaseDrafts = 'case_drafts';
  static const String tableRelatedCases = 'case_related_cases';

  Future<Database> get database async {
    if (_database != null) return _database!;
    final opening = _databaseOpening ??= _openAndInitialize();
    try {
      final opened = await opening;
      _database = opened;
      return opened;
    } catch (_) {
      if (identical(_databaseOpening, opening)) _databaseOpening = null;
      rethrow;
    }
  }

  Future<Database> _openAndInitialize() async {
    final opened = await _initDatabase();
    try {
      await AuditTrailService.initialize(opened);
      return opened;
    } catch (_) {
      await opened.close();
      rethrow;
    }
  }

  Future<void> recordAuditEvent({
    required String eventType,
    required String entityType,
    String? entityId,
    Map<String, Object?> details = const {},
  }) async {
    final db = await database;
    await db.transaction((txn) => AuditTrailService.append(
      txn, eventType: eventType, entityType: entityType,
      entityId: entityId, details: details,
    ));
  }

  Future<bool> verifyAuditTrail() async {
    final db = await database;
    return AuditTrailService.verifyDatabase(db);
  }

  Future<List<Map<String, Object?>>> getAuditEvents({int limit = 100}) async {
    final db = await database;
    final safeLimit = limit.clamp(1, 1000).toInt();
    return db.query(AuditTrailService.tableName, orderBy: 'id DESC', limit: safeLimit);
  }

  /// Returns only audit entries that can be reliably linked to this case.
  /// The query deliberately selects no case/witness/document content beyond
  /// the signed event envelope; the UI maps event types to allow-listed labels.
  Future<List<Map<String, Object?>>> getCaseAuditEvents(
    int caseId, {
    int limit = 100,
  }) async {
    final db = await database;
    final safeLimit = limit.clamp(1, 200).toInt();
    final caseIdText = caseId.toString();
    final caseDetails = '{"case_id":$caseId}';
    return db.query(
      AuditTrailService.tableName,
      where: "(entity_type = 'case' AND entity_id = ? "
          "AND event_type IN ('case.created', 'case.updated', 'case.imported', "
          "'case_checklist.initialized', 'case_checklist.item_added', "
          "'case_checklist.item_updated', 'case_checklist.item_deleted', 'case.transferred', 'case.reopened', 'case.archived', 'case.unarchived', 'case.deleted', 'case.restored', 'case.purged', 'case.related_linked', 'case.related_unlinked')) "
          "OR (entity_type = 'accused_group' AND entity_id = ? "
          "AND event_type = 'accused.replaced') "
          "OR (entity_type = 'witness_group' AND entity_id = ? "
          "AND event_type = 'witnesses.replaced') "
          "OR (details_json = ? AND event_type IN ('witness.created', 'attachment.created'))",
      whereArgs: [caseIdText, caseIdText, caseIdText, caseDetails],
      orderBy: 'id DESC',
      limit: safeLimit,
    );
  }

  Future<Database> _openEncrypted(String path, String password) => openDatabase(
    path,
    password: password,
    version: _dbVersion,
    onCreate: _onCreate,
    onUpgrade: _onUpgrade,
    onConfigure: (db) async {
      await db.rawQuery('PRAGMA journal_mode=DELETE');
    },
  );

  /// Opens the legacy plaintext database without version callbacks or onOpen
  /// hooks. It must remain strictly read-only until the encrypted copy passes
  /// row-count and integrity checks.
  Future<Database> _openLegacyReadOnly(String path) => openDatabase(
    path,
    readOnly: true,
    singleInstance: false,
  );

  Future<bool> _tableExists(DatabaseExecutor db, String table) async {
    final rows = await db.rawQuery(
      "SELECT 1 FROM sqlite_master WHERE type = 'table' AND name = ?",
      [table],
    );
    return rows.isNotEmpty;
  }

  Future<void> _copyLegacyTables(Database source, Database destination) async {
    const tables = [
      tableCases,
      tableHistory,
      tableWitnesses,
      tableAccused,
      tableAttachments,
    ];

    if (!await _tableExists(source, tableCases)) {
      throw StateError('पुराने रजिस्टर में cases तालिका नहीं मिली; मूल डेटा सुरक्षित रखा गया।');
    }

    await destination.transaction((txn) async {
      for (final table in tables) {
        // Older schema versions may not have every related table. The fresh
        // encrypted database already contains these tables, so absent optional
        // tables correctly remain empty.
        if (!await _tableExists(source, table)) continue;

        final rows = await source.query(table);
        for (final row in rows) {
          await txn.insert(
            table,
            Map<String, Object?>.from(row),
            conflictAlgorithm: ConflictAlgorithm.abort,
          );
        }

        final copied = Sqflite.firstIntValue(
          await txn.rawQuery('SELECT COUNT(*) FROM $table'),
        ) ?? 0;
        if (copied != rows.length) {
          throw StateError('डेटाबेस माइग्रेशन में $table रिकॉर्ड की संख्या मेल नहीं खाती।');
        }
      }
    });
  }

  Future<void> _verifyEncryptedDatabase(String path, String password) async {
    final checked = await _openEncrypted(path, password);
    try {
      final result = await checked.rawQuery('PRAGMA integrity_check');
      if (result.length != 1 ||
          result.first.values.first.toString().toLowerCase() != 'ok') {
        throw StateError('एन्क्रिप्टेड डेटाबेस की integrity जाँच असफल हुई।');
      }
      final cases = await checked.rawQuery('SELECT COUNT(*) AS count FROM $tableCases');
      if (Sqflite.firstIntValue(cases) == null) {
        throw StateError('एन्क्रिप्टेड डेटाबेस में केस रिकॉर्ड सत्यापित नहीं हुए।');
      }
    } finally {
      await checked.close();
    }
  }

  Future<Database> _initDatabase() async {
    final dbPath = await getDatabasesPath();
    final legacyPath = join(dbPath, _dbName);
    final encryptedPath = join(dbPath, 'court_pairvi_encrypted.db');
    final stagingPath = '$encryptedPath.migrating';
    final encryptedExists = await File(encryptedPath).exists();

    if (!encryptedExists &&
        await SecureSettings.read('encrypted_database_initialized') == 'yes') {
      throw StateError(
        'एन्क्रिप्टेड डेटाबेस नहीं मिला; पुराने डेटा पर स्वतः वापस नहीं जाएंगे। सुरक्षित बैकअप से पुनर्स्थापित करें।',
      );
    }

    final password = await SecureSettings.databaseKey(
      existing: encryptedExists,
    );

    Future<Database> openFinal() async {
      final db = await _openEncrypted(encryptedPath, password);
      try {
        await SecureSettings.write('encrypted_database_initialized', 'yes');
        return db;
      } catch (_) {
        await db.close();
        rethrow;
      }
    }

    // Never silently fall back to plaintext when an encrypted database exists.
    if (encryptedExists) return openFinal();
    if (!await File(legacyPath).exists()) return openFinal();

    // A failed previous attempt may leave only a staging file. It is safe to
    // discard that incomplete copy because the plaintext source is untouched.
    await deleteDatabase(stagingPath);

    Database? legacy;
    Database? staging;
    try {
      legacy = await _openLegacyReadOnly(legacyPath);
      staging = await _openEncrypted(stagingPath, password);
      await _copyLegacyTables(legacy, staging);
      await staging.close();
      staging = null;

      await _verifyEncryptedDatabase(stagingPath, password);

      // Same-directory rename publishes the verified encrypted file atomically.
      await File(stagingPath).rename(encryptedPath);
    } finally {
      if (staging != null) await staging.close();
      if (legacy != null) await legacy.close();
    }

    // Keep the original plaintext database untouched. It is removed only after
    // the owner has made and verified a separate portable backup.
    return openFinal();
  }


  Future<void> _onCreate(Database db, int version) async {
    await db.execute('''
      CREATE TABLE $tableCases (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        thana TEXT DEFAULT '',
        mukadma_no TEXT NOT NULL,
        crime_no TEXT NOT NULL,
        year INTEGER NOT NULL,
        sections TEXT NOT NULL,
        parties TEXT NOT NULL,
        court_name TEXT NOT NULL,
        case_stage TEXT NOT NULL,
        next_date TEXT NOT NULL,
        prosecution_officer TEXT DEFAULT '',
        file_category TEXT NOT NULL,
        summon_status TEXT DEFAULT 'Not Issued',
        custody_status TEXT DEFAULT 'ज़मानत पर',
        disposal_status TEXT DEFAULT 'लंबित',
        priority TEXT NOT NULL DEFAULT 'normal' CHECK(priority IN ('high', 'normal', 'low')),
        priority_reason TEXT DEFAULT '',
        pending_since_date TEXT DEFAULT '',
        disposal_note TEXT DEFAULT '',
        chargesheet_date TEXT DEFAULT '',
        cognizance_date TEXT DEFAULT '',
        charge_frame_date TEXT DEFAULT '',
        chief_exam TEXT DEFAULT '',
        cross_exam TEXT DEFAULT '',
        re_exam TEXT DEFAULT '',
        remaining_witnesses TEXT DEFAULT '',
        next_action TEXT DEFAULT '',
        cnr_no TEXT DEFAULT '',
        pairvi_done_date TEXT DEFAULT '',
        suchna_tag TEXT DEFAULT '',
        remarks TEXT DEFAULT '',
        archived_at_utc TEXT,
        deleted_at_utc TEXT
      )
    ''');

    await db.execute('''
      CREATE TABLE $tableHistory (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        case_id INTEGER NOT NULL,
        hearing_date TEXT NOT NULL,
        stage TEXT NOT NULL,
        order_note TEXT NOT NULL,
        next_date TEXT DEFAULT ''
      )
    ''');

    await db.execute('''
      CREATE TABLE $tableWitnesses (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        case_id INTEGER NOT NULL,
        name TEXT NOT NULL,
        role TEXT NOT NULL,
        phone TEXT DEFAULT '',
        summon_status TEXT DEFAULT 'लंबित',
        exam_status TEXT DEFAULT 'अपरीक्षित'
      )
    ''');

    await db.execute('''
      CREATE TABLE $tableAccused (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        case_id INTEGER NOT NULL,
        name TEXT NOT NULL,
        custody_status TEXT DEFAULT 'ज़मानत पर'
      )
    ''');

    await db.execute('''
      CREATE TABLE $tableAttachments (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        case_id INTEGER NOT NULL,
        file_name TEXT NOT NULL,
        file_path TEXT NOT NULL,
        file_type TEXT DEFAULT 'image',
        storage_kind TEXT NOT NULL DEFAULT 'legacy',
        vault_id TEXT DEFAULT ''
      )
    ''');
    await _createAttachmentFileJournal(db);
    await _createAttachmentWriteJournal(db);
    await _createPairviTasksTable(db);
    await _createCaseChecklistTable(db);
    await _createCaseDraftsTable(db);
    await _createRelatedCasesTable(db);
    await _createAuditTable(db);

    await db.execute('CREATE INDEX idx_cases_next_date ON $tableCases(next_date)');
    await db.execute('CREATE INDEX idx_cases_court ON $tableCases(court_name)');
    await db.execute('CREATE INDEX idx_cases_disposal ON $tableCases(disposal_status)');
    await db.execute('CREATE INDEX idx_cases_archive_delete ON $tableCases(archived_at_utc, deleted_at_utc)');
  }

  Future<void> _ensureColumn(
    DatabaseExecutor db,
    String table,
    String column,
    String definition,
  ) async {
    final columns = await db.rawQuery('PRAGMA table_info($table)');
    if (!columns.any((row) => row['name'] == column)) {
      await db.execute('ALTER TABLE $table ADD COLUMN $column $definition');
    }
  }

  Future<void> _createMissingRelatedTables(DatabaseExecutor db) async {
    await db.execute('''
      CREATE TABLE IF NOT EXISTS $tableHistory (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        case_id INTEGER NOT NULL,
        hearing_date TEXT NOT NULL DEFAULT '',
        stage TEXT NOT NULL DEFAULT '',
        order_note TEXT NOT NULL DEFAULT '',
        next_date TEXT DEFAULT ''
      )
    ''');
    await db.execute('''
      CREATE TABLE IF NOT EXISTS $tableWitnesses (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        case_id INTEGER NOT NULL,
        name TEXT NOT NULL DEFAULT '',
        role TEXT NOT NULL DEFAULT '',
        phone TEXT DEFAULT '',
        summon_status TEXT DEFAULT 'लंबित',
        exam_status TEXT DEFAULT 'अपरीक्षित'
      )
    ''');
    await db.execute('''
      CREATE TABLE IF NOT EXISTS $tableAccused (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        case_id INTEGER NOT NULL,
        name TEXT NOT NULL DEFAULT '',
        custody_status TEXT DEFAULT 'ज़मानत पर'
      )
    ''');
    await db.execute('''
      CREATE TABLE IF NOT EXISTS $tableAttachments (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        case_id INTEGER NOT NULL,
        file_name TEXT NOT NULL DEFAULT '',
        file_path TEXT NOT NULL DEFAULT '',
        file_type TEXT DEFAULT 'image',
        storage_kind TEXT NOT NULL DEFAULT 'legacy',
        vault_id TEXT DEFAULT ''
      )
    ''');
    await _createAttachmentFileJournal(db);
  }

  Future<void> _createAttachmentFileJournal(DatabaseExecutor db) async {
    await db.execute('''
      CREATE TABLE IF NOT EXISTS $tableAttachmentFileJournal (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        file_path TEXT NOT NULL,
        storage_kind TEXT NOT NULL DEFAULT 'legacy',
        created_at TEXT NOT NULL
      )
    ''');
  }

  /// Durable intent for encrypted-file writes spanning the filesystem and DB.
  /// The opaque vault ID is the idempotency key; filenames are held only in
  /// the encrypted SQLCipher database and are never included in error logs.
  Future<void> _createAttachmentWriteJournal(DatabaseExecutor db) async {
    await db.execute('''
      CREATE TABLE IF NOT EXISTS $tableAttachmentWriteJournal (
        vault_id TEXT PRIMARY KEY,
        case_id INTEGER,
        file_name TEXT NOT NULL,
        file_type TEXT NOT NULL,
        staging_path TEXT NOT NULL,
        file_path TEXT NOT NULL,
        status TEXT NOT NULL CHECK(status IN ('pending', 'ready', 'discard_pending')),
        created_at_utc TEXT NOT NULL
      )
    ''');
    await db.execute(
      'CREATE INDEX IF NOT EXISTS idx_attachment_write_case_status '
      'ON $tableAttachmentWriteJournal(case_id, status)',
    );
  }

  Future<void> _createAuditTable(DatabaseExecutor db) async {
    await db.execute('''
      CREATE TABLE IF NOT EXISTS audit_events (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        occurred_at_utc TEXT NOT NULL,
        event_type TEXT NOT NULL,
        entity_type TEXT NOT NULL,
        entity_id TEXT,
        details_json TEXT NOT NULL,
        previous_digest TEXT NOT NULL,
        digest TEXT NOT NULL
      )
    ''');
    await db.execute('''
      CREATE TRIGGER IF NOT EXISTS audit_events_no_update
      BEFORE UPDATE ON audit_events
      BEGIN SELECT RAISE(ABORT, 'audit_events is append-only'); END
    ''');
    await db.execute('''
      CREATE TRIGGER IF NOT EXISTS audit_events_no_delete
      BEFORE DELETE ON audit_events
      BEGIN SELECT RAISE(ABORT, 'audit_events is append-only'); END
    ''');
  }

  Future<void> _createPairviTasksTable(DatabaseExecutor db) async {
    await db.execute('''
      CREATE TABLE IF NOT EXISTS $tablePairviTasks (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        title TEXT NOT NULL,
        priority TEXT NOT NULL DEFAULT 'normal'
          CHECK(priority IN ('high', 'normal', 'low')),
        due_date TEXT NOT NULL,
        is_done INTEGER NOT NULL DEFAULT 0 CHECK(is_done IN (0, 1)),
        reminder_at_utc TEXT,
        created_at_utc TEXT NOT NULL,
        updated_at_utc TEXT NOT NULL
      )
    ''');
    await db.execute(
      'CREATE INDEX IF NOT EXISTS idx_pairvi_tasks_status_due '
      'ON $tablePairviTasks(is_done, due_date)',
    );
  }

  Future<void> _createCaseChecklistTable(DatabaseExecutor db) async {
    await db.execute('''
      CREATE TABLE IF NOT EXISTS $tableCaseChecklistItems (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        case_id INTEGER NOT NULL,
        title TEXT NOT NULL CHECK(length(trim(title)) BETWEEN 1 AND 120),
        is_done INTEGER NOT NULL DEFAULT 0 CHECK(is_done IN (0, 1)),
        sort_order INTEGER NOT NULL DEFAULT 0 CHECK(sort_order >= 0),
        created_at_utc TEXT NOT NULL,
        updated_at_utc TEXT NOT NULL
      )
    ''');
    await db.execute(
      'CREATE INDEX IF NOT EXISTS idx_case_checklist_case_order '
      'ON $tableCaseChecklistItems(case_id, sort_order, id)',
    );
  }

  Future<void> _createCaseDraftsTable(DatabaseExecutor db) async {
    await db.execute('''
      CREATE TABLE IF NOT EXISTS $tableCaseDrafts (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        title TEXT NOT NULL CHECK(length(trim(title)) BETWEEN 1 AND 120),
        payload_json TEXT NOT NULL CHECK(length(payload_json) BETWEEN 2 AND 131072),
        created_at_utc TEXT NOT NULL,
        updated_at_utc TEXT NOT NULL
      )
    ''');
    await db.execute(
      'CREATE INDEX IF NOT EXISTS idx_case_drafts_updated '
      'ON $tableCaseDrafts(updated_at_utc DESC, id DESC)',
    );
  }

  Future<void> _createRelatedCasesTable(DatabaseExecutor db) async {
    await db.execute('''
      CREATE TABLE IF NOT EXISTS $tableRelatedCases (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        case_id INTEGER NOT NULL,
        related_case_id INTEGER NOT NULL,
        created_at_utc TEXT NOT NULL,
        CHECK(case_id > 0 AND related_case_id > 0 AND case_id < related_case_id),
        UNIQUE(case_id, related_case_id)
      )
    ''');
    await db.execute(
      'CREATE INDEX IF NOT EXISTS idx_case_related_cases_right '
      'ON $tableRelatedCases(related_case_id, case_id)',
    );
  }

  Future<void> _onUpgrade(Database db, int oldVersion, int newVersion) async {
    // SQLite runs onUpgrade in a transaction. Do not swallow migration errors:
    // a failed migration must abort so the database version is not advanced.
    await _createMissingRelatedTables(db);
    await _createAuditTable(db);
    await _createPairviTasksTable(db);
    await _createCaseChecklistTable(db);
    await _createCaseDraftsTable(db);
    await _createRelatedCasesTable(db);

    const caseColumns = <String, String>{
      'thana': "TEXT DEFAULT ''",
      'prosecution_officer': "TEXT DEFAULT ''",
      'summon_status': "TEXT DEFAULT 'Not Issued'",
      'custody_status': "TEXT DEFAULT 'ज़मानत पर'",
      'disposal_status': "TEXT DEFAULT 'लंबित'",
      'priority': "TEXT NOT NULL DEFAULT 'normal' CHECK(priority IN ('high', 'normal', 'low'))",
      'priority_reason': "TEXT DEFAULT ''",
      'pending_since_date': "TEXT DEFAULT ''",
      'disposal_note': "TEXT DEFAULT ''",
      'chargesheet_date': "TEXT DEFAULT ''",
      'cognizance_date': "TEXT DEFAULT ''",
      'charge_frame_date': "TEXT DEFAULT ''",
      'chief_exam': "TEXT DEFAULT ''",
      'cross_exam': "TEXT DEFAULT ''",
      're_exam': "TEXT DEFAULT ''",
      'remaining_witnesses': "TEXT DEFAULT ''",
      'next_action': "TEXT DEFAULT ''",
      'cnr_no': "TEXT DEFAULT ''",
      'pairvi_done_date': "TEXT DEFAULT ''",
      'suchna_tag': "TEXT DEFAULT ''",
      'remarks': "TEXT DEFAULT ''",
      'archived_at_utc': 'TEXT',
      'deleted_at_utc': 'TEXT',
    };
    for (final entry in caseColumns.entries) {
      await _ensureColumn(db, tableCases, entry.key, entry.value);
    }
    await _ensureColumn(
      db, tableWitnesses, 'exam_status', "TEXT DEFAULT 'अपरीक्षित'",
    );
    await _ensureColumn(
      db, tableHistory, 'next_date', "TEXT DEFAULT ''",
    );
    await _ensureColumn(
      db, tableAttachments, 'file_type', "TEXT DEFAULT 'image'",
    );
    await _ensureColumn(
      db, tableAttachments, 'storage_kind', "TEXT NOT NULL DEFAULT 'legacy'",
    );
    await _ensureColumn(
      db, tableAttachments, 'vault_id', "TEXT DEFAULT ''",
    );
    await _createAttachmentFileJournal(db);
    await _createAttachmentWriteJournal(db);
    await _ensureColumn(
      db, tableAccused, 'custody_status', "TEXT DEFAULT 'ज़मानत पर'",
    );

    await db.execute(
      'CREATE INDEX IF NOT EXISTS idx_cases_next_date ON $tableCases(next_date)',
    );
    await db.execute(
      'CREATE INDEX IF NOT EXISTS idx_cases_court ON $tableCases(court_name)',
    );
    await db.execute(
      'CREATE INDEX IF NOT EXISTS idx_cases_disposal ON $tableCases(disposal_status)',
    );
    await db.execute(
      'CREATE INDEX IF NOT EXISTS idx_cases_archive_delete ON $tableCases(archived_at_utc, deleted_at_utc)',
    );
  }

  /// Returns all existing records that share this case's stable identity.
  ///
  /// A matching CNR is decisive. When CNR is unavailable on either record,
  /// the complete composite identity is required; a shared FIR alone is
  /// never sufficient.
  Future<List<CaseModel>> _findDuplicateCases(
    DatabaseExecutor db,
    CaseModel item,
  ) async {
    final candidate = item.toMap();
    final cnr = CaseIdentity.normalize(candidate['cnr_no']);
    final thana = CaseIdentity.normalize(candidate['thana']);
    final crimeNo = CaseIdentity.normalize(candidate['crime_no']);
    final predicates = <String>[];
    final args = <Object?>[item.id ?? -1];

    if (cnr.isNotEmpty) {
      predicates.add(
        "lower(replace(replace(replace(replace(trim(cnr_no), ' ', ''), char(9), ''), char(10), ''), char(13), '')) = ?",
      );
      args.add(cnr);
    }
    if (candidate['year'] != null && thana.isNotEmpty && crimeNo.isNotEmpty) {
      predicates.add(
        "(year = ? AND lower(replace(replace(replace(replace(trim(thana), ' ', ''), char(9), ''), char(10), ''), char(13), '')) = ? AND lower(replace(replace(replace(replace(trim(crime_no), ' ', ''), char(9), ''), char(10), ''), char(13), '')) = ?)",
      );
      args.addAll([candidate['year'], thana, crimeNo]);
    }
    if (predicates.isEmpty) return const <CaseModel>[];

    final rows = await db.query(
      tableCases,
      columns: ['id', 'cnr_no', 'year', 'court_name', 'mukadma_no', 'thana', 'crime_no'],
      where: "id != ? AND deleted_at_utc IS NULL AND (${predicates.join(' OR ')})",
      whereArgs: args,
    );
    return rows
        .where((row) => CaseIdentity.matches(candidate, row))
        .map((row) => CaseModel.fromMap(Map<String, dynamic>.from(row)))
        .toList(growable: false);
  }

  /// Preflight lookup used by the case form to explain why a save is blocked.
  Future<List<CaseModel>> findDuplicateCases(CaseModel item) async {
    final db = await database;
    return _findDuplicateCases(db, item);
  }

  /// Enforces duplicate identity inside the same transaction as every write.
  Future<void> _rejectDuplicate(DatabaseExecutor db, CaseModel item) async {
    if ((await _findDuplicateCases(db, item)).isNotEmpty) {
      throw StateError('समान CNR / मुकदमा पहचान वाला रिकॉर्ड पहले से मौजूद है।');
    }
  }

  Future<void> _ensureCaseActive(DatabaseExecutor txn, int caseId) async {
    final rows = await txn.query(tableCases, columns: ['archived_at_utc', 'deleted_at_utc'],
      where: 'id = ?', whereArgs: [caseId], limit: 1);
    if (rows.isEmpty) throw StateError('मुकदमा रिकॉर्ड नहीं मिला।');
    if (rows.first['archived_at_utc'] != null || rows.first['deleted_at_utc'] != null) {
      throw StateError('आर्काइव या रीसायकल बिन के मुकदमे में बदलाव नहीं किया जा सकता।');
    }
  }

  Future<int> updateSuchnaTag(int caseId, String tag) async {
    final db = await database;
    return db.transaction((txn) async {
      await _ensureCaseActive(txn, caseId);
      final changed = await txn.update(tableCases, {'suchna_tag': tag}, where: 'id = ?', whereArgs: [caseId]);
      if (changed > 0) {
        await AuditTrailService.append(txn, eventType: 'case.updated', entityType: 'case',
          entityId: '$caseId', details: const {'field': 'suchna_tag'});
      }
      return changed;
    });
  }

  Future<void> togglePairviDone(int caseId, String doneDateOrEmpty) async {
    final db = await database;
    await db.transaction((txn) async {
      await _ensureCaseActive(txn, caseId);
      final changed = await txn.update(tableCases, {'pairvi_done_date': doneDateOrEmpty}, where: 'id = ?', whereArgs: [caseId]);
      if (changed > 0) {
        await AuditTrailService.append(txn, eventType: 'case.updated', entityType: 'case',
          entityId: '$caseId', details: const {'field': 'pairvi_done_date'});
      }
    });
  }

  Future<List<CaseModel>> getCasesByMonth(int year, int month) async {
    final db = await database;
    final prefix = '$year-${month.toString().padLeft(2, '0')}-';
    final rows = await db.query(
      tableCases,
      where: 'next_date LIKE ? AND archived_at_utc IS NULL AND deleted_at_utc IS NULL',
      whereArgs: ['$prefix%'],
      orderBy: 'next_date ASC, court_name ASC',
    );
    return rows.map(CaseModel.fromMap).toList();
  }

  Future<int> insertCase(CaseModel item) async {
    final db = await database;
    final map = item.toMap()..remove('id');
    return db.transaction((txn) async {
      await _rejectDuplicate(txn, item);
      final id = await txn.insert(tableCases, map, conflictAlgorithm: ConflictAlgorithm.abort);
      await AuditTrailService.append(txn, eventType: 'case.created', entityType: 'case',
        entityId: '$id', details: const {'source': 'form'});
      return id;
    });
  }

  Future<List<CaseModel>> getAllCases({bool ascending = true}) async {
    final db = await database;
    final rows = await db.query(
      tableCases,
      where: 'archived_at_utc IS NULL AND deleted_at_utc IS NULL',
      orderBy: 'next_date ${ascending ? 'ASC' : 'DESC'}, id DESC',
    );
    return rows.map(CaseModel.fromMap).toList();
  }


  /// Returns explicitly linked cases from either side of the canonical pair.
  /// Recycle-bin cases are hidden; links survive reversible soft-delete/restore.
  Future<List<CaseModel>> getRelatedCases(int caseId) async {
    if (caseId <= 0) return const <CaseModel>[];
    final db = await database;
    final rows = await db.rawQuery(
      '''
      SELECT c.*
      FROM $tableCases AS c
      WHERE c.id IN (
        SELECT related_case_id FROM $tableRelatedCases WHERE case_id = ?
        UNION
        SELECT case_id FROM $tableRelatedCases WHERE related_case_id = ?
      )
      AND c.deleted_at_utc IS NULL
      AND EXISTS (
        SELECT 1 FROM $tableCases AS owner
        WHERE owner.id = ? AND owner.deleted_at_utc IS NULL
      )
      ORDER BY c.next_date ASC, c.id DESC
      ''',
      [caseId, caseId, caseId],
    );
    return rows
        .map((row) => CaseModel.fromMap(Map<String, dynamic>.from(row)))
        .toList(growable: false);
  }

  /// Creates one undirected relationship. The lower case ID is always stored
  /// first, making reverse-order duplicates impossible.
  Future<int> linkRelatedCases(int caseId, int relatedCaseId) async {
    if (caseId <= 0 || relatedCaseId <= 0) {
      throw ArgumentError('दोनों मुकदमों की वैध ID आवश्यक है।');
    }
    if (caseId == relatedCaseId) {
      throw ArgumentError('किसी मुकदमे को स्वयं से संबंधित नहीं किया जा सकता।');
    }
    final firstId = caseId < relatedCaseId ? caseId : relatedCaseId;
    final secondId = caseId < relatedCaseId ? relatedCaseId : caseId;
    final db = await database;
    return db.transaction((txn) async {
      await _ensureCaseActive(txn, caseId);
      await _ensureCaseActive(txn, relatedCaseId);
      final existing = await txn.query(
        tableRelatedCases,
        columns: ['id'],
        where: 'case_id = ? AND related_case_id = ?',
        whereArgs: [firstId, secondId],
        limit: 1,
      );
      if (existing.isNotEmpty) return 0;
      final createdAt = DateTime.now().toUtc().toIso8601String();
      await txn.insert(tableRelatedCases, {
        'case_id': firstId,
        'related_case_id': secondId,
        'created_at_utc': createdAt,
      });
      await AuditTrailService.append(
        txn,
        eventType: 'case.related_linked',
        entityType: 'case',
        entityId: '$caseId',
        details: {'related_case_id': relatedCaseId},
      );
      await AuditTrailService.append(
        txn,
        eventType: 'case.related_linked',
        entityType: 'case',
        entityId: '$relatedCaseId',
        details: {'related_case_id': caseId},
      );
      return 1;
    });
  }

  /// Removes an undirected relationship from either direction.
  Future<int> unlinkRelatedCases(int caseId, int relatedCaseId) async {
    if (caseId <= 0 || relatedCaseId <= 0 || caseId == relatedCaseId) {
      throw ArgumentError('संबंधित मुकदमों की ID अमान्य है।');
    }
    final firstId = caseId < relatedCaseId ? caseId : relatedCaseId;
    final secondId = caseId < relatedCaseId ? relatedCaseId : caseId;
    final db = await database;
    return db.transaction((txn) async {
      await _ensureCaseActive(txn, caseId);
      // Both endpoints must be active: an archived/recycled related case is read-only.
      await _ensureCaseActive(txn, relatedCaseId);
      final deleted = await txn.delete(
        tableRelatedCases,
        where: 'case_id = ? AND related_case_id = ?',
        whereArgs: [firstId, secondId],
      );
      if (deleted > 0) {
        await AuditTrailService.append(
          txn,
          eventType: 'case.related_unlinked',
          entityType: 'case',
          entityId: '$caseId',
          details: {'related_case_id': relatedCaseId},
        );
        await AuditTrailService.append(
          txn,
          eventType: 'case.related_unlinked',
          entityType: 'case',
          entityId: '$relatedCaseId',
          details: {'related_case_id': caseId},
        );
      }
      return deleted;
    });
  }

  Future<int> updateCase(CaseModel item) async {
    final caseId = item.id;
    if (caseId == null) throw ArgumentError('मुकदमा ID आवश्यक है।');
    final db = await database;
    return db.transaction((txn) async {
      final currentRows = await txn.query(
        tableCases,
        columns: ['court_name', 'disposal_status', 'disposal_note', 'archived_at_utc', 'deleted_at_utc'],
        where: 'id = ?',
        whereArgs: [caseId],
        limit: 1,
      );
      if (currentRows.isEmpty) return 0;
      final current = currentRows.first;
      if (current['deleted_at_utc'] != null || current['archived_at_utc'] != null) {
        throw StateError('आर्काइव या रीसायकल बिन के मुकदमे में सीधे बदलाव नहीं किया जा सकता।');
      }
      final currentCourt = (current['court_name'] ?? '').toString();
      final currentDisposal = (current['disposal_status'] ?? '').toString();
      final currentDisposalNote = (current['disposal_note'] ?? '').toString();
      if (currentCourt.trim() != item.courtName.trim()) {
        throw StateError('न्यायालय बदलने के लिए मुकदमे के इतिहास में स्थानांतरण दर्ज करें।');
      }
      if (AppConstants.disposalOptions.contains(currentDisposal) &&
          currentDisposal != 'लंबित' &&
          (item.disposalStatus != currentDisposal ||
              item.disposalNote.trim() != currentDisposalNote.trim())) {
        throw StateError('पूर्व निस्तारण बदलने के लिए पहले कारण सहित मुकदमा फिर खोलें।');
      }
      await _rejectDuplicate(txn, item);
      final changed = await txn.update(tableCases, item.toMap(), where: 'id = ?', whereArgs: [caseId]);
      if (changed > 0) {
        await AuditTrailService.append(txn, eventType: 'case.updated', entityType: 'case',
          entityId: caseId.toString(), details: const {'source': 'form'});
      }
      return changed;
    });
  }

  /// Transfers a case without changing its hearing date, stage or disposition.
  /// The previous court and outcome are retained in the authenticated audit event.
  Future<int> transferCase({
    required int caseId,
    required String newCourt,
    required String transferDate,
    required String reason,
  }) async {
    final cleanCourt = newCourt.trim();
    final cleanReason = reason.trim();
    final parsedDate = DateTime.tryParse(transferDate);
    if (caseId <= 0) throw ArgumentError('मुकदमा ID अमान्य है।');
    if (cleanCourt.isEmpty || cleanCourt.length > 120) {
      throw ArgumentError('नए न्यायालय का नाम 1 से 120 अक्षरों के बीच होना चाहिए।');
    }
    if (cleanReason.isEmpty || cleanReason.length > 1000) {
      throw ArgumentError('स्थानांतरण का कारण लिखें (अधिकतम 1000 अक्षर)।');
    }
    if (parsedDate == null || AppConstants.toYmd(parsedDate) != transferDate) {
      throw ArgumentError('स्थानांतरण की वैध तारीख़ चुनें।');
    }

    final db = await database;
    return db.transaction((txn) async {
      final rows = await txn.query(
        tableCases,
        columns: ['court_name', 'disposal_status', 'disposal_note', 'archived_at_utc', 'deleted_at_utc'],
        where: 'id = ?',
        whereArgs: [caseId],
        limit: 1,
      );
      if (rows.isEmpty) throw StateError('मुकदमा रिकॉर्ड नहीं मिला।');
      if (rows.first['archived_at_utc'] != null || rows.first['deleted_at_utc'] != null) {
        throw StateError('आर्काइव या रीसायकल बिन के मुकदमे का न्यायालय नहीं बदला जा सकता।');
      }
      final previousCourt = (rows.first['court_name'] ?? '').toString();
      final previousDisposal = (rows.first['disposal_status'] ?? '').toString();
      final previousOutcomeNote = (rows.first['disposal_note'] ?? '').toString();
      if (previousCourt.trim() == cleanCourt) {
        throw ArgumentError('नया न्यायालय वर्तमान न्यायालय से अलग होना चाहिए।');
      }
      final changed = await txn.update(
        tableCases,
        {'court_name': cleanCourt},
        where: 'id = ?',
        whereArgs: [caseId],
      );
      if (changed != 1) throw StateError('स्थानांतरण सुरक्षित नहीं हुआ।');
      await AuditTrailService.append(
        txn,
        eventType: 'case.transferred',
        entityType: 'case',
        entityId: '$caseId',
        details: {
          'from_court': previousCourt,
          'to_court': cleanCourt,
          'transfer_date': transferDate,
          'reason': cleanReason,
          'previous_disposal_status': previousDisposal,
          'previous_disposal_note': previousOutcomeNote,
        },
      );
      return changed;
    });
  }

  /// Reopens only a disposed case and preserves its former outcome in audit history.
  Future<int> reopenCase({
    required int caseId,
    required String reason,
  }) async {
    final cleanReason = reason.trim();
    if (caseId <= 0) throw ArgumentError('मुकदमा ID अमान्य है।');
    if (cleanReason.isEmpty || cleanReason.length > 1000) {
      throw ArgumentError('मुकदमा फिर खोलने का कारण लिखें (अधिकतम 1000 अक्षर)।');
    }
    final db = await database;
    return db.transaction((txn) async {
      final rows = await txn.query(
        tableCases,
        columns: ['disposal_status', 'disposal_note', 'archived_at_utc', 'deleted_at_utc'],
        where: 'id = ?',
        whereArgs: [caseId],
        limit: 1,
      );
      if (rows.isEmpty) throw StateError('मुकदमा रिकॉर्ड नहीं मिला।');
      if (rows.first['archived_at_utc'] != null || rows.first['deleted_at_utc'] != null) {
        throw StateError('आर्काइव या रीसायकल बिन के मुकदमे को फिर नहीं खोला जा सकता।');
      }
      final previousDisposal = (rows.first['disposal_status'] ?? '').toString();
      final previousOutcomeNote = (rows.first['disposal_note'] ?? '').toString();
      if (!AppConstants.disposalOptions.contains(previousDisposal) ||
          previousDisposal == 'लंबित') {
        throw StateError('केवल निस्तारित मुकदमा ही फिर खोला जा सकता है।');
      }
      final changed = await txn.update(
        tableCases,
        {'disposal_status': 'लंबित', 'disposal_note': ''},
        where: 'id = ?',
        whereArgs: [caseId],
      );
      if (changed != 1) throw StateError('मुकदमा फिर से खोलना सुरक्षित नहीं हुआ।');
      await AuditTrailService.append(
        txn,
        eventType: 'case.reopened',
        entityType: 'case',
        entityId: '$caseId',
        details: {
          'previous_disposal_status': previousDisposal,
          'previous_disposal_note': previousOutcomeNote,
          'reopened_date': AppConstants.todayYmd(),
          'reason': cleanReason,
        },
      );
      return changed;
    });
  }

  /// Saves the case and its edited related records in one transaction.
  Future<int> saveCaseWithRelatedData({
    required CaseModel item,
    required List<AccusedItem> accused,
    required List<WitnessItem> witnesses,
    required List<AttachmentItem> attachments,
    int? sourceDraftId,
  }) async {
    final db = await database;
    for (final attachment in attachments.where((item) => item.storageKind == 'vault')) {
      if (attachment.vaultId == null ||
          !await AttachmentVaultService.instance.isAvailableVaultFile(attachment.filePath)) {
        throw StateError('एक encrypted attachment सत्यापित नहीं हुआ; केस सुरक्षित नहीं किया गया।');
      }
    }
    return db.transaction((txn) async {
      if (sourceDraftId != null) {
        final draft = await txn.query(
          tableCaseDrafts,
          columns: ['id'],
          where: 'id = ?',
          whereArgs: [sourceDraftId],
          limit: 1,
        );
        if (draft.isEmpty) throw StateError('ड्राफ्ट अब उपलब्ध नहीं है; केस सुरक्षित नहीं हुआ।');
        if (item.id != null) throw StateError('ड्राफ्ट को केवल नए मुकदमे में बदला जा सकता है।');
      }
      if (item.id != null) {
        final currentRows = await txn.query(
          tableCases,
          columns: ['court_name', 'disposal_status', 'disposal_note', 'archived_at_utc', 'deleted_at_utc'],
          where: 'id = ?',
          whereArgs: [item.id],
          limit: 1,
        );
        if (currentRows.isEmpty) throw StateError('मुकदमा रिकॉर्ड नहीं मिला; बदलाव सुरक्षित नहीं हुए।');
        final current = currentRows.first;
        if (current['deleted_at_utc'] != null || current['archived_at_utc'] != null) {
          throw StateError('आर्काइव या रीसायकल बिन के मुकदमे में सीधे बदलाव नहीं किया जा सकता।');
        }
        final currentCourt = (current['court_name'] ?? '').toString();
        final currentDisposal = (current['disposal_status'] ?? '').toString();
        final currentDisposalNote = (current['disposal_note'] ?? '').toString();
        if (currentCourt.trim() != item.courtName.trim()) {
          throw StateError('न्यायालय बदलने के लिए मुकदमे के इतिहास में स्थानांतरण दर्ज करें।');
        }
        if (AppConstants.disposalOptions.contains(currentDisposal) &&
            currentDisposal != 'लंबित' &&
            (item.disposalStatus != currentDisposal ||
                item.disposalNote.trim() != currentDisposalNote.trim())) {
          throw StateError('पूर्व निस्तारण बदलने के लिए पहले कारण सहित मुकदमा फिर खोलें।');
        }
      }
      await _rejectDuplicate(txn, item);
      final values = item.toMap()..remove('id');
      late final int caseId;
      if (item.id == null) {
        caseId = await txn.insert(tableCases, values, conflictAlgorithm: ConflictAlgorithm.abort);
      } else {
        caseId = item.id!;
        final updated = await txn.update(tableCases, values, where: 'id = ?', whereArgs: [caseId]);
        if (updated != 1) throw StateError('मुकदमा रिकॉर्ड नहीं मिला; बदलाव सुरक्षित नहीं हुए');
      }
      await txn.delete(tableAccused, where: 'case_id = ?', whereArgs: [caseId]);
      for (final person in accused) {
        final values = person.toMap()..remove('id');
        values['case_id'] = caseId;
        await txn.insert(tableAccused, values);
      }
      await txn.delete(tableWitnesses, where: 'case_id = ?', whereArgs: [caseId]);
      for (final witness in witnesses) {
        final values = witness.toMap()..remove('id');
        values['case_id'] = caseId;
        await txn.insert(tableWitnesses, values);
      }
      for (final attachment in attachments) {
        final values = attachment.toMap()..remove('id');
        values['case_id'] = caseId;
        await txn.insert(tableAttachments, values);
        await _consumePendingVaultAttachment(txn, attachment, caseId);
      }
      if (sourceDraftId != null) {
        await txn.delete(tableCaseDrafts, where: 'id = ?', whereArgs: [sourceDraftId]);
        await AuditTrailService.append(
          txn,
          eventType: 'case_draft.activated',
          entityType: 'case_draft',
          entityId: '$sourceDraftId',
          details: {'case_id': caseId},
        );
      }
      await AuditTrailService.append(
        txn,
        eventType: item.id == null ? 'case.created' : 'case.updated',
        entityType: 'case',
        entityId: '$caseId',
        details: {
          'source': 'case_form',
          'accused_count': accused.length,
          'witness_count': witnesses.length,
          'attachment_count': attachments.length,
        },
      );
      return caseId;
    });
  }

  Future<int> getCaseDraftCount() async {
    final db = await database;
    final rows = await db.rawQuery(
      'SELECT COUNT(*) AS draft_count FROM $tableCaseDrafts',
    );
    return Sqflite.firstIntValue(rows) ?? 0;
  }

  Future<int> saveCaseDraft({
    int? id,
    required String title,
    required Map<String, dynamic> payload,
  }) async {
    final cleanTitle = title.trim();
    if (cleanTitle.isEmpty || cleanTitle.length > 120) {
      throw ArgumentError('ड्राफ्ट का नाम 1 से 120 अक्षरों के बीच होना चाहिए।');
    }
    if (payload['version'] != 1 || payload['fields'] is! Map) {
      throw ArgumentError('ड्राफ्ट का प्रारूप अमान्य है।');
    }
    final encoded = jsonEncode(payload);
    if (encoded.length > 131072) {
      throw ArgumentError('ड्राफ्ट बहुत बड़ा है। कुछ लंबे विवरण कम करके फिर सुरक्षित करें।');
    }
    final db = await database;
    final now = DateTime.now().toUtc().toIso8601String();
    return db.transaction((txn) async {
      late final int draftId;
      late final String eventType;
      if (id == null) {
        draftId = await txn.insert(tableCaseDrafts, {
          'title': cleanTitle,
          'payload_json': encoded,
          'created_at_utc': now,
          'updated_at_utc': now,
        }, conflictAlgorithm: ConflictAlgorithm.abort);
        eventType = 'case_draft.created';
      } else {
        final changed = await txn.update(
          tableCaseDrafts,
          {'title': cleanTitle, 'payload_json': encoded, 'updated_at_utc': now},
          where: 'id = ?',
          whereArgs: [id],
        );
        if (changed != 1) throw StateError('ड्राफ्ट रिकॉर्ड नहीं मिला।');
        draftId = id;
        eventType = 'case_draft.updated';
      }
      await AuditTrailService.append(
        txn,
        eventType: eventType,
        entityType: 'case_draft',
        entityId: '$draftId',
      );
      return draftId;
    });
  }

  Future<List<CaseDraft>> getCaseDrafts({String? query, int limit = 200}) async {
    final db = await database;
    final cleanQuery = query?.trim() ?? '';
    final rows = await db.query(
      tableCaseDrafts,
      where: cleanQuery.isEmpty ? null : '(title LIKE ? OR payload_json LIKE ?)',
      whereArgs: cleanQuery.isEmpty ? null : ['%$cleanQuery%', '%$cleanQuery%'],
      orderBy: 'updated_at_utc DESC, id DESC',
      limit: limit.clamp(1, 500).toInt(),
    );
    return rows.map(CaseDraft.fromMap).toList(growable: false);
  }

  Future<int> deleteCaseDraft(int id) async {
    if (id <= 0) return 0;
    final db = await database;
    return db.transaction((txn) async {
      final deleted = await txn.delete(
        tableCaseDrafts,
        where: 'id = ?',
        whereArgs: [id],
      );
      if (deleted > 0) {
        await AuditTrailService.append(
          txn,
          eventType: 'case_draft.deleted',
          entityType: 'case_draft',
          entityId: '$id',
        );
      }
      return deleted;
    });
  }
  Future<List<CaseChecklistItem>> getCaseChecklistItems(int caseId) async {
    final db = await database;
    final rows = await db.query(tableCaseChecklistItems, where: 'case_id = ?', whereArgs: [caseId], orderBy: 'sort_order ASC, id ASC');
    return rows.map(CaseChecklistItem.fromMap).toList(growable: false);
  }

  Future<int> addDefaultCaseChecklistItems(int caseId) async {
    final db = await database;
    return db.transaction((txn) async {
      await _ensureCaseActive(txn, caseId);
      final existing = await txn.query(tableCaseChecklistItems, columns: ['id'], where: 'case_id = ?', whereArgs: [caseId], limit: 1);
      if (existing.isNotEmpty) return 0;
      final now = DateTime.now().toUtc().toIso8601String();
      for (var index = 0; index < CaseChecklistItem.defaultTitles.length; index++) {
        await txn.insert(tableCaseChecklistItems, {
          'case_id': caseId, 'title': CaseChecklistItem.defaultTitles[index],
          'is_done': 0, 'sort_order': index, 'created_at_utc': now, 'updated_at_utc': now,
        });
      }
      await AuditTrailService.append(txn, eventType: 'case_checklist.initialized', entityType: 'case', entityId: '$caseId', details: {'item_count': CaseChecklistItem.defaultTitles.length});
      return CaseChecklistItem.defaultTitles.length;
    });
  }

  Future<int> addCaseChecklistItem(int caseId, String rawTitle) async {
    final title = rawTitle.trim();
    if (title.isEmpty || title.length > 120) throw ArgumentError('चेकलिस्ट का कार्य 1 से 120 अक्षरों के बीच होना चाहिए।');
    final db = await database;
    return db.transaction((txn) async {
      await _ensureCaseActive(txn, caseId);
      final maxRows = await txn.rawQuery('SELECT COALESCE(MAX(sort_order), -1) AS max_order FROM $tableCaseChecklistItems WHERE case_id = ?', [caseId]);
      final nextOrder = ((maxRows.first['max_order'] as num?)?.toInt() ?? -1) + 1;
      final now = DateTime.now().toUtc().toIso8601String();
      final id = await txn.insert(tableCaseChecklistItems, {'case_id': caseId, 'title': title, 'is_done': 0, 'sort_order': nextOrder, 'created_at_utc': now, 'updated_at_utc': now});
      await AuditTrailService.append(txn, eventType: 'case_checklist.item_added', entityType: 'case', entityId: '$caseId', details: const {'action': 'item_added'});
      return id;
    });
  }

  Future<int> updateCaseChecklistItemDone(int itemId, bool isDone) async {
    final db = await database;
    return db.transaction((txn) async {
      final rows = await txn.query(tableCaseChecklistItems, columns: ['case_id'], where: 'id = ?', whereArgs: [itemId], limit: 1);
      if (rows.isEmpty) return 0;
      final caseId = rows.first['case_id'] as int;
      await _ensureCaseActive(txn, caseId);
      final changed = await txn.update(tableCaseChecklistItems, {'is_done': isDone ? 1 : 0, 'updated_at_utc': DateTime.now().toUtc().toIso8601String()}, where: 'id = ?', whereArgs: [itemId]);
      if (changed > 0) await AuditTrailService.append(txn, eventType: 'case_checklist.item_updated', entityType: 'case', entityId: '$caseId', details: const {'action': 'item_completion'});
      return changed;
    });
  }

  Future<int> deleteCaseChecklistItem(int itemId) async {
    final db = await database;
    return db.transaction((txn) async {
      final rows = await txn.query(tableCaseChecklistItems, columns: ['case_id'], where: 'id = ?', whereArgs: [itemId], limit: 1);
      if (rows.isEmpty) return 0;
      final caseId = rows.first['case_id'] as int;
      await _ensureCaseActive(txn, caseId);
      final deleted = await txn.delete(tableCaseChecklistItems, where: 'id = ?', whereArgs: [itemId]);
      if (deleted > 0) await AuditTrailService.append(txn, eventType: 'case_checklist.item_deleted', entityType: 'case', entityId: '$caseId', details: const {'action': 'item_deleted'});
      return deleted;
    });
  }
  Future<void> _queueAttachmentFileDeletions(
    DatabaseExecutor txn,
    List<Map<String, Object?>> rows,
  ) async {
    for (final row in rows) {
      final path = (row['file_path'] ?? '').toString();
      if (path.isEmpty) continue;
      await txn.insert(tableAttachmentFileJournal, {
        'file_path': path,
        'storage_kind': (row['storage_kind'] ?? 'legacy').toString(),
        'created_at': DateTime.now().toUtc().toIso8601String(),
      });
    }
  }

  /// Retries file cleanup after DB commits. A failed or unsafe path is surfaced
  /// to startup recovery; it is never silently skipped or marked complete.
  Future<void> processPendingAttachmentFileDeletions() async {
    final db = await database;
    final pending = await db.query(
      tableAttachmentFileJournal,
      orderBy: 'id ASC',
    );
    final documents = await getApplicationDocumentsDirectory();
    final vault = DocumentVaultStorage();

    for (final operation in pending) {
      final operationId = operation['id'];
      final path = (operation['file_path'] ?? '').toString();
      final kind = (operation['storage_kind'] ?? 'legacy').toString();
      if (operationId is! int || path.isEmpty) {
        throw StateError('Pending attachment deletion journal is malformed.');
      }

      {
        final file = File(path);
        if (await file.exists()) {
          if (kind == 'vault') {
            await vault.deleteEncryptedFile(path);
          } else {
            final removed = await AttachmentStorage.deleteManagedFile(
              documentsDirectoryPath: documents.path,
              filePath: path,
            );
            // Keep the journal when the legacy path exists but is outside the
            // guarded private attachments directory.
            if (!removed && await file.exists()) {
              throw StateError('Legacy attachment path is outside the managed private folder.');
            }
          }
        }
        await db.delete(
          tableAttachmentFileJournal,
          where: 'id = ?',
          whereArgs: [operationId],
        );
      }
    }
  }


  /// Write-ahead attachment staging. The encrypted DB journal is committed
  /// before any ciphertext is written, so a process death is recoverable.
  Future<AttachmentItem> stageVaultAttachment({
    required String sourcePath,
    required String fileName,
    required String fileType,
    int? caseId,
  }) async {
    final cleanName = fileName.trim();
    if (cleanName.isEmpty || cleanName.length > 255 ||
        cleanName.contains('/') || cleanName.contains(r'\')) {
      throw ArgumentError('अटैचमेंट का फ़ाइल नाम अमान्य है।');
    }
    if (fileType != 'image' && fileType != 'pdf') {
      throw ArgumentError('अटैचमेंट का प्रकार अमान्य है।');
    }

    final vault = AttachmentVaultService.instance;
    final vaultId = vault.newVaultId();
    final stagingPath = await vault.stagingPathFor(vaultId);
    final filePath = await vault.finalPathFor(vaultId);
    final db = await database;

    await db.transaction((txn) async {
      if (caseId != null) await _ensureCaseActive(txn, caseId);
      await txn.insert(tableAttachmentWriteJournal, {
        'vault_id': vaultId,
        'case_id': caseId,
        'file_name': cleanName,
        'file_type': fileType,
        'staging_path': stagingPath,
        'file_path': filePath,
        'status': 'pending',
        'created_at_utc': DateTime.now().toUtc().toIso8601String(),
      }, conflictAlgorithm: ConflictAlgorithm.abort);
    });

    // Leave the durable pending row in place on failure. Startup recovery
    // distinguishes an unstarted write from a recoverable staged ciphertext.
    final stored = await vault.storeFile(sourcePath, vaultId: vaultId);
    if (stored.id != vaultId || stored.filePath != filePath ||
        !await vault.isAvailableVaultFile(filePath)) {
      throw StateError('एन्क्रिप्टेड अटैचमेंट सत्यापित नहीं हुआ; इसे सुरक्षित रखा गया है।');
    }
    final changed = await db.update(
      tableAttachmentWriteJournal,
      {'status': 'ready'},
      where: 'vault_id = ? AND status = ?',
      whereArgs: [vaultId, 'pending'],
    );
    if (changed != 1) {
      throw StateError('अटैचमेंट recovery journal की स्थिति नहीं बदली; डेटा सुरक्षित रखा गया है।');
    }
    return AttachmentItem(
      caseId: caseId ?? 0,
      fileName: cleanName,
      filePath: filePath,
      fileType: fileType,
      storageKind: 'vault',
      vaultId: vaultId,
    );
  }

  /// Restored backup bytes use the same write-ahead journal as picker files.
  Future<AttachmentItem> stageVaultBytes({
    required List<int> bytes,
    required String fileName,
    required String fileType,
    int? caseId,
  }) async {
    if (bytes.isEmpty) throw const FormatException('अटैचमेंट डेटा खाली है।');
    final cleanName = fileName.trim();
    if (cleanName.isEmpty || cleanName.length > 255 ||
        cleanName.contains('/') || cleanName.contains(r'\')) {
      throw ArgumentError('अटैचमेंट का फ़ाइल नाम अमान्य है।');
    }
    if (fileType != 'image' && fileType != 'pdf') {
      throw ArgumentError('अटैचमेंट का प्रकार अमान्य है।');
    }

    final vault = AttachmentVaultService.instance;
    final vaultId = vault.newVaultId();
    final stagingPath = await vault.stagingPathFor(vaultId);
    final filePath = await vault.finalPathFor(vaultId);
    final db = await database;
    await db.transaction((txn) async {
      if (caseId != null) await _ensureCaseActive(txn, caseId);
      await txn.insert(tableAttachmentWriteJournal, {
        'vault_id': vaultId,
        'case_id': caseId,
        'file_name': cleanName,
        'file_type': fileType,
        'staging_path': stagingPath,
        'file_path': filePath,
        'status': 'pending',
        'created_at_utc': DateTime.now().toUtc().toIso8601String(),
      }, conflictAlgorithm: ConflictAlgorithm.abort);
    });

    final extension = extension(cleanName)
        .replaceAll(RegExp(r'[^A-Za-z0-9.]'), '');
    final stored = await vault.storeBytes(
      bytes, fileExtension: extension, vaultId: vaultId,
    );
    if (stored.id != vaultId || stored.filePath != filePath ||
        !await vault.isAvailableVaultFile(filePath)) {
      throw StateError('बैकअप अटैचमेंट सत्यापित नहीं हुआ; इसे सुरक्षित रखा गया है।');
    }
    final changed = await db.update(
      tableAttachmentWriteJournal,
      {'status': 'ready'},
      where: 'vault_id = ? AND status = ?',
      whereArgs: [vaultId, 'pending'],
    );
    if (changed != 1) {
      throw StateError('बैकअप अटैचमेंट recovery journal की स्थिति नहीं बदली।');
    }
    return AttachmentItem(
      caseId: caseId ?? 0,
      fileName: cleanName,
      filePath: filePath,
      fileType: fileType,
      storageKind: 'vault',
      vaultId: vaultId,
    );
  }

  /// Attach a previously recovered, unassigned encrypted file only after the
  /// owner explicitly chooses it from the case form.
  Future<List<Map<String, Object?>>> getUnassignedVaultAttachments() async {
    final db = await database;
    return db.query(
      tableAttachmentWriteJournal,
      columns: ['vault_id', 'file_name', 'file_type', 'file_path'],
      where: 'case_id IS NULL AND status = ?',
      whereArgs: ['ready'],
      orderBy: 'created_at_utc ASC',
    );
  }

  Future<void> discardPendingVaultAttachment(String vaultId) async {
    if (!RegExp(r'^[a-f0-9]{32}
  Future<int> archiveCase(int id, {required String reason}) async {
    final cleanReason = reason.trim();
    if (id <= 0 || cleanReason.isEmpty || cleanReason.length > 1000) throw ArgumentError('आर्काइव करने का कारण लिखें।');
    final db = await database;
    return db.transaction((txn) async {
      final rows = await txn.query(tableCases, columns: ['disposal_status', 'archived_at_utc', 'deleted_at_utc'],
        where: 'id = ?', whereArgs: [id], limit: 1);
      if (rows.isEmpty) throw StateError('मुकदमा रिकॉर्ड नहीं मिला।');
      final row = rows.first;
      final status = (row['disposal_status'] ?? '').toString();
      if (row['deleted_at_utc'] != null || row['archived_at_utc'] != null) throw StateError('मुकदमा पहले से आर्काइव या रीसायकल बिन में है।');
      if (!AppConstants.disposalOptions.contains(status) || status == 'लंबित') throw StateError('केवल निस्तारित मुकदमा आर्काइव किया जा सकता है।');
      final changed = await txn.update(tableCases, {'archived_at_utc': DateTime.now().toUtc().toIso8601String()},
        where: 'id = ? AND archived_at_utc IS NULL AND deleted_at_utc IS NULL', whereArgs: [id]);
      if (changed != 1) throw StateError('आर्काइव स्थिति सुरक्षित नहीं हुई।');
      await AuditTrailService.append(txn, eventType: 'case.archived', entityType: 'case',
        entityId: '$id', details: {'reason': cleanReason, 'disposal_status': status});
      return changed;
    });
  }

  Future<int> unarchiveCase(int id, {required String reason}) async {
    final cleanReason = reason.trim();
    if (id <= 0 || cleanReason.isEmpty || cleanReason.length > 1000) throw ArgumentError('आर्काइव से वापस लाने का कारण लिखें।');
    final db = await database;
    return db.transaction((txn) async {
      final rows = await txn.query(tableCases, columns: ['archived_at_utc', 'deleted_at_utc'], where: 'id = ?', whereArgs: [id], limit: 1);
      if (rows.isEmpty || rows.first['archived_at_utc'] == null) throw StateError('आर्काइव मुकदमा नहीं मिला।');
      if (rows.first['deleted_at_utc'] != null) throw StateError('रीसायकल बिन के मुकदमे को पहले Restore करें।');
      final changed = await txn.update(tableCases, {'archived_at_utc': null},
        where: 'id = ? AND archived_at_utc IS NOT NULL AND deleted_at_utc IS NULL', whereArgs: [id]);
      if (changed == 1) {
        await AuditTrailService.append(txn, eventType: 'case.unarchived', entityType: 'case',
          entityId: '$id', details: {'reason': cleanReason});
      }
      return changed;
    });
  }

  /// Reversible delete: preserve the case ID and every related record/file.
  Future<int> deleteCase(int id, {required String reason}) async {
    final cleanReason = reason.trim();
    if (id <= 0 || cleanReason.isEmpty || cleanReason.length > 1000) throw ArgumentError('हटाने का कारण लिखें।');
    final db = await database;
    return db.transaction((txn) async {
      final rows = await txn.query(tableCases, columns: ['deleted_at_utc'], where: 'id = ?', whereArgs: [id], limit: 1);
      if (rows.isEmpty) throw StateError('मुकदमा रिकॉर्ड नहीं मिला।');
      if (rows.first['deleted_at_utc'] != null) throw StateError('मुकदमा पहले से रीसायकल बिन में है।');
      final changed = await txn.update(tableCases, {'deleted_at_utc': DateTime.now().toUtc().toIso8601String()},
        where: 'id = ? AND deleted_at_utc IS NULL', whereArgs: [id]);
      if (changed != 1) throw StateError('मुकदमा रीसायकल बिन में नहीं भेजा जा सका।');
      await AuditTrailService.append(txn, eventType: 'case.deleted', entityType: 'case', entityId: '$id',
        details: {'reason': cleanReason});
      return changed;
    });
  }

  Future<int> restoreCase(int id, {required String reason}) async {
    final cleanReason = reason.trim();
    if (id <= 0 || cleanReason.isEmpty || cleanReason.length > 1000) throw ArgumentError('Restore करने का कारण लिखें।');
    final db = await database;
    return db.transaction((txn) async {
      final rows = await txn.query(tableCases, where: 'id = ?', whereArgs: [id], limit: 1);
      if (rows.isEmpty || rows.first['deleted_at_utc'] == null) throw StateError('रीसायकल बिन का मुकदमा नहीं मिला।');
      final item = CaseModel.fromMap(Map<String, dynamic>.from(rows.first));
      await _rejectDuplicate(txn, item);
      final changed = await txn.update(tableCases, {'deleted_at_utc': null},
        where: 'id = ? AND deleted_at_utc IS NOT NULL', whereArgs: [id]);
      if (changed != 1) throw StateError('मुकदमा Restore नहीं हो सका।');
      await AuditTrailService.append(txn, eventType: 'case.restored', entityType: 'case', entityId: '$id',
        details: {'reason': cleanReason});
      return changed;
    });
  }

  /// Permanent purge is recycle-bin-only and needs typed confirmation plus reason.
  Future<int> purgeCase(int id, {required String confirmationPhrase, required String reason}) async {
    final cleanReason = reason.trim();
    if (confirmationPhrase != 'PERMANENTLY DELETE') throw ArgumentError('स्थायी हटाने की पुष्टि सही नहीं है।');
    if (id <= 0 || cleanReason.isEmpty || cleanReason.length > 1000) throw ArgumentError('स्थायी हटाने का कारण लिखें।');
    final db = await database;
    final purged = await db.transaction((txn) async {
      final rows = await txn.query(tableCases, where: 'id = ? AND deleted_at_utc IS NOT NULL', whereArgs: [id], limit: 1);
      if (rows.isEmpty) throw StateError('स्थायी रूप से हटाने के लिए रिकॉर्ड रीसायकल बिन में होना चाहिए।');
      final attachments = await txn.query(tableAttachments, columns: ['file_path', 'storage_kind'], where: 'case_id = ?', whereArgs: [id]);
      final counts = <String, int>{
        'hearing_count': Sqflite.firstIntValue(await txn.rawQuery('SELECT COUNT(*) FROM $tableHistory WHERE case_id = ?', [id])) ?? 0,
        'witness_count': Sqflite.firstIntValue(await txn.rawQuery('SELECT COUNT(*) FROM $tableWitnesses WHERE case_id = ?', [id])) ?? 0,
        'accused_count': Sqflite.firstIntValue(await txn.rawQuery('SELECT COUNT(*) FROM $tableAccused WHERE case_id = ?', [id])) ?? 0,
        'checklist_count': Sqflite.firstIntValue(await txn.rawQuery('SELECT COUNT(*) FROM $tableCaseChecklistItems WHERE case_id = ?', [id])) ?? 0,
        'related_case_count': Sqflite.firstIntValue(await txn.rawQuery('SELECT COUNT(*) FROM $tableRelatedCases WHERE case_id = ? OR related_case_id = ?', [id, id])) ?? 0,
      };
      await AuditTrailService.append(txn, eventType: 'case.purged', entityType: 'case', entityId: '$id',
        details: {'reason': cleanReason, 'attachment_count': attachments.length, ...counts});
      await _queueAttachmentFileDeletions(txn, attachments);
      // Remove both incoming and outgoing links before physically deleting the case.
      await txn.delete(tableRelatedCases, where: 'case_id = ? OR related_case_id = ?', whereArgs: [id, id]);
      await txn.delete(tableHistory, where: 'case_id = ?', whereArgs: [id]);
      await txn.delete(tableCaseChecklistItems, where: 'case_id = ?', whereArgs: [id]);
      await txn.delete(tableWitnesses, where: 'case_id = ?', whereArgs: [id]);
      await txn.delete(tableAccused, where: 'case_id = ?', whereArgs: [id]);
      await txn.delete(tableAttachments, where: 'case_id = ?', whereArgs: [id]);
      final deleted = await txn.delete(tableCases, where: 'id = ?', whereArgs: [id]);
      if (deleted != 1) throw StateError('रिकॉर्ड स्थायी रूप से हटाया नहीं जा सका।');
      return deleted;
    });
    await processPendingAttachmentFileDeletions();
    return purged;
  }

  /// Legacy bulk delete now moves every record to the reversible recycle bin.
  Future<void> deleteAllCases({String reason = 'Bulk register delete'}) async {
    final cleanReason = reason.trim();
    if (cleanReason.isEmpty || cleanReason.length > 1000) throw ArgumentError('सभी मुकदमों को हटाने का कारण लिखें।');
    final db = await database;
    await db.transaction((txn) async {
      final count = Sqflite.firstIntValue(await txn.rawQuery('SELECT COUNT(*) FROM $tableCases WHERE deleted_at_utc IS NULL')) ?? 0;
      if (count == 0) return;
      await txn.update(tableCases, {'deleted_at_utc': DateTime.now().toUtc().toIso8601String()}, where: 'deleted_at_utc IS NULL');
      await AuditTrailService.append(txn, eventType: 'case.deleted_all', entityType: 'register',
        details: {'case_count': count, 'reason': cleanReason});
    });
  }

  /// Returns a consistent snapshot of every user-data table for a full backup.
  Future<Map<String, List<Map<String, Object?>>>> exportBackupTables() async {
    final db = await database;
    return db.transaction((txn) async {
      await AuditTrailService.append(txn, eventType: 'backup.export', entityType: 'backup',
        details: const {'format': 'database_snapshot'});
      final cases = await txn.query(tableCases, orderBy: 'id ASC');
      final accused = await txn.query(tableAccused, orderBy: 'id ASC');
      final witnesses = await txn.query(tableWitnesses, orderBy: 'id ASC');
      final history = await txn.query(tableHistory, orderBy: 'id ASC');
      final attachments = await txn.query(tableAttachments, orderBy: 'id ASC');
      final pairviTasks = await txn.query(tablePairviTasks, orderBy: 'id ASC');
      final relatedCases = await txn.query(tableRelatedCases, orderBy: 'case_id ASC, related_case_id ASC');
      return {
        'cases': cases,
        'case_related_cases': relatedCases,
        'accused': accused,
        'witnesses': witnesses,
        'hearing_history': history,
        'attachments': attachments,
        'pairvi_tasks': pairviTasks,
        AuditTrailService.tableName: await txn.query(
          AuditTrailService.tableName,
          orderBy: 'id ASC',
        ),
      };
    });
  }

  Future<List<String>> getAllAttachmentPaths() async {
    final db = await database;
    final rows = await db.query(tableAttachments, columns: ['file_path']);
    return rows.map((row) => (row['file_path'] ?? '').toString())
        .where((path) => path.isNotEmpty).toList();
  }

  /// Replaces all user data atomically. Attachment paths are mapped to files
  /// already copied and verified in the app's private documents directory.
  Future<void> restoreBackupTables(
    Map<String, dynamic> data,
    Map<String, String> restoredAttachmentPaths,
  ) async {
    final db = await database;
    List<Map<String, Object?>> rows(String key) {
      final value = data[key];
      if (value is! List) throw FormatException('बैकअप में $key सूची उपलब्ध नहीं है');
      return value.map((row) {
        if (row is! Map) throw FormatException('बैकअप में $key का रिकॉर्ड अमान्य है');
        return Map<String, Object?>.from(row);
      }).toList();
    }

    final cases = rows('cases');
    final accused = rows('accused');
    final witnesses = rows('witnesses');
    final history = rows('hearing_history');
    final attachments = rows('attachments');
    final pairviTasks = data['pairvi_tasks'] == null
        ? <Map<String, Object?>>[]
        : rows('pairvi_tasks');
    final caseChecklistItems = data['case_checklist_items'] == null
        ? <Map<String, Object?>>[]
        : rows('case_checklist_items');
    final relatedCases = data['case_related_cases'] == null
        ? <Map<String, Object?>>[]
        : rows('case_related_cases');

    await db.transaction((txn) async {
      await txn.delete(tablePairviTasks);
      await txn.delete(tableRelatedCases);
      await txn.delete(tableCaseChecklistItems);
      await txn.delete(tableAttachments);
      await txn.delete(tableHistory);
      await txn.delete(tableWitnesses);
      await txn.delete(tableAccused);
      await txn.delete(tableCases);

      Future<void> insertRows(String table, List<Map<String, Object?>> values) async {
        for (final row in values) {
          await txn.insert(table, row, conflictAlgorithm: ConflictAlgorithm.abort);
        }
      }

      await insertRows(tableCases, cases);
      await insertRows(tableRelatedCases, relatedCases);
      await insertRows(tableAccused, accused);
      await insertRows(tableWitnesses, witnesses);
      await insertRows(tableHistory, history);
      await insertRows(tablePairviTasks, pairviTasks);
      await insertRows(tableCaseChecklistItems, caseChecklistItems);

      for (final row in attachments) {
        final archivePath = (row['file_path'] ?? '').toString();
        final localPath = restoredAttachmentPaths[archivePath];
        if (localPath == null) {
          throw const FormatException('बैकअप की अटैचमेंट फ़ाइल उपलब्ध नहीं है');
        }
        row['file_path'] = localPath;
        await txn.insert(tableAttachments, row, conflictAlgorithm: ConflictAlgorithm.abort);
      }
      await AuditTrailService.append(txn, eventType: 'backup.restored', entityType: 'backup',
        details: {'case_count': cases.length});
    });
  }

  // CSV contains case rows only. Never delete related records during CSV import.
  Future<int> importCases(List<CaseModel> items) async {
    final db = await database;
    return db.transaction((txn) async {
      int count = 0;
      for (final item in items) {
        await _rejectDuplicate(txn, item);
        final map = item.toMap()..remove('id');
        final caseId = await txn.insert(
          tableCases,
          map,
          conflictAlgorithm: ConflictAlgorithm.abort,
        );
        await AuditTrailService.append(
          txn,
          eventType: 'case.imported',
          entityType: 'case',
          entityId: '$caseId',
          details: const {'source': 'csv'},
        );
        count++;
      }
      return count;
    });
  }

  // Hearing History CRUD
  Future<int> addHearingHistory(HearingHistoryItem item) async {
    final db = await database;
    return db.transaction((txn) async {
      await _ensureCaseActive(txn, item.caseId);
      final id = await txn.insert(tableHistory, item.toMap()..remove('id'));
      await AuditTrailService.append(txn, eventType: 'hearing.created', entityType: 'hearing',
        entityId: '$id', details: {'case_id': item.caseId});
      return id;
    });
  }

  Future<void> addHearingEntryAndUpdateCase(HearingHistoryItem item, {required String nextDate, required String caseStage}) async {
    final db = await database;
    await db.transaction((txn) async {
      await _ensureCaseActive(txn, item.caseId);
      await txn.insert(tableHistory, item.toMap()..remove('id'));
      final updated = await txn.update(tableCases, {'next_date': nextDate, 'case_stage': caseStage}, where: 'id = ?', whereArgs: [item.caseId]);
      if (updated != 1) throw StateError('मुकदमा रिकॉर्ड नहीं मिला; कार्यवाही सुरक्षित नहीं हुई');
      await AuditTrailService.append(txn, eventType: 'hearing.created', entityType: 'hearing',
        details: {'case_id': item.caseId});
    });
  }

  Future<List<HearingHistoryItem>> getHearingHistory(int caseId) async {
    final db = await database;
    final rows = await db.query(tableHistory, where: 'case_id = ?', whereArgs: [caseId], orderBy: 'hearing_date DESC, id DESC');
    return rows.map(HearingHistoryItem.fromMap).toList();
  }

  // Witness CRUD
  Future<void> replaceAccusedForCase(int caseId, List<AccusedItem> list) async {
    final db = await database;
    await db.transaction((txn) async {
      await _ensureCaseActive(txn, caseId);
      await txn.delete(tableAccused, where: 'case_id = ?', whereArgs: [caseId]);
      for (final a in list) {
        await txn.insert(tableAccused, a.toMap()..remove('id'));
      }
      await AuditTrailService.append(txn, eventType: 'accused.replaced', entityType: 'accused_group',
        entityId: '$caseId', details: {'count': list.length});
    });
  }

  Future<List<AccusedItem>> getAccused(int caseId) async {
    final db = await database;
    final rows = await db.query(tableAccused, where: 'case_id = ?', whereArgs: [caseId], orderBy: 'id ASC');
    return rows.map(AccusedItem.fromMap).toList();
  }

  Future<int> updateWitnessExamStatus(int id, String examStatus) async {
    final db = await database;
    return db.transaction((txn) async {
      final rows = await txn.query(tableWitnesses, columns: ['case_id'], where: 'id = ?', whereArgs: [id], limit: 1);
      if (rows.isEmpty) return 0;
      await _ensureCaseActive(txn, rows.first['case_id'] as int);
      final changed = await txn.update(tableWitnesses, {'exam_status': examStatus}, where: 'id = ?', whereArgs: [id]);
      if (changed > 0) {
        await AuditTrailService.append(txn, eventType: 'witness.updated', entityType: 'witness',
          entityId: '$id', details: const {'field': 'exam_status'});
      }
      return changed;
    });
  }

  Future<void> replaceWitnessesForCase(int caseId, List<WitnessItem> list) async {
    final db = await database;
    await db.transaction((txn) async {
      await _ensureCaseActive(txn, caseId);
      await txn.delete(tableWitnesses, where: 'case_id = ?', whereArgs: [caseId]);
      for (final w in list) {
        await txn.insert(tableWitnesses, w.toMap()..remove('id'));
      }
      await AuditTrailService.append(txn, eventType: 'witnesses.replaced', entityType: 'witness_group',
        entityId: '$caseId', details: {'count': list.length});
    });
  }

  Future<int> addWitness(WitnessItem item) async {
    final db = await database;
    return db.transaction((txn) async {
      await _ensureCaseActive(txn, item.caseId);
      final id = await txn.insert(tableWitnesses, item.toMap()..remove('id'));
      await AuditTrailService.append(txn, eventType: 'witness.created', entityType: 'witness',
        entityId: '$id', details: {'case_id': item.caseId});
      return id;
    });
  }

  Future<int> updateWitnessStatus(int id, String status) async {
    final db = await database;
    return db.transaction((txn) async {
      final rows = await txn.query(tableWitnesses, columns: ['case_id'], where: 'id = ?', whereArgs: [id], limit: 1);
      if (rows.isEmpty) return 0;
      await _ensureCaseActive(txn, rows.first['case_id'] as int);
      final changed = await txn.update(tableWitnesses, {'summon_status': status}, where: 'id = ?', whereArgs: [id]);
      if (changed > 0) {
        await AuditTrailService.append(txn, eventType: 'witness.updated', entityType: 'witness',
          entityId: '$id', details: const {'field': 'summon_status'});
      }
      return changed;
    });
  }

  Future<int> deleteWitness(int id) async {
    final db = await database;
    return db.transaction((txn) async {
      final rows = await txn.query(tableWitnesses, columns: ['case_id'], where: 'id = ?', whereArgs: [id], limit: 1);
      if (rows.isEmpty) return 0;
      await _ensureCaseActive(txn, rows.first['case_id'] as int);
      final deleted = await txn.delete(tableWitnesses, where: 'id = ?', whereArgs: [id]);
      if (deleted > 0) {
        await AuditTrailService.append(txn, eventType: 'witness.deleted', entityType: 'witness', entityId: '$id');
      }
      return deleted;
    });
  }

  Future<List<WitnessItem>> getWitnesses(int caseId) async {
    final db = await database;
    final rows = await db.query(tableWitnesses, where: 'case_id = ?', whereArgs: [caseId], orderBy: 'id ASC');
    return rows.map(WitnessItem.fromMap).toList();
  }

  // Attachment CRUD
  Future<int> addAttachment(AttachmentItem item) async {
    final db = await database;
    if (item.storageKind == 'vault' &&
        !await AttachmentVaultService.instance.isAvailableVaultFile(item.filePath)) {
      throw StateError('Encrypted attachment सत्यापित नहीं हुआ; रिकॉर्ड नहीं जोड़ा गया।');
    }
    return db.transaction((txn) async {
      await _ensureCaseActive(txn, item.caseId);
      final id = await txn.insert(tableAttachments, item.toMap()..remove('id'));
      await _consumePendingVaultAttachment(txn, item, item.caseId);
      await AuditTrailService.append(txn, eventType: 'attachment.created', entityType: 'attachment',
        entityId: '$id', details: {'case_id': item.caseId});
      return id;
    });
  }

  Future<int> deleteAttachment(int id) async {
    final db = await database;
    final deleted = await db.transaction((txn) async {
      final rows = await txn.query(
        tableAttachments,
        columns: ['case_id', 'file_path', 'storage_kind'],
        where: 'id = ?',
        whereArgs: [id],
        limit: 1,
      );
      if (rows.isEmpty) return 0;
      await _ensureCaseActive(txn, rows.first['case_id'] as int);
      await _queueAttachmentFileDeletions(txn, rows);
      final deleted = await txn.delete(tableAttachments, where: 'id = ?', whereArgs: [id]);
      if (deleted > 0) {
        await AuditTrailService.append(txn, eventType: 'attachment.deleted', entityType: 'attachment', entityId: '$id');
      }
      return deleted;
    });
    await processPendingAttachmentFileDeletions();
    return deleted;
  }

  Future<int> renameAttachment(int id, String fileName, String filePath) async {
    final db = await database;
    return db.transaction((txn) async {
      final rows = await txn.query(tableAttachments, columns: ['case_id'], where: 'id = ?', whereArgs: [id], limit: 1);
      if (rows.isEmpty) return 0;
      await _ensureCaseActive(txn, rows.first['case_id'] as int);
      final changed = await txn.update(
        tableAttachments, {'file_name': fileName, 'file_path': filePath},
        where: 'id = ?', whereArgs: [id],
      );
      if (changed > 0) {
        await AuditTrailService.append(txn, eventType: 'attachment.renamed',
          entityType: 'attachment', entityId: '$id');
      }
      return changed;
    });
  }

  Future<List<AttachmentItem>> getAttachments(int caseId) async {
    final db = await database;
    final rows = await db.query(tableAttachments, where: 'case_id = ?', whereArgs: [caseId], orderBy: 'id DESC');
    return rows.map(AttachmentItem.fromMap).toList();
  }

  Future<List<CaseModel>> _getLifecycleCases({required String where, String? query, bool ascending = true}) async {
    final db = await database;
    final clauses = <String>[where];
    final args = <Object?>[];
    if (query != null && query.trim().isNotEmpty) {
      final like = '%${query.trim()}%';
      clauses.add('(mukadma_no LIKE ? OR crime_no LIKE ? OR sections LIKE ? OR parties LIKE ? OR prosecution_officer LIKE ? OR remarks LIKE ? OR EXISTS (SELECT 1 FROM $tableAccused a WHERE a.case_id = $tableCases.id AND a.name LIKE ?) OR EXISTS (SELECT 1 FROM $tableWitnesses w WHERE w.case_id = $tableCases.id AND w.name LIKE ?))');
      args.addAll([like, like, like, like, like, like, like, like]);
    }
    final rows = await db.query(tableCases, where: clauses.join(' AND '),
      whereArgs: args.isEmpty ? null : args, orderBy: 'next_date ${ascending ? 'ASC' : 'DESC'}, id DESC');
    return rows.map(CaseModel.fromMap).toList();
  }

  Future<List<CaseModel>> getArchivedCases({String? query, bool ascending = true}) =>
      _getLifecycleCases(where: 'archived_at_utc IS NOT NULL AND deleted_at_utc IS NULL',
        query: query, ascending: ascending);

  Future<List<CaseModel>> getDeletedCases({String? query, bool ascending = true}) =>
      _getLifecycleCases(where: 'deleted_at_utc IS NOT NULL', query: query, ascending: ascending);

  Future<int> getArchivedCaseCount() async {
    final db = await database;
    return Sqflite.firstIntValue(await db.rawQuery(
      'SELECT COUNT(*) FROM $tableCases WHERE archived_at_utc IS NOT NULL AND deleted_at_utc IS NULL')) ?? 0;
  }

  Future<int> getDeletedCaseCount() async {
    final db = await database;
    return Sqflite.firstIntValue(await db.rawQuery(
      'SELECT COUNT(*) FROM $tableCases WHERE deleted_at_utc IS NOT NULL')) ?? 0;
  }

  Future<List<CaseModel>> getFilteredCases({
    String? query, String? dateFrom, String? dateTo, bool overdueOnly = false,
    String? courtName, String? caseStage, String? fileCategory,
    String? custodyStatus, String? disposalStatus, String? summonStatus,
    int? year, bool ascending = true,
  }) async {
    final db = await database;
    final where = <String>['archived_at_utc IS NULL', 'deleted_at_utc IS NULL'];
    final args = <Object?>[];

    if (overdueOnly) {
      where.add("date(next_date) = next_date AND next_date < ? AND disposal_status = 'लंबित' AND COALESCE(NULLIF(TRIM(pairvi_done_date), ''), '') < next_date");
      args.add(AppConstants.todayYmd());
    } else {
      // Date-bounded register lists use the same valid ISO-date rule as the dashboard.
      if ((dateFrom != null && dateFrom.isNotEmpty) ||
          (dateTo != null && dateTo.isNotEmpty)) {
        where.add('date(next_date) = next_date');
      }
      if (dateFrom != null && dateFrom.isNotEmpty) { where.add('next_date >= ?'); args.add(dateFrom); }
      if (dateTo != null && dateTo.isNotEmpty) { where.add('next_date <= ?'); args.add(dateTo); }
    }
    if (courtName != null && courtName.isNotEmpty) { where.add('court_name = ?'); args.add(courtName); }
    if (caseStage != null && caseStage.isNotEmpty) { where.add('case_stage = ?'); args.add(caseStage); }
    if (fileCategory != null && fileCategory.isNotEmpty) { where.add('file_category = ?'); args.add(fileCategory); }
    if (custodyStatus != null && custodyStatus.isNotEmpty) { where.add('custody_status = ?'); args.add(custodyStatus); }
    if (disposalStatus != null && disposalStatus.isNotEmpty) { where.add('disposal_status = ?'); args.add(disposalStatus); }
    if (summonStatus != null && summonStatus.isNotEmpty) {
      where.add("COALESCE(NULLIF(TRIM(summon_status), ''), 'अनिर्दिष्ट') = ?");
      args.add(summonStatus);
    }
    if (year != null) { where.add('year = ?'); args.add(year); }
    if (query != null && query.trim().isNotEmpty) {
      final like = '%${query.trim()}%';
      where.add('(mukadma_no LIKE ? OR crime_no LIKE ? OR sections LIKE ? OR parties LIKE ? OR prosecution_officer LIKE ? OR remarks LIKE ? OR EXISTS (SELECT 1 FROM $tableAccused a WHERE a.case_id = $tableCases.id AND a.name LIKE ?) OR EXISTS (SELECT 1 FROM $tableWitnesses w WHERE w.case_id = $tableCases.id AND w.name LIKE ?))');
      args.addAll([like, like, like, like, like, like, like, like]);
    }

    final rows = await db.query(
      tableCases,
      where: where.isEmpty ? null : where.join(' AND '),
      whereArgs: args.isEmpty ? null : args,
      orderBy: 'next_date ${ascending ? 'ASC' : 'DESC'}, id DESC',
    );
    return rows.map(CaseModel.fromMap).toList();
  }

  Future<int> addPairviTask({
    required String title,
    required String priority,
    required String dueDate,
    String? reminderAtUtc,
  }) async {
    final cleanTitle = title.trim();
    if (cleanTitle.isEmpty || cleanTitle.length > 120) {
      throw ArgumentError('कार्य का नाम 1 से 120 अक्षरों के बीच होना चाहिए।');
    }
    if (!const {'high', 'normal', 'low'}.contains(priority)) {
      throw ArgumentError('कार्य की प्राथमिकता अमान्य है।');
    }
    if (!_isValidYmd(dueDate)) {
      throw ArgumentError('कार्य की नियत तारीख़ अमान्य है।');
    }
    if (reminderAtUtc != null &&
        (DateTime.tryParse(reminderAtUtc) == null ||
            !DateTime.parse(reminderAtUtc).isUtc)) {
      throw ArgumentError('रिमाइंडर का समय UTC प्रारूप में होना चाहिए।');
    }

    final db = await database;
    final now = DateTime.now().toUtc().toIso8601String();
    return db.transaction((txn) async {
      final id = await txn.insert(tablePairviTasks, {
        'title': cleanTitle,
        'priority': priority,
        'due_date': dueDate,
        'is_done': 0,
        'reminder_at_utc': reminderAtUtc,
        'created_at_utc': now,
        'updated_at_utc': now,
      });
      await AuditTrailService.append(
        txn,
        eventType: 'task.created',
        entityType: 'task',
        entityId: '$id',
        details: {'priority': priority, 'reminder_enabled': reminderAtUtc != null},
      );
      return id;
    });
  }

  Future<int> updatePairviTask({
    required int id,
    required String title,
    required String priority,
    required String dueDate,
    String? reminderAtUtc,
  }) async {
    final cleanTitle = title.trim();
    if (id <= 0 || cleanTitle.isEmpty || cleanTitle.length > 120) {
      throw ArgumentError('कार्य विवरण अमान्य है।');
    }
    if (!const {'high', 'normal', 'low'}.contains(priority)) {
      throw ArgumentError('कार्य की प्राथमिकता अमान्य है।');
    }
    if (!_isValidYmd(dueDate)) {
      throw ArgumentError('कार्य की नियत तारीख़ अमान्य है।');
    }
    if (reminderAtUtc != null &&
        (DateTime.tryParse(reminderAtUtc) == null ||
            !DateTime.parse(reminderAtUtc).isUtc)) {
      throw ArgumentError('रिमाइंडर का समय UTC प्रारूप में होना चाहिए।');
    }

    final db = await database;
    return db.transaction((txn) async {
      final changed = await txn.update(
        tablePairviTasks,
        {
          'title': cleanTitle,
          'priority': priority,
          'due_date': dueDate,
          'reminder_at_utc': reminderAtUtc,
          'updated_at_utc': DateTime.now().toUtc().toIso8601String(),
        },
        where: 'id = ?',
        whereArgs: [id],
      );
      if (changed > 0) {
        await AuditTrailService.append(
          txn,
          eventType: 'task.updated',
          entityType: 'task',
          entityId: '$id',
          details: {'priority': priority, 'reminder_enabled': reminderAtUtc != null},
        );
      }
      return changed;
    });
  }

  Future<int> setPairviTaskDone(int id, bool isDone) async {
    final db = await database;
    return db.transaction((txn) async {
      final changed = await txn.update(
        tablePairviTasks,
        {
          'is_done': isDone ? 1 : 0,
          'updated_at_utc': DateTime.now().toUtc().toIso8601String(),
        },
        where: 'id = ?',
        whereArgs: [id],
      );
      if (changed > 0) {
        await AuditTrailService.append(
          txn,
          eventType: isDone ? 'task.completed' : 'task.reopened',
          entityType: 'task',
          entityId: '$id',
        );
      }
      return changed;
    });
  }

  Future<int> deletePairviTask(int id) async {
    final db = await database;
    return db.transaction((txn) async {
      final deleted = await txn.delete(
        tablePairviTasks,
        where: 'id = ?',
        whereArgs: [id],
      );
      if (deleted > 0) {
        await AuditTrailService.append(
          txn,
          eventType: 'task.deleted',
          entityType: 'task',
          entityId: '$id',
        );
      }
      return deleted;
    });
  }

  Future<List<PairviTask>> getPairviTasks({
    int limit = 40,
    int offset = 0,
  }) async {
    final db = await database;
    final safeLimit = limit.clamp(1, 500).toInt();
    final safeOffset = offset < 0 ? 0 : offset;
    final rows = await db.query(
      tablePairviTasks,
      orderBy: "is_done ASC, CASE priority WHEN 'high' THEN 0 WHEN 'normal' THEN 1 ELSE 2 END, due_date ASC, id DESC",
      limit: safeLimit,
      offset: safeOffset,
    );
    return rows.map(PairviTask.fromMap).toList();
  }

  bool _isValidYmd(String value) {
    if (!RegExp(r'^\d{4}-\d{2}-\d{2}$').hasMatch(value)) return false;
    final parsed = DateTime.tryParse(value);
    return parsed != null && AppConstants.toYmd(parsed) == value;
  }

  Future<DashboardSummary> getDashboardSummary() async {
    final db = await database;
    final today = AppConstants.todayYmd();
    final weekEnd = AppConstants.addDaysYmd(7);

    // Keep all dashboard headline counts in one aggregate query so the
    // displayed totals use the same database snapshot and predicates.
    final aggregate = await db.rawQuery('''
      SELECT
        COUNT(*) AS total_count,
        SUM(CASE
          WHEN disposal_status = 'लंबित'
            AND date(next_date) = next_date
            AND next_date < ?
            AND COALESCE(NULLIF(TRIM(pairvi_done_date), ''), '') < next_date
          THEN 1 ELSE 0 END) AS overdue_count,
        SUM(CASE
          WHEN disposal_status NOT IN ('लंबित', 'सज़ा (Conviction)', 'दोषमुक्ति (Acquittal)', 'अन्य निस्तारण')
            OR disposal_status IS NULL OR TRIM(disposal_status) = ''
          THEN 1 ELSE 0 END) AS unknown_status_count,
        SUM(CASE
          WHEN next_date IS NULL OR TRIM(next_date) = ''
            OR date(next_date) IS NULL OR date(next_date) != next_date
          THEN 1 ELSE 0 END) AS unknown_date_count,
        SUM(CASE
          WHEN disposal_status = 'लंबित' AND date(next_date) = next_date AND next_date = ?
          THEN 1 ELSE 0 END) AS today_count,
        SUM(CASE
          WHEN disposal_status = 'लंबित' AND date(next_date) = next_date AND next_date > ? AND next_date <= ?
          THEN 1 ELSE 0 END) AS next7_count
      FROM $tableCases
      WHERE archived_at_utc IS NULL AND deleted_at_utc IS NULL
    ''', [today, today, today, weekEnd]);
    final counts = aggregate.single;

    final todayRows = await db.query(
      tableCases,
      where: "archived_at_utc IS NULL AND deleted_at_utc IS NULL AND date(next_date) = next_date AND next_date = ? AND disposal_status = 'लंबित'",
      whereArgs: [today],
      orderBy: 'court_name ASC, id DESC',
    );
    final upcomingRows = await db.query(
      tableCases,
      where: "archived_at_utc IS NULL AND deleted_at_utc IS NULL AND date(next_date) = next_date AND next_date > ? AND next_date <= ? AND disposal_status = 'लंबित'",
      whereArgs: [today, weekEnd],
      orderBy: 'next_date ASC, court_name ASC, id DESC',
    );

    int count(String key) => (counts[key] as num?)?.toInt() ?? 0;
    return DashboardSummary(
      totalCount: count('total_count'),
      todayCount: count('today_count'),
      next7DaysCount: count('next7_count'),
      overdueCount: count('overdue_count'),
      unknownStatusCount: count('unknown_status_count'),
      unknownDateCount: count('unknown_date_count'),
      todayCases: todayRows.map(CaseModel.fromMap).toList(),
      upcomingCases: upcomingRows.map(CaseModel.fromMap).toList(),
    );
  }

  Future<List<StatItem>> getGroupedCounts(String column) async {
    const allowed = {
      'court_name', 'year', 'case_stage', 'file_category',
      'disposal_status', 'custody_status', 'summon_status',
      'prosecution_officer', 'suchna_tag',
    };
    if (!allowed.contains(column)) return [];
    try {
      final db = await database;
      final labelExpr = column == 'year'
          ? 'CAST(year AS TEXT)'
          : "COALESCE(NULLIF(TRIM($column), ''), 'अनिर्दिष्ट')";
      final orderBy = column == 'year' ? 'year DESC' : 'total DESC';
      final rows = await db.rawQuery(
        'SELECT $labelExpr AS label, COUNT(*) AS total FROM $tableCases WHERE archived_at_utc IS NULL AND deleted_at_utc IS NULL GROUP BY $labelExpr ORDER BY $orderBy',
      );
      return rows
          .map((r) => StatItem(label: '${r['label'] ?? 'अनिर्दिष्ट'}', count: (r['total'] as int?) ?? 0))
          .toList();
    } catch (_) {
      return [];
    }
  }

  Future<List<int>> getDistinctYears() async {
    final db = await database;
    final rows = await db.rawQuery('SELECT DISTINCT year FROM $tableCases WHERE archived_at_utc IS NULL AND deleted_at_utc IS NULL ORDER BY year DESC');
    return rows.map((r) => (r['year'] as int?) ?? 0).where((y) => y > 0).toList();
  }

  Future<void> insertSampleCases() async {
    final today = AppConstants.todayYmd();
    final samples = [
      CaseModel(
        mukadmaNo: '142/2025', crimeNo: '218/2024', year: 2024,
        sections: '103(1), 3(5) BNS', parties: 'राज्य बनाम राजेश कुमार आदि',
        courtName: 'ASJ', caseStage: 'साक्ष्य', nextDate: today,
        prosecutionOfficer: 'श्री अनिल मिश्रा (DGC)', fileCategory: 'Operation Conviction',
        custodyStatus: 'जेल में', remarks: 'गवाह PW-2 को समन तामील कराया गया।',
      ),
      CaseModel(
        mukadmaNo: '89/2025', crimeNo: '104/2025', year: 2025,
        sections: '65(1) BNS व 5/6 POCSO Act', parties: 'राज्य बनाम सोनू उर्फ़ दीपक',
        courtName: 'POCSO', caseStage: 'बहस', nextDate: today,
        prosecutionOfficer: 'श्रीमती कविता शर्मा (ADGC)', fileCategory: 'Operation Conviction',
        custodyStatus: 'जेल में', remarks: 'अंतिम बहस हेतु नियत।',
      ),
      CaseModel(
        mukadmaNo: '225/2024', crimeNo: '176/2024', year: 2024,
        sections: '376, 506 IPC', parties: 'राज्य बनाम अजय पाल',
        courtName: 'FTC', caseStage: 'निर्णय', nextDate: AppConstants.addDaysYmd(5),
        prosecutionOfficer: 'श्री प्रदीप दुबे (ADGC)', fileCategory: 'Operation Conviction',
        custodyStatus: 'जेल में', disposalStatus: 'सज़ा (Conviction)',
        disposalNote: '10 वर्ष कठोर कारावास व ₹50,000 अर्थदंड',
        remarks: 'दोषसिद्ध।',
      ),
    ];
    for (final s in samples) {
      await insertCase(s);
    }
  }
}
).hasMatch(vaultId)) {
      throw ArgumentError('अटैचमेंट पहचान अमान्य है।');
    }
    final db = await database;
    final changed = await db.update(
      tableAttachmentWriteJournal,
      {'status': 'discard_pending'},
      where: 'vault_id = ?',
      whereArgs: [vaultId],
    );
    if (changed == 0) return;
    await reconcilePendingAttachmentFileOperations();
  }

  Future<void> commitStagedAttachmentJournal(
    DatabaseExecutor txn, {
    required String vaultId,
    required String filePath,
    required String fileName,
    required String fileType,
    required int caseId,
  }) async {
    final rows = await txn.query(
      tableAttachmentWriteJournal,
      where: 'vault_id = ?',
      whereArgs: [vaultId],
      limit: 1,
    );
    if (rows.length != 1) {
      throw StateError('अटैचमेंट का recovery journal नहीं मिला।');
    }
    final row = rows.first;
    if (row['status'] != 'ready' || row['file_path'] != filePath ||
        row['file_name'] != fileName || row['file_type'] != fileType ||
        row['case_id'] != null && row['case_id'] != caseId) {
      throw StateError('अटैचमेंट metadata और recovery journal मेल नहीं खाते।');
    }
    final removed = await txn.delete(
      tableAttachmentWriteJournal,
      where: 'vault_id = ? AND status = ?',
      whereArgs: [vaultId, 'ready'],
    );
    if (removed != 1) throw StateError('अटैचमेंट journal commit नहीं हुआ।');
  }

  Future<void> _consumePendingVaultAttachment(
    DatabaseExecutor txn,
    AttachmentItem item,
    int caseId,
  ) async {
    if (item.storageKind != 'vault') return;
    final vaultId = item.vaultId;
    if (vaultId == null || !RegExp(r'^[a-f0-9]{32}    final cleanReason = reason.trim();
    if (id <= 0 || cleanReason.isEmpty || cleanReason.length > 1000) throw ArgumentError('आर्काइव करने का कारण लिखें।');
    final db = await database;
    return db.transaction((txn) async {
      final rows = await txn.query(tableCases, columns: ['disposal_status', 'archived_at_utc', 'deleted_at_utc'],
        where: 'id = ?', whereArgs: [id], limit: 1);
      if (rows.isEmpty) throw StateError('मुकदमा रिकॉर्ड नहीं मिला।');
      final row = rows.first;
      final status = (row['disposal_status'] ?? '').toString();
      if (row['deleted_at_utc'] != null || row['archived_at_utc'] != null) throw StateError('मुकदमा पहले से आर्काइव या रीसायकल बिन में है।');
      if (!AppConstants.disposalOptions.contains(status) || status == 'लंबित') throw StateError('केवल निस्तारित मुकदमा आर्काइव किया जा सकता है।');
      final changed = await txn.update(tableCases, {'archived_at_utc': DateTime.now().toUtc().toIso8601String()},
        where: 'id = ? AND archived_at_utc IS NULL AND deleted_at_utc IS NULL', whereArgs: [id]);
      if (changed != 1) throw StateError('आर्काइव स्थिति सुरक्षित नहीं हुई।');
      await AuditTrailService.append(txn, eventType: 'case.archived', entityType: 'case',
        entityId: '$id', details: {'reason': cleanReason, 'disposal_status': status});
      return changed;
    });
  }

  Future<int> unarchiveCase(int id, {required String reason}) async {
    final cleanReason = reason.trim();
    if (id <= 0 || cleanReason.isEmpty || cleanReason.length > 1000) throw ArgumentError('आर्काइव से वापस लाने का कारण लिखें।');
    final db = await database;
    return db.transaction((txn) async {
      final rows = await txn.query(tableCases, columns: ['archived_at_utc', 'deleted_at_utc'], where: 'id = ?', whereArgs: [id], limit: 1);
      if (rows.isEmpty || rows.first['archived_at_utc'] == null) throw StateError('आर्काइव मुकदमा नहीं मिला।');
      if (rows.first['deleted_at_utc'] != null) throw StateError('रीसायकल बिन के मुकदमे को पहले Restore करें।');
      final changed = await txn.update(tableCases, {'archived_at_utc': null},
        where: 'id = ? AND archived_at_utc IS NOT NULL AND deleted_at_utc IS NULL', whereArgs: [id]);
      if (changed == 1) {
        await AuditTrailService.append(txn, eventType: 'case.unarchived', entityType: 'case',
          entityId: '$id', details: {'reason': cleanReason});
      }
      return changed;
    });
  }

  /// Reversible delete: preserve the case ID and every related record/file.
  Future<int> deleteCase(int id, {required String reason}) async {
    final cleanReason = reason.trim();
    if (id <= 0 || cleanReason.isEmpty || cleanReason.length > 1000) throw ArgumentError('हटाने का कारण लिखें।');
    final db = await database;
    return db.transaction((txn) async {
      final rows = await txn.query(tableCases, columns: ['deleted_at_utc'], where: 'id = ?', whereArgs: [id], limit: 1);
      if (rows.isEmpty) throw StateError('मुकदमा रिकॉर्ड नहीं मिला।');
      if (rows.first['deleted_at_utc'] != null) throw StateError('मुकदमा पहले से रीसायकल बिन में है।');
      final changed = await txn.update(tableCases, {'deleted_at_utc': DateTime.now().toUtc().toIso8601String()},
        where: 'id = ? AND deleted_at_utc IS NULL', whereArgs: [id]);
      if (changed != 1) throw StateError('मुकदमा रीसायकल बिन में नहीं भेजा जा सका।');
      await AuditTrailService.append(txn, eventType: 'case.deleted', entityType: 'case', entityId: '$id',
        details: {'reason': cleanReason});
      return changed;
    });
  }

  Future<int> restoreCase(int id, {required String reason}) async {
    final cleanReason = reason.trim();
    if (id <= 0 || cleanReason.isEmpty || cleanReason.length > 1000) throw ArgumentError('Restore करने का कारण लिखें।');
    final db = await database;
    return db.transaction((txn) async {
      final rows = await txn.query(tableCases, where: 'id = ?', whereArgs: [id], limit: 1);
      if (rows.isEmpty || rows.first['deleted_at_utc'] == null) throw StateError('रीसायकल बिन का मुकदमा नहीं मिला।');
      final item = CaseModel.fromMap(Map<String, dynamic>.from(rows.first));
      await _rejectDuplicate(txn, item);
      final changed = await txn.update(tableCases, {'deleted_at_utc': null},
        where: 'id = ? AND deleted_at_utc IS NOT NULL', whereArgs: [id]);
      if (changed != 1) throw StateError('मुकदमा Restore नहीं हो सका।');
      await AuditTrailService.append(txn, eventType: 'case.restored', entityType: 'case', entityId: '$id',
        details: {'reason': cleanReason});
      return changed;
    });
  }

  /// Permanent purge is recycle-bin-only and needs typed confirmation plus reason.
  Future<int> purgeCase(int id, {required String confirmationPhrase, required String reason}) async {
    final cleanReason = reason.trim();
    if (confirmationPhrase != 'PERMANENTLY DELETE') throw ArgumentError('स्थायी हटाने की पुष्टि सही नहीं है।');
    if (id <= 0 || cleanReason.isEmpty || cleanReason.length > 1000) throw ArgumentError('स्थायी हटाने का कारण लिखें।');
    final db = await database;
    final purged = await db.transaction((txn) async {
      final rows = await txn.query(tableCases, where: 'id = ? AND deleted_at_utc IS NOT NULL', whereArgs: [id], limit: 1);
      if (rows.isEmpty) throw StateError('स्थायी रूप से हटाने के लिए रिकॉर्ड रीसायकल बिन में होना चाहिए।');
      final attachments = await txn.query(tableAttachments, columns: ['file_path', 'storage_kind'], where: 'case_id = ?', whereArgs: [id]);
      final counts = <String, int>{
        'hearing_count': Sqflite.firstIntValue(await txn.rawQuery('SELECT COUNT(*) FROM $tableHistory WHERE case_id = ?', [id])) ?? 0,
        'witness_count': Sqflite.firstIntValue(await txn.rawQuery('SELECT COUNT(*) FROM $tableWitnesses WHERE case_id = ?', [id])) ?? 0,
        'accused_count': Sqflite.firstIntValue(await txn.rawQuery('SELECT COUNT(*) FROM $tableAccused WHERE case_id = ?', [id])) ?? 0,
        'checklist_count': Sqflite.firstIntValue(await txn.rawQuery('SELECT COUNT(*) FROM $tableCaseChecklistItems WHERE case_id = ?', [id])) ?? 0,
        'related_case_count': Sqflite.firstIntValue(await txn.rawQuery('SELECT COUNT(*) FROM $tableRelatedCases WHERE case_id = ? OR related_case_id = ?', [id, id])) ?? 0,
      };
      await AuditTrailService.append(txn, eventType: 'case.purged', entityType: 'case', entityId: '$id',
        details: {'reason': cleanReason, 'attachment_count': attachments.length, ...counts});
      await _queueAttachmentFileDeletions(txn, attachments);
      // Remove both incoming and outgoing links before physically deleting the case.
      await txn.delete(tableRelatedCases, where: 'case_id = ? OR related_case_id = ?', whereArgs: [id, id]);
      await txn.delete(tableHistory, where: 'case_id = ?', whereArgs: [id]);
      await txn.delete(tableCaseChecklistItems, where: 'case_id = ?', whereArgs: [id]);
      await txn.delete(tableWitnesses, where: 'case_id = ?', whereArgs: [id]);
      await txn.delete(tableAccused, where: 'case_id = ?', whereArgs: [id]);
      await txn.delete(tableAttachments, where: 'case_id = ?', whereArgs: [id]);
      final deleted = await txn.delete(tableCases, where: 'id = ?', whereArgs: [id]);
      if (deleted != 1) throw StateError('रिकॉर्ड स्थायी रूप से हटाया नहीं जा सका।');
      return deleted;
    });
    await processPendingAttachmentFileDeletions();
    return purged;
  }

  /// Legacy bulk delete now moves every record to the reversible recycle bin.
  Future<void> deleteAllCases({String reason = 'Bulk register delete'}) async {
    final cleanReason = reason.trim();
    if (cleanReason.isEmpty || cleanReason.length > 1000) throw ArgumentError('सभी मुकदमों को हटाने का कारण लिखें।');
    final db = await database;
    await db.transaction((txn) async {
      final count = Sqflite.firstIntValue(await txn.rawQuery('SELECT COUNT(*) FROM $tableCases WHERE deleted_at_utc IS NULL')) ?? 0;
      if (count == 0) return;
      await txn.update(tableCases, {'deleted_at_utc': DateTime.now().toUtc().toIso8601String()}, where: 'deleted_at_utc IS NULL');
      await AuditTrailService.append(txn, eventType: 'case.deleted_all', entityType: 'register',
        details: {'case_count': count, 'reason': cleanReason});
    });
  }

  /// Returns a consistent snapshot of every user-data table for a full backup.
  Future<Map<String, List<Map<String, Object?>>>> exportBackupTables() async {
    final db = await database;
    return db.transaction((txn) async {
      await AuditTrailService.append(txn, eventType: 'backup.export', entityType: 'backup',
        details: const {'format': 'database_snapshot'});
      final cases = await txn.query(tableCases, orderBy: 'id ASC');
      final accused = await txn.query(tableAccused, orderBy: 'id ASC');
      final witnesses = await txn.query(tableWitnesses, orderBy: 'id ASC');
      final history = await txn.query(tableHistory, orderBy: 'id ASC');
      final attachments = await txn.query(tableAttachments, orderBy: 'id ASC');
      final pairviTasks = await txn.query(tablePairviTasks, orderBy: 'id ASC');
      final relatedCases = await txn.query(tableRelatedCases, orderBy: 'case_id ASC, related_case_id ASC');
      return {
        'cases': cases,
        'case_related_cases': relatedCases,
        'accused': accused,
        'witnesses': witnesses,
        'hearing_history': history,
        'attachments': attachments,
        'pairvi_tasks': pairviTasks,
        AuditTrailService.tableName: await txn.query(
          AuditTrailService.tableName,
          orderBy: 'id ASC',
        ),
      };
    });
  }

  Future<List<String>> getAllAttachmentPaths() async {
    final db = await database;
    final rows = await db.query(tableAttachments, columns: ['file_path']);
    return rows.map((row) => (row['file_path'] ?? '').toString())
        .where((path) => path.isNotEmpty).toList();
  }

  /// Replaces all user data atomically. Attachment paths are mapped to files
  /// already copied and verified in the app's private documents directory.
  Future<void> restoreBackupTables(
    Map<String, dynamic> data,
    Map<String, String> restoredAttachmentPaths,
  ) async {
    final db = await database;
    List<Map<String, Object?>> rows(String key) {
      final value = data[key];
      if (value is! List) throw FormatException('बैकअप में $key सूची उपलब्ध नहीं है');
      return value.map((row) {
        if (row is! Map) throw FormatException('बैकअप में $key का रिकॉर्ड अमान्य है');
        return Map<String, Object?>.from(row);
      }).toList();
    }

    final cases = rows('cases');
    final accused = rows('accused');
    final witnesses = rows('witnesses');
    final history = rows('hearing_history');
    final attachments = rows('attachments');
    final pairviTasks = data['pairvi_tasks'] == null
        ? <Map<String, Object?>>[]
        : rows('pairvi_tasks');
    final caseChecklistItems = data['case_checklist_items'] == null
        ? <Map<String, Object?>>[]
        : rows('case_checklist_items');
    final relatedCases = data['case_related_cases'] == null
        ? <Map<String, Object?>>[]
        : rows('case_related_cases');

    await db.transaction((txn) async {
      await txn.delete(tablePairviTasks);
      await txn.delete(tableRelatedCases);
      await txn.delete(tableCaseChecklistItems);
      await txn.delete(tableAttachments);
      await txn.delete(tableHistory);
      await txn.delete(tableWitnesses);
      await txn.delete(tableAccused);
      await txn.delete(tableCases);

      Future<void> insertRows(String table, List<Map<String, Object?>> values) async {
        for (final row in values) {
          await txn.insert(table, row, conflictAlgorithm: ConflictAlgorithm.abort);
        }
      }

      await insertRows(tableCases, cases);
      await insertRows(tableRelatedCases, relatedCases);
      await insertRows(tableAccused, accused);
      await insertRows(tableWitnesses, witnesses);
      await insertRows(tableHistory, history);
      await insertRows(tablePairviTasks, pairviTasks);
      await insertRows(tableCaseChecklistItems, caseChecklistItems);

      for (final row in attachments) {
        final archivePath = (row['file_path'] ?? '').toString();
        final localPath = restoredAttachmentPaths[archivePath];
        if (localPath == null) {
          throw const FormatException('बैकअप की अटैचमेंट फ़ाइल उपलब्ध नहीं है');
        }
        row['file_path'] = localPath;
        await txn.insert(tableAttachments, row, conflictAlgorithm: ConflictAlgorithm.abort);
      }
      await AuditTrailService.append(txn, eventType: 'backup.restored', entityType: 'backup',
        details: {'case_count': cases.length});
    });
  }

  // CSV contains case rows only. Never delete related records during CSV import.
  Future<int> importCases(List<CaseModel> items) async {
    final db = await database;
    return db.transaction((txn) async {
      int count = 0;
      for (final item in items) {
        await _rejectDuplicate(txn, item);
        final map = item.toMap()..remove('id');
        final caseId = await txn.insert(
          tableCases,
          map,
          conflictAlgorithm: ConflictAlgorithm.abort,
        );
        await AuditTrailService.append(
          txn,
          eventType: 'case.imported',
          entityType: 'case',
          entityId: '$caseId',
          details: const {'source': 'csv'},
        );
        count++;
      }
      return count;
    });
  }

  // Hearing History CRUD
  Future<int> addHearingHistory(HearingHistoryItem item) async {
    final db = await database;
    return db.transaction((txn) async {
      await _ensureCaseActive(txn, item.caseId);
      final id = await txn.insert(tableHistory, item.toMap()..remove('id'));
      await AuditTrailService.append(txn, eventType: 'hearing.created', entityType: 'hearing',
        entityId: '$id', details: {'case_id': item.caseId});
      return id;
    });
  }

  Future<void> addHearingEntryAndUpdateCase(HearingHistoryItem item, {required String nextDate, required String caseStage}) async {
    final db = await database;
    await db.transaction((txn) async {
      await _ensureCaseActive(txn, item.caseId);
      await txn.insert(tableHistory, item.toMap()..remove('id'));
      final updated = await txn.update(tableCases, {'next_date': nextDate, 'case_stage': caseStage}, where: 'id = ?', whereArgs: [item.caseId]);
      if (updated != 1) throw StateError('मुकदमा रिकॉर्ड नहीं मिला; कार्यवाही सुरक्षित नहीं हुई');
      await AuditTrailService.append(txn, eventType: 'hearing.created', entityType: 'hearing',
        details: {'case_id': item.caseId});
    });
  }

  Future<List<HearingHistoryItem>> getHearingHistory(int caseId) async {
    final db = await database;
    final rows = await db.query(tableHistory, where: 'case_id = ?', whereArgs: [caseId], orderBy: 'hearing_date DESC, id DESC');
    return rows.map(HearingHistoryItem.fromMap).toList();
  }

  // Witness CRUD
  Future<void> replaceAccusedForCase(int caseId, List<AccusedItem> list) async {
    final db = await database;
    await db.transaction((txn) async {
      await _ensureCaseActive(txn, caseId);
      await txn.delete(tableAccused, where: 'case_id = ?', whereArgs: [caseId]);
      for (final a in list) {
        await txn.insert(tableAccused, a.toMap()..remove('id'));
      }
      await AuditTrailService.append(txn, eventType: 'accused.replaced', entityType: 'accused_group',
        entityId: '$caseId', details: {'count': list.length});
    });
  }

  Future<List<AccusedItem>> getAccused(int caseId) async {
    final db = await database;
    final rows = await db.query(tableAccused, where: 'case_id = ?', whereArgs: [caseId], orderBy: 'id ASC');
    return rows.map(AccusedItem.fromMap).toList();
  }

  Future<int> updateWitnessExamStatus(int id, String examStatus) async {
    final db = await database;
    return db.transaction((txn) async {
      final rows = await txn.query(tableWitnesses, columns: ['case_id'], where: 'id = ?', whereArgs: [id], limit: 1);
      if (rows.isEmpty) return 0;
      await _ensureCaseActive(txn, rows.first['case_id'] as int);
      final changed = await txn.update(tableWitnesses, {'exam_status': examStatus}, where: 'id = ?', whereArgs: [id]);
      if (changed > 0) {
        await AuditTrailService.append(txn, eventType: 'witness.updated', entityType: 'witness',
          entityId: '$id', details: const {'field': 'exam_status'});
      }
      return changed;
    });
  }

  Future<void> replaceWitnessesForCase(int caseId, List<WitnessItem> list) async {
    final db = await database;
    await db.transaction((txn) async {
      await _ensureCaseActive(txn, caseId);
      await txn.delete(tableWitnesses, where: 'case_id = ?', whereArgs: [caseId]);
      for (final w in list) {
        await txn.insert(tableWitnesses, w.toMap()..remove('id'));
      }
      await AuditTrailService.append(txn, eventType: 'witnesses.replaced', entityType: 'witness_group',
        entityId: '$caseId', details: {'count': list.length});
    });
  }

  Future<int> addWitness(WitnessItem item) async {
    final db = await database;
    return db.transaction((txn) async {
      await _ensureCaseActive(txn, item.caseId);
      final id = await txn.insert(tableWitnesses, item.toMap()..remove('id'));
      await AuditTrailService.append(txn, eventType: 'witness.created', entityType: 'witness',
        entityId: '$id', details: {'case_id': item.caseId});
      return id;
    });
  }

  Future<int> updateWitnessStatus(int id, String status) async {
    final db = await database;
    return db.transaction((txn) async {
      final rows = await txn.query(tableWitnesses, columns: ['case_id'], where: 'id = ?', whereArgs: [id], limit: 1);
      if (rows.isEmpty) return 0;
      await _ensureCaseActive(txn, rows.first['case_id'] as int);
      final changed = await txn.update(tableWitnesses, {'summon_status': status}, where: 'id = ?', whereArgs: [id]);
      if (changed > 0) {
        await AuditTrailService.append(txn, eventType: 'witness.updated', entityType: 'witness',
          entityId: '$id', details: const {'field': 'summon_status'});
      }
      return changed;
    });
  }

  Future<int> deleteWitness(int id) async {
    final db = await database;
    return db.transaction((txn) async {
      final rows = await txn.query(tableWitnesses, columns: ['case_id'], where: 'id = ?', whereArgs: [id], limit: 1);
      if (rows.isEmpty) return 0;
      await _ensureCaseActive(txn, rows.first['case_id'] as int);
      final deleted = await txn.delete(tableWitnesses, where: 'id = ?', whereArgs: [id]);
      if (deleted > 0) {
        await AuditTrailService.append(txn, eventType: 'witness.deleted', entityType: 'witness', entityId: '$id');
      }
      return deleted;
    });
  }

  Future<List<WitnessItem>> getWitnesses(int caseId) async {
    final db = await database;
    final rows = await db.query(tableWitnesses, where: 'case_id = ?', whereArgs: [caseId], orderBy: 'id ASC');
    return rows.map(WitnessItem.fromMap).toList();
  }

  // Attachment CRUD
  Future<int> addAttachment(AttachmentItem item) async {
    final db = await database;
    return db.transaction((txn) async {
      await _ensureCaseActive(txn, item.caseId);
      final id = await txn.insert(tableAttachments, item.toMap()..remove('id'));
      await AuditTrailService.append(txn, eventType: 'attachment.created', entityType: 'attachment',
        entityId: '$id', details: {'case_id': item.caseId});
      return id;
    });
  }

  Future<int> deleteAttachment(int id) async {
    final db = await database;
    final deleted = await db.transaction((txn) async {
      final rows = await txn.query(
        tableAttachments,
        columns: ['case_id', 'file_path', 'storage_kind'],
        where: 'id = ?',
        whereArgs: [id],
        limit: 1,
      );
      if (rows.isEmpty) return 0;
      await _ensureCaseActive(txn, rows.first['case_id'] as int);
      await _queueAttachmentFileDeletions(txn, rows);
      final deleted = await txn.delete(tableAttachments, where: 'id = ?', whereArgs: [id]);
      if (deleted > 0) {
        await AuditTrailService.append(txn, eventType: 'attachment.deleted', entityType: 'attachment', entityId: '$id');
      }
      return deleted;
    });
    await processPendingAttachmentFileDeletions();
    return deleted;
  }

  Future<int> renameAttachment(int id, String fileName, String filePath) async {
    final db = await database;
    return db.transaction((txn) async {
      final rows = await txn.query(tableAttachments, columns: ['case_id'], where: 'id = ?', whereArgs: [id], limit: 1);
      if (rows.isEmpty) return 0;
      await _ensureCaseActive(txn, rows.first['case_id'] as int);
      final changed = await txn.update(
        tableAttachments, {'file_name': fileName, 'file_path': filePath},
        where: 'id = ?', whereArgs: [id],
      );
      if (changed > 0) {
        await AuditTrailService.append(txn, eventType: 'attachment.renamed',
          entityType: 'attachment', entityId: '$id');
      }
      return changed;
    });
  }

  Future<List<AttachmentItem>> getAttachments(int caseId) async {
    final db = await database;
    final rows = await db.query(tableAttachments, where: 'case_id = ?', whereArgs: [caseId], orderBy: 'id DESC');
    return rows.map(AttachmentItem.fromMap).toList();
  }

  Future<List<CaseModel>> _getLifecycleCases({required String where, String? query, bool ascending = true}) async {
    final db = await database;
    final clauses = <String>[where];
    final args = <Object?>[];
    if (query != null && query.trim().isNotEmpty) {
      final like = '%${query.trim()}%';
      clauses.add('(mukadma_no LIKE ? OR crime_no LIKE ? OR sections LIKE ? OR parties LIKE ? OR prosecution_officer LIKE ? OR remarks LIKE ? OR EXISTS (SELECT 1 FROM $tableAccused a WHERE a.case_id = $tableCases.id AND a.name LIKE ?) OR EXISTS (SELECT 1 FROM $tableWitnesses w WHERE w.case_id = $tableCases.id AND w.name LIKE ?))');
      args.addAll([like, like, like, like, like, like, like, like]);
    }
    final rows = await db.query(tableCases, where: clauses.join(' AND '),
      whereArgs: args.isEmpty ? null : args, orderBy: 'next_date ${ascending ? 'ASC' : 'DESC'}, id DESC');
    return rows.map(CaseModel.fromMap).toList();
  }

  Future<List<CaseModel>> getArchivedCases({String? query, bool ascending = true}) =>
      _getLifecycleCases(where: 'archived_at_utc IS NOT NULL AND deleted_at_utc IS NULL',
        query: query, ascending: ascending);

  Future<List<CaseModel>> getDeletedCases({String? query, bool ascending = true}) =>
      _getLifecycleCases(where: 'deleted_at_utc IS NOT NULL', query: query, ascending: ascending);

  Future<int> getArchivedCaseCount() async {
    final db = await database;
    return Sqflite.firstIntValue(await db.rawQuery(
      'SELECT COUNT(*) FROM $tableCases WHERE archived_at_utc IS NOT NULL AND deleted_at_utc IS NULL')) ?? 0;
  }

  Future<int> getDeletedCaseCount() async {
    final db = await database;
    return Sqflite.firstIntValue(await db.rawQuery(
      'SELECT COUNT(*) FROM $tableCases WHERE deleted_at_utc IS NOT NULL')) ?? 0;
  }

  Future<List<CaseModel>> getFilteredCases({
    String? query, String? dateFrom, String? dateTo, bool overdueOnly = false,
    String? courtName, String? caseStage, String? fileCategory,
    String? custodyStatus, String? disposalStatus, String? summonStatus,
    int? year, bool ascending = true,
  }) async {
    final db = await database;
    final where = <String>['archived_at_utc IS NULL', 'deleted_at_utc IS NULL'];
    final args = <Object?>[];

    if (overdueOnly) {
      where.add("date(next_date) = next_date AND next_date < ? AND disposal_status = 'लंबित' AND COALESCE(NULLIF(TRIM(pairvi_done_date), ''), '') < next_date");
      args.add(AppConstants.todayYmd());
    } else {
      // Date-bounded register lists use the same valid ISO-date rule as the dashboard.
      if ((dateFrom != null && dateFrom.isNotEmpty) ||
          (dateTo != null && dateTo.isNotEmpty)) {
        where.add('date(next_date) = next_date');
      }
      if (dateFrom != null && dateFrom.isNotEmpty) { where.add('next_date >= ?'); args.add(dateFrom); }
      if (dateTo != null && dateTo.isNotEmpty) { where.add('next_date <= ?'); args.add(dateTo); }
    }
    if (courtName != null && courtName.isNotEmpty) { where.add('court_name = ?'); args.add(courtName); }
    if (caseStage != null && caseStage.isNotEmpty) { where.add('case_stage = ?'); args.add(caseStage); }
    if (fileCategory != null && fileCategory.isNotEmpty) { where.add('file_category = ?'); args.add(fileCategory); }
    if (custodyStatus != null && custodyStatus.isNotEmpty) { where.add('custody_status = ?'); args.add(custodyStatus); }
    if (disposalStatus != null && disposalStatus.isNotEmpty) { where.add('disposal_status = ?'); args.add(disposalStatus); }
    if (summonStatus != null && summonStatus.isNotEmpty) {
      where.add("COALESCE(NULLIF(TRIM(summon_status), ''), 'अनिर्दिष्ट') = ?");
      args.add(summonStatus);
    }
    if (year != null) { where.add('year = ?'); args.add(year); }
    if (query != null && query.trim().isNotEmpty) {
      final like = '%${query.trim()}%';
      where.add('(mukadma_no LIKE ? OR crime_no LIKE ? OR sections LIKE ? OR parties LIKE ? OR prosecution_officer LIKE ? OR remarks LIKE ? OR EXISTS (SELECT 1 FROM $tableAccused a WHERE a.case_id = $tableCases.id AND a.name LIKE ?) OR EXISTS (SELECT 1 FROM $tableWitnesses w WHERE w.case_id = $tableCases.id AND w.name LIKE ?))');
      args.addAll([like, like, like, like, like, like, like, like]);
    }

    final rows = await db.query(
      tableCases,
      where: where.isEmpty ? null : where.join(' AND '),
      whereArgs: args.isEmpty ? null : args,
      orderBy: 'next_date ${ascending ? 'ASC' : 'DESC'}, id DESC',
    );
    return rows.map(CaseModel.fromMap).toList();
  }

  Future<int> addPairviTask({
    required String title,
    required String priority,
    required String dueDate,
    String? reminderAtUtc,
  }) async {
    final cleanTitle = title.trim();
    if (cleanTitle.isEmpty || cleanTitle.length > 120) {
      throw ArgumentError('कार्य का नाम 1 से 120 अक्षरों के बीच होना चाहिए।');
    }
    if (!const {'high', 'normal', 'low'}.contains(priority)) {
      throw ArgumentError('कार्य की प्राथमिकता अमान्य है।');
    }
    if (!_isValidYmd(dueDate)) {
      throw ArgumentError('कार्य की नियत तारीख़ अमान्य है।');
    }
    if (reminderAtUtc != null &&
        (DateTime.tryParse(reminderAtUtc) == null ||
            !DateTime.parse(reminderAtUtc).isUtc)) {
      throw ArgumentError('रिमाइंडर का समय UTC प्रारूप में होना चाहिए।');
    }

    final db = await database;
    final now = DateTime.now().toUtc().toIso8601String();
    return db.transaction((txn) async {
      final id = await txn.insert(tablePairviTasks, {
        'title': cleanTitle,
        'priority': priority,
        'due_date': dueDate,
        'is_done': 0,
        'reminder_at_utc': reminderAtUtc,
        'created_at_utc': now,
        'updated_at_utc': now,
      });
      await AuditTrailService.append(
        txn,
        eventType: 'task.created',
        entityType: 'task',
        entityId: '$id',
        details: {'priority': priority, 'reminder_enabled': reminderAtUtc != null},
      );
      return id;
    });
  }

  Future<int> updatePairviTask({
    required int id,
    required String title,
    required String priority,
    required String dueDate,
    String? reminderAtUtc,
  }) async {
    final cleanTitle = title.trim();
    if (id <= 0 || cleanTitle.isEmpty || cleanTitle.length > 120) {
      throw ArgumentError('कार्य विवरण अमान्य है।');
    }
    if (!const {'high', 'normal', 'low'}.contains(priority)) {
      throw ArgumentError('कार्य की प्राथमिकता अमान्य है।');
    }
    if (!_isValidYmd(dueDate)) {
      throw ArgumentError('कार्य की नियत तारीख़ अमान्य है।');
    }
    if (reminderAtUtc != null &&
        (DateTime.tryParse(reminderAtUtc) == null ||
            !DateTime.parse(reminderAtUtc).isUtc)) {
      throw ArgumentError('रिमाइंडर का समय UTC प्रारूप में होना चाहिए।');
    }

    final db = await database;
    return db.transaction((txn) async {
      final changed = await txn.update(
        tablePairviTasks,
        {
          'title': cleanTitle,
          'priority': priority,
          'due_date': dueDate,
          'reminder_at_utc': reminderAtUtc,
          'updated_at_utc': DateTime.now().toUtc().toIso8601String(),
        },
        where: 'id = ?',
        whereArgs: [id],
      );
      if (changed > 0) {
        await AuditTrailService.append(
          txn,
          eventType: 'task.updated',
          entityType: 'task',
          entityId: '$id',
          details: {'priority': priority, 'reminder_enabled': reminderAtUtc != null},
        );
      }
      return changed;
    });
  }

  Future<int> setPairviTaskDone(int id, bool isDone) async {
    final db = await database;
    return db.transaction((txn) async {
      final changed = await txn.update(
        tablePairviTasks,
        {
          'is_done': isDone ? 1 : 0,
          'updated_at_utc': DateTime.now().toUtc().toIso8601String(),
        },
        where: 'id = ?',
        whereArgs: [id],
      );
      if (changed > 0) {
        await AuditTrailService.append(
          txn,
          eventType: isDone ? 'task.completed' : 'task.reopened',
          entityType: 'task',
          entityId: '$id',
        );
      }
      return changed;
    });
  }

  Future<int> deletePairviTask(int id) async {
    final db = await database;
    return db.transaction((txn) async {
      final deleted = await txn.delete(
        tablePairviTasks,
        where: 'id = ?',
        whereArgs: [id],
      );
      if (deleted > 0) {
        await AuditTrailService.append(
          txn,
          eventType: 'task.deleted',
          entityType: 'task',
          entityId: '$id',
        );
      }
      return deleted;
    });
  }

  Future<List<PairviTask>> getPairviTasks({
    int limit = 40,
    int offset = 0,
  }) async {
    final db = await database;
    final safeLimit = limit.clamp(1, 500).toInt();
    final safeOffset = offset < 0 ? 0 : offset;
    final rows = await db.query(
      tablePairviTasks,
      orderBy: "is_done ASC, CASE priority WHEN 'high' THEN 0 WHEN 'normal' THEN 1 ELSE 2 END, due_date ASC, id DESC",
      limit: safeLimit,
      offset: safeOffset,
    );
    return rows.map(PairviTask.fromMap).toList();
  }

  bool _isValidYmd(String value) {
    if (!RegExp(r'^\d{4}-\d{2}-\d{2}$').hasMatch(value)) return false;
    final parsed = DateTime.tryParse(value);
    return parsed != null && AppConstants.toYmd(parsed) == value;
  }

  Future<DashboardSummary> getDashboardSummary() async {
    final db = await database;
    final today = AppConstants.todayYmd();
    final weekEnd = AppConstants.addDaysYmd(7);

    // Keep all dashboard headline counts in one aggregate query so the
    // displayed totals use the same database snapshot and predicates.
    final aggregate = await db.rawQuery('''
      SELECT
        COUNT(*) AS total_count,
        SUM(CASE
          WHEN disposal_status = 'लंबित'
            AND date(next_date) = next_date
            AND next_date < ?
            AND COALESCE(NULLIF(TRIM(pairvi_done_date), ''), '') < next_date
          THEN 1 ELSE 0 END) AS overdue_count,
        SUM(CASE
          WHEN disposal_status NOT IN ('लंबित', 'सज़ा (Conviction)', 'दोषमुक्ति (Acquittal)', 'अन्य निस्तारण')
            OR disposal_status IS NULL OR TRIM(disposal_status) = ''
          THEN 1 ELSE 0 END) AS unknown_status_count,
        SUM(CASE
          WHEN next_date IS NULL OR TRIM(next_date) = ''
            OR date(next_date) IS NULL OR date(next_date) != next_date
          THEN 1 ELSE 0 END) AS unknown_date_count,
        SUM(CASE
          WHEN disposal_status = 'लंबित' AND date(next_date) = next_date AND next_date = ?
          THEN 1 ELSE 0 END) AS today_count,
        SUM(CASE
          WHEN disposal_status = 'लंबित' AND date(next_date) = next_date AND next_date > ? AND next_date <= ?
          THEN 1 ELSE 0 END) AS next7_count
      FROM $tableCases
      WHERE archived_at_utc IS NULL AND deleted_at_utc IS NULL
    ''', [today, today, today, weekEnd]);
    final counts = aggregate.single;

    final todayRows = await db.query(
      tableCases,
      where: "archived_at_utc IS NULL AND deleted_at_utc IS NULL AND date(next_date) = next_date AND next_date = ? AND disposal_status = 'लंबित'",
      whereArgs: [today],
      orderBy: 'court_name ASC, id DESC',
    );
    final upcomingRows = await db.query(
      tableCases,
      where: "archived_at_utc IS NULL AND deleted_at_utc IS NULL AND date(next_date) = next_date AND next_date > ? AND next_date <= ? AND disposal_status = 'लंबित'",
      whereArgs: [today, weekEnd],
      orderBy: 'next_date ASC, court_name ASC, id DESC',
    );

    int count(String key) => (counts[key] as num?)?.toInt() ?? 0;
    return DashboardSummary(
      totalCount: count('total_count'),
      todayCount: count('today_count'),
      next7DaysCount: count('next7_count'),
      overdueCount: count('overdue_count'),
      unknownStatusCount: count('unknown_status_count'),
      unknownDateCount: count('unknown_date_count'),
      todayCases: todayRows.map(CaseModel.fromMap).toList(),
      upcomingCases: upcomingRows.map(CaseModel.fromMap).toList(),
    );
  }

  Future<List<StatItem>> getGroupedCounts(String column) async {
    const allowed = {
      'court_name', 'year', 'case_stage', 'file_category',
      'disposal_status', 'custody_status', 'summon_status',
      'prosecution_officer', 'suchna_tag',
    };
    if (!allowed.contains(column)) return [];
    try {
      final db = await database;
      final labelExpr = column == 'year'
          ? 'CAST(year AS TEXT)'
          : "COALESCE(NULLIF(TRIM($column), ''), 'अनिर्दिष्ट')";
      final orderBy = column == 'year' ? 'year DESC' : 'total DESC';
      final rows = await db.rawQuery(
        'SELECT $labelExpr AS label, COUNT(*) AS total FROM $tableCases WHERE archived_at_utc IS NULL AND deleted_at_utc IS NULL GROUP BY $labelExpr ORDER BY $orderBy',
      );
      return rows
          .map((r) => StatItem(label: '${r['label'] ?? 'अनिर्दिष्ट'}', count: (r['total'] as int?) ?? 0))
          .toList();
    } catch (_) {
      return [];
    }
  }

  Future<List<int>> getDistinctYears() async {
    final db = await database;
    final rows = await db.rawQuery('SELECT DISTINCT year FROM $tableCases WHERE archived_at_utc IS NULL AND deleted_at_utc IS NULL ORDER BY year DESC');
    return rows.map((r) => (r['year'] as int?) ?? 0).where((y) => y > 0).toList();
  }

  Future<void> insertSampleCases() async {
    final today = AppConstants.todayYmd();
    final samples = [
      CaseModel(
        mukadmaNo: '142/2025', crimeNo: '218/2024', year: 2024,
        sections: '103(1), 3(5) BNS', parties: 'राज्य बनाम राजेश कुमार आदि',
        courtName: 'ASJ', caseStage: 'साक्ष्य', nextDate: today,
        prosecutionOfficer: 'श्री अनिल मिश्रा (DGC)', fileCategory: 'Operation Conviction',
        custodyStatus: 'जेल में', remarks: 'गवाह PW-2 को समन तामील कराया गया।',
      ),
      CaseModel(
        mukadmaNo: '89/2025', crimeNo: '104/2025', year: 2025,
        sections: '65(1) BNS व 5/6 POCSO Act', parties: 'राज्य बनाम सोनू उर्फ़ दीपक',
        courtName: 'POCSO', caseStage: 'बहस', nextDate: today,
        prosecutionOfficer: 'श्रीमती कविता शर्मा (ADGC)', fileCategory: 'Operation Conviction',
        custodyStatus: 'जेल में', remarks: 'अंतिम बहस हेतु नियत।',
      ),
      CaseModel(
        mukadmaNo: '225/2024', crimeNo: '176/2024', year: 2024,
        sections: '376, 506 IPC', parties: 'राज्य बनाम अजय पाल',
        courtName: 'FTC', caseStage: 'निर्णय', nextDate: AppConstants.addDaysYmd(5),
        prosecutionOfficer: 'श्री प्रदीप दुबे (ADGC)', fileCategory: 'Operation Conviction',
        custodyStatus: 'जेल में', disposalStatus: 'सज़ा (Conviction)',
        disposalNote: '10 वर्ष कठोर कारावास व ₹50,000 अर्थदंड',
        remarks: 'दोषसिद्ध।',
      ),
    ];
    for (final s in samples) {
      await insertCase(s);
    }
  }
}
).hasMatch(vaultId)) {
      throw StateError('अटैचमेंट का सुरक्षित journal नहीं मिला; रिकॉर्ड नहीं जोड़ा गया।');
    }
    final rows = await txn.query(
      tableAttachmentWriteJournal,
      where: 'vault_id = ?',
      whereArgs: [vaultId],
      limit: 1,
    );
    if (rows.length != 1) {
      throw StateError('अटैचमेंट का pending journal नहीं मिला; रिकॉर्ड नहीं जोड़ा गया।');
    }
    final row = rows.first;
    if (row['status'] != 'ready' ||
        row['file_path'] != item.filePath ||
        row['file_name'] != item.fileName ||
        row['file_type'] != item.fileType ||
        (row['case_id'] != null && row['case_id'] != caseId)) {
      throw StateError('अटैचमेंट journal और चुनी गई फ़ाइल मेल नहीं खाते।');
    }
    final removed = await txn.delete(
      tableAttachmentWriteJournal,
      where: 'vault_id = ? AND status = ?',
      whereArgs: [vaultId, 'ready'],
    );
    if (removed != 1) {
      throw StateError('अटैचमेंट journal commit नहीं हुआ।');
    }
  }

  /// Reconcile both sides of the file/SQLite boundary. Every step is safe to
  /// retry: ciphertext promotion is atomic, metadata insert checks vault ID,
  /// and the DB journal is removed in the same transaction as its row.
  Future<void> reconcilePendingAttachmentFileOperations() async {
    final db = await database;
    final vault = AttachmentVaultService.instance;
    final pending = await db.query(
      tableAttachmentWriteJournal,
      orderBy: 'created_at_utc ASC, vault_id ASC',
    );

    for (final operation in pending) {
      final vaultId = (operation['vault_id'] ?? '').toString();
      if (!RegExp(r'^[a-f0-9]{32}    final cleanReason = reason.trim();
    if (id <= 0 || cleanReason.isEmpty || cleanReason.length > 1000) throw ArgumentError('आर्काइव करने का कारण लिखें।');
    final db = await database;
    return db.transaction((txn) async {
      final rows = await txn.query(tableCases, columns: ['disposal_status', 'archived_at_utc', 'deleted_at_utc'],
        where: 'id = ?', whereArgs: [id], limit: 1);
      if (rows.isEmpty) throw StateError('मुकदमा रिकॉर्ड नहीं मिला।');
      final row = rows.first;
      final status = (row['disposal_status'] ?? '').toString();
      if (row['deleted_at_utc'] != null || row['archived_at_utc'] != null) throw StateError('मुकदमा पहले से आर्काइव या रीसायकल बिन में है।');
      if (!AppConstants.disposalOptions.contains(status) || status == 'लंबित') throw StateError('केवल निस्तारित मुकदमा आर्काइव किया जा सकता है।');
      final changed = await txn.update(tableCases, {'archived_at_utc': DateTime.now().toUtc().toIso8601String()},
        where: 'id = ? AND archived_at_utc IS NULL AND deleted_at_utc IS NULL', whereArgs: [id]);
      if (changed != 1) throw StateError('आर्काइव स्थिति सुरक्षित नहीं हुई।');
      await AuditTrailService.append(txn, eventType: 'case.archived', entityType: 'case',
        entityId: '$id', details: {'reason': cleanReason, 'disposal_status': status});
      return changed;
    });
  }

  Future<int> unarchiveCase(int id, {required String reason}) async {
    final cleanReason = reason.trim();
    if (id <= 0 || cleanReason.isEmpty || cleanReason.length > 1000) throw ArgumentError('आर्काइव से वापस लाने का कारण लिखें।');
    final db = await database;
    return db.transaction((txn) async {
      final rows = await txn.query(tableCases, columns: ['archived_at_utc', 'deleted_at_utc'], where: 'id = ?', whereArgs: [id], limit: 1);
      if (rows.isEmpty || rows.first['archived_at_utc'] == null) throw StateError('आर्काइव मुकदमा नहीं मिला।');
      if (rows.first['deleted_at_utc'] != null) throw StateError('रीसायकल बिन के मुकदमे को पहले Restore करें।');
      final changed = await txn.update(tableCases, {'archived_at_utc': null},
        where: 'id = ? AND archived_at_utc IS NOT NULL AND deleted_at_utc IS NULL', whereArgs: [id]);
      if (changed == 1) {
        await AuditTrailService.append(txn, eventType: 'case.unarchived', entityType: 'case',
          entityId: '$id', details: {'reason': cleanReason});
      }
      return changed;
    });
  }

  /// Reversible delete: preserve the case ID and every related record/file.
  Future<int> deleteCase(int id, {required String reason}) async {
    final cleanReason = reason.trim();
    if (id <= 0 || cleanReason.isEmpty || cleanReason.length > 1000) throw ArgumentError('हटाने का कारण लिखें।');
    final db = await database;
    return db.transaction((txn) async {
      final rows = await txn.query(tableCases, columns: ['deleted_at_utc'], where: 'id = ?', whereArgs: [id], limit: 1);
      if (rows.isEmpty) throw StateError('मुकदमा रिकॉर्ड नहीं मिला।');
      if (rows.first['deleted_at_utc'] != null) throw StateError('मुकदमा पहले से रीसायकल बिन में है।');
      final changed = await txn.update(tableCases, {'deleted_at_utc': DateTime.now().toUtc().toIso8601String()},
        where: 'id = ? AND deleted_at_utc IS NULL', whereArgs: [id]);
      if (changed != 1) throw StateError('मुकदमा रीसायकल बिन में नहीं भेजा जा सका।');
      await AuditTrailService.append(txn, eventType: 'case.deleted', entityType: 'case', entityId: '$id',
        details: {'reason': cleanReason});
      return changed;
    });
  }

  Future<int> restoreCase(int id, {required String reason}) async {
    final cleanReason = reason.trim();
    if (id <= 0 || cleanReason.isEmpty || cleanReason.length > 1000) throw ArgumentError('Restore करने का कारण लिखें।');
    final db = await database;
    return db.transaction((txn) async {
      final rows = await txn.query(tableCases, where: 'id = ?', whereArgs: [id], limit: 1);
      if (rows.isEmpty || rows.first['deleted_at_utc'] == null) throw StateError('रीसायकल बिन का मुकदमा नहीं मिला।');
      final item = CaseModel.fromMap(Map<String, dynamic>.from(rows.first));
      await _rejectDuplicate(txn, item);
      final changed = await txn.update(tableCases, {'deleted_at_utc': null},
        where: 'id = ? AND deleted_at_utc IS NOT NULL', whereArgs: [id]);
      if (changed != 1) throw StateError('मुकदमा Restore नहीं हो सका।');
      await AuditTrailService.append(txn, eventType: 'case.restored', entityType: 'case', entityId: '$id',
        details: {'reason': cleanReason});
      return changed;
    });
  }

  /// Permanent purge is recycle-bin-only and needs typed confirmation plus reason.
  Future<int> purgeCase(int id, {required String confirmationPhrase, required String reason}) async {
    final cleanReason = reason.trim();
    if (confirmationPhrase != 'PERMANENTLY DELETE') throw ArgumentError('स्थायी हटाने की पुष्टि सही नहीं है।');
    if (id <= 0 || cleanReason.isEmpty || cleanReason.length > 1000) throw ArgumentError('स्थायी हटाने का कारण लिखें।');
    final db = await database;
    final purged = await db.transaction((txn) async {
      final rows = await txn.query(tableCases, where: 'id = ? AND deleted_at_utc IS NOT NULL', whereArgs: [id], limit: 1);
      if (rows.isEmpty) throw StateError('स्थायी रूप से हटाने के लिए रिकॉर्ड रीसायकल बिन में होना चाहिए।');
      final attachments = await txn.query(tableAttachments, columns: ['file_path', 'storage_kind'], where: 'case_id = ?', whereArgs: [id]);
      final counts = <String, int>{
        'hearing_count': Sqflite.firstIntValue(await txn.rawQuery('SELECT COUNT(*) FROM $tableHistory WHERE case_id = ?', [id])) ?? 0,
        'witness_count': Sqflite.firstIntValue(await txn.rawQuery('SELECT COUNT(*) FROM $tableWitnesses WHERE case_id = ?', [id])) ?? 0,
        'accused_count': Sqflite.firstIntValue(await txn.rawQuery('SELECT COUNT(*) FROM $tableAccused WHERE case_id = ?', [id])) ?? 0,
        'checklist_count': Sqflite.firstIntValue(await txn.rawQuery('SELECT COUNT(*) FROM $tableCaseChecklistItems WHERE case_id = ?', [id])) ?? 0,
        'related_case_count': Sqflite.firstIntValue(await txn.rawQuery('SELECT COUNT(*) FROM $tableRelatedCases WHERE case_id = ? OR related_case_id = ?', [id, id])) ?? 0,
      };
      await AuditTrailService.append(txn, eventType: 'case.purged', entityType: 'case', entityId: '$id',
        details: {'reason': cleanReason, 'attachment_count': attachments.length, ...counts});
      await _queueAttachmentFileDeletions(txn, attachments);
      // Remove both incoming and outgoing links before physically deleting the case.
      await txn.delete(tableRelatedCases, where: 'case_id = ? OR related_case_id = ?', whereArgs: [id, id]);
      await txn.delete(tableHistory, where: 'case_id = ?', whereArgs: [id]);
      await txn.delete(tableCaseChecklistItems, where: 'case_id = ?', whereArgs: [id]);
      await txn.delete(tableWitnesses, where: 'case_id = ?', whereArgs: [id]);
      await txn.delete(tableAccused, where: 'case_id = ?', whereArgs: [id]);
      await txn.delete(tableAttachments, where: 'case_id = ?', whereArgs: [id]);
      final deleted = await txn.delete(tableCases, where: 'id = ?', whereArgs: [id]);
      if (deleted != 1) throw StateError('रिकॉर्ड स्थायी रूप से हटाया नहीं जा सका।');
      return deleted;
    });
    await processPendingAttachmentFileDeletions();
    return purged;
  }

  /// Legacy bulk delete now moves every record to the reversible recycle bin.
  Future<void> deleteAllCases({String reason = 'Bulk register delete'}) async {
    final cleanReason = reason.trim();
    if (cleanReason.isEmpty || cleanReason.length > 1000) throw ArgumentError('सभी मुकदमों को हटाने का कारण लिखें।');
    final db = await database;
    await db.transaction((txn) async {
      final count = Sqflite.firstIntValue(await txn.rawQuery('SELECT COUNT(*) FROM $tableCases WHERE deleted_at_utc IS NULL')) ?? 0;
      if (count == 0) return;
      await txn.update(tableCases, {'deleted_at_utc': DateTime.now().toUtc().toIso8601String()}, where: 'deleted_at_utc IS NULL');
      await AuditTrailService.append(txn, eventType: 'case.deleted_all', entityType: 'register',
        details: {'case_count': count, 'reason': cleanReason});
    });
  }

  /// Returns a consistent snapshot of every user-data table for a full backup.
  Future<Map<String, List<Map<String, Object?>>>> exportBackupTables() async {
    final db = await database;
    return db.transaction((txn) async {
      await AuditTrailService.append(txn, eventType: 'backup.export', entityType: 'backup',
        details: const {'format': 'database_snapshot'});
      final cases = await txn.query(tableCases, orderBy: 'id ASC');
      final accused = await txn.query(tableAccused, orderBy: 'id ASC');
      final witnesses = await txn.query(tableWitnesses, orderBy: 'id ASC');
      final history = await txn.query(tableHistory, orderBy: 'id ASC');
      final attachments = await txn.query(tableAttachments, orderBy: 'id ASC');
      final pairviTasks = await txn.query(tablePairviTasks, orderBy: 'id ASC');
      final relatedCases = await txn.query(tableRelatedCases, orderBy: 'case_id ASC, related_case_id ASC');
      return {
        'cases': cases,
        'case_related_cases': relatedCases,
        'accused': accused,
        'witnesses': witnesses,
        'hearing_history': history,
        'attachments': attachments,
        'pairvi_tasks': pairviTasks,
        AuditTrailService.tableName: await txn.query(
          AuditTrailService.tableName,
          orderBy: 'id ASC',
        ),
      };
    });
  }

  Future<List<String>> getAllAttachmentPaths() async {
    final db = await database;
    final rows = await db.query(tableAttachments, columns: ['file_path']);
    return rows.map((row) => (row['file_path'] ?? '').toString())
        .where((path) => path.isNotEmpty).toList();
  }

  /// Replaces all user data atomically. Attachment paths are mapped to files
  /// already copied and verified in the app's private documents directory.
  Future<void> restoreBackupTables(
    Map<String, dynamic> data,
    Map<String, String> restoredAttachmentPaths,
  ) async {
    final db = await database;
    List<Map<String, Object?>> rows(String key) {
      final value = data[key];
      if (value is! List) throw FormatException('बैकअप में $key सूची उपलब्ध नहीं है');
      return value.map((row) {
        if (row is! Map) throw FormatException('बैकअप में $key का रिकॉर्ड अमान्य है');
        return Map<String, Object?>.from(row);
      }).toList();
    }

    final cases = rows('cases');
    final accused = rows('accused');
    final witnesses = rows('witnesses');
    final history = rows('hearing_history');
    final attachments = rows('attachments');
    final pairviTasks = data['pairvi_tasks'] == null
        ? <Map<String, Object?>>[]
        : rows('pairvi_tasks');
    final caseChecklistItems = data['case_checklist_items'] == null
        ? <Map<String, Object?>>[]
        : rows('case_checklist_items');
    final relatedCases = data['case_related_cases'] == null
        ? <Map<String, Object?>>[]
        : rows('case_related_cases');

    await db.transaction((txn) async {
      await txn.delete(tablePairviTasks);
      await txn.delete(tableRelatedCases);
      await txn.delete(tableCaseChecklistItems);
      await txn.delete(tableAttachments);
      await txn.delete(tableHistory);
      await txn.delete(tableWitnesses);
      await txn.delete(tableAccused);
      await txn.delete(tableCases);

      Future<void> insertRows(String table, List<Map<String, Object?>> values) async {
        for (final row in values) {
          await txn.insert(table, row, conflictAlgorithm: ConflictAlgorithm.abort);
        }
      }

      await insertRows(tableCases, cases);
      await insertRows(tableRelatedCases, relatedCases);
      await insertRows(tableAccused, accused);
      await insertRows(tableWitnesses, witnesses);
      await insertRows(tableHistory, history);
      await insertRows(tablePairviTasks, pairviTasks);
      await insertRows(tableCaseChecklistItems, caseChecklistItems);

      for (final row in attachments) {
        final archivePath = (row['file_path'] ?? '').toString();
        final localPath = restoredAttachmentPaths[archivePath];
        if (localPath == null) {
          throw const FormatException('बैकअप की अटैचमेंट फ़ाइल उपलब्ध नहीं है');
        }
        row['file_path'] = localPath;
        await txn.insert(tableAttachments, row, conflictAlgorithm: ConflictAlgorithm.abort);
      }
      await AuditTrailService.append(txn, eventType: 'backup.restored', entityType: 'backup',
        details: {'case_count': cases.length});
    });
  }

  // CSV contains case rows only. Never delete related records during CSV import.
  Future<int> importCases(List<CaseModel> items) async {
    final db = await database;
    return db.transaction((txn) async {
      int count = 0;
      for (final item in items) {
        await _rejectDuplicate(txn, item);
        final map = item.toMap()..remove('id');
        final caseId = await txn.insert(
          tableCases,
          map,
          conflictAlgorithm: ConflictAlgorithm.abort,
        );
        await AuditTrailService.append(
          txn,
          eventType: 'case.imported',
          entityType: 'case',
          entityId: '$caseId',
          details: const {'source': 'csv'},
        );
        count++;
      }
      return count;
    });
  }

  // Hearing History CRUD
  Future<int> addHearingHistory(HearingHistoryItem item) async {
    final db = await database;
    return db.transaction((txn) async {
      await _ensureCaseActive(txn, item.caseId);
      final id = await txn.insert(tableHistory, item.toMap()..remove('id'));
      await AuditTrailService.append(txn, eventType: 'hearing.created', entityType: 'hearing',
        entityId: '$id', details: {'case_id': item.caseId});
      return id;
    });
  }

  Future<void> addHearingEntryAndUpdateCase(HearingHistoryItem item, {required String nextDate, required String caseStage}) async {
    final db = await database;
    await db.transaction((txn) async {
      await _ensureCaseActive(txn, item.caseId);
      await txn.insert(tableHistory, item.toMap()..remove('id'));
      final updated = await txn.update(tableCases, {'next_date': nextDate, 'case_stage': caseStage}, where: 'id = ?', whereArgs: [item.caseId]);
      if (updated != 1) throw StateError('मुकदमा रिकॉर्ड नहीं मिला; कार्यवाही सुरक्षित नहीं हुई');
      await AuditTrailService.append(txn, eventType: 'hearing.created', entityType: 'hearing',
        details: {'case_id': item.caseId});
    });
  }

  Future<List<HearingHistoryItem>> getHearingHistory(int caseId) async {
    final db = await database;
    final rows = await db.query(tableHistory, where: 'case_id = ?', whereArgs: [caseId], orderBy: 'hearing_date DESC, id DESC');
    return rows.map(HearingHistoryItem.fromMap).toList();
  }

  // Witness CRUD
  Future<void> replaceAccusedForCase(int caseId, List<AccusedItem> list) async {
    final db = await database;
    await db.transaction((txn) async {
      await _ensureCaseActive(txn, caseId);
      await txn.delete(tableAccused, where: 'case_id = ?', whereArgs: [caseId]);
      for (final a in list) {
        await txn.insert(tableAccused, a.toMap()..remove('id'));
      }
      await AuditTrailService.append(txn, eventType: 'accused.replaced', entityType: 'accused_group',
        entityId: '$caseId', details: {'count': list.length});
    });
  }

  Future<List<AccusedItem>> getAccused(int caseId) async {
    final db = await database;
    final rows = await db.query(tableAccused, where: 'case_id = ?', whereArgs: [caseId], orderBy: 'id ASC');
    return rows.map(AccusedItem.fromMap).toList();
  }

  Future<int> updateWitnessExamStatus(int id, String examStatus) async {
    final db = await database;
    return db.transaction((txn) async {
      final rows = await txn.query(tableWitnesses, columns: ['case_id'], where: 'id = ?', whereArgs: [id], limit: 1);
      if (rows.isEmpty) return 0;
      await _ensureCaseActive(txn, rows.first['case_id'] as int);
      final changed = await txn.update(tableWitnesses, {'exam_status': examStatus}, where: 'id = ?', whereArgs: [id]);
      if (changed > 0) {
        await AuditTrailService.append(txn, eventType: 'witness.updated', entityType: 'witness',
          entityId: '$id', details: const {'field': 'exam_status'});
      }
      return changed;
    });
  }

  Future<void> replaceWitnessesForCase(int caseId, List<WitnessItem> list) async {
    final db = await database;
    await db.transaction((txn) async {
      await _ensureCaseActive(txn, caseId);
      await txn.delete(tableWitnesses, where: 'case_id = ?', whereArgs: [caseId]);
      for (final w in list) {
        await txn.insert(tableWitnesses, w.toMap()..remove('id'));
      }
      await AuditTrailService.append(txn, eventType: 'witnesses.replaced', entityType: 'witness_group',
        entityId: '$caseId', details: {'count': list.length});
    });
  }

  Future<int> addWitness(WitnessItem item) async {
    final db = await database;
    return db.transaction((txn) async {
      await _ensureCaseActive(txn, item.caseId);
      final id = await txn.insert(tableWitnesses, item.toMap()..remove('id'));
      await AuditTrailService.append(txn, eventType: 'witness.created', entityType: 'witness',
        entityId: '$id', details: {'case_id': item.caseId});
      return id;
    });
  }

  Future<int> updateWitnessStatus(int id, String status) async {
    final db = await database;
    return db.transaction((txn) async {
      final rows = await txn.query(tableWitnesses, columns: ['case_id'], where: 'id = ?', whereArgs: [id], limit: 1);
      if (rows.isEmpty) return 0;
      await _ensureCaseActive(txn, rows.first['case_id'] as int);
      final changed = await txn.update(tableWitnesses, {'summon_status': status}, where: 'id = ?', whereArgs: [id]);
      if (changed > 0) {
        await AuditTrailService.append(txn, eventType: 'witness.updated', entityType: 'witness',
          entityId: '$id', details: const {'field': 'summon_status'});
      }
      return changed;
    });
  }

  Future<int> deleteWitness(int id) async {
    final db = await database;
    return db.transaction((txn) async {
      final rows = await txn.query(tableWitnesses, columns: ['case_id'], where: 'id = ?', whereArgs: [id], limit: 1);
      if (rows.isEmpty) return 0;
      await _ensureCaseActive(txn, rows.first['case_id'] as int);
      final deleted = await txn.delete(tableWitnesses, where: 'id = ?', whereArgs: [id]);
      if (deleted > 0) {
        await AuditTrailService.append(txn, eventType: 'witness.deleted', entityType: 'witness', entityId: '$id');
      }
      return deleted;
    });
  }

  Future<List<WitnessItem>> getWitnesses(int caseId) async {
    final db = await database;
    final rows = await db.query(tableWitnesses, where: 'case_id = ?', whereArgs: [caseId], orderBy: 'id ASC');
    return rows.map(WitnessItem.fromMap).toList();
  }

  // Attachment CRUD
  Future<int> addAttachment(AttachmentItem item) async {
    final db = await database;
    return db.transaction((txn) async {
      await _ensureCaseActive(txn, item.caseId);
      final id = await txn.insert(tableAttachments, item.toMap()..remove('id'));
      await AuditTrailService.append(txn, eventType: 'attachment.created', entityType: 'attachment',
        entityId: '$id', details: {'case_id': item.caseId});
      return id;
    });
  }

  Future<int> deleteAttachment(int id) async {
    final db = await database;
    final deleted = await db.transaction((txn) async {
      final rows = await txn.query(
        tableAttachments,
        columns: ['case_id', 'file_path', 'storage_kind'],
        where: 'id = ?',
        whereArgs: [id],
        limit: 1,
      );
      if (rows.isEmpty) return 0;
      await _ensureCaseActive(txn, rows.first['case_id'] as int);
      await _queueAttachmentFileDeletions(txn, rows);
      final deleted = await txn.delete(tableAttachments, where: 'id = ?', whereArgs: [id]);
      if (deleted > 0) {
        await AuditTrailService.append(txn, eventType: 'attachment.deleted', entityType: 'attachment', entityId: '$id');
      }
      return deleted;
    });
    await processPendingAttachmentFileDeletions();
    return deleted;
  }

  Future<int> renameAttachment(int id, String fileName, String filePath) async {
    final db = await database;
    return db.transaction((txn) async {
      final rows = await txn.query(tableAttachments, columns: ['case_id'], where: 'id = ?', whereArgs: [id], limit: 1);
      if (rows.isEmpty) return 0;
      await _ensureCaseActive(txn, rows.first['case_id'] as int);
      final changed = await txn.update(
        tableAttachments, {'file_name': fileName, 'file_path': filePath},
        where: 'id = ?', whereArgs: [id],
      );
      if (changed > 0) {
        await AuditTrailService.append(txn, eventType: 'attachment.renamed',
          entityType: 'attachment', entityId: '$id');
      }
      return changed;
    });
  }

  Future<List<AttachmentItem>> getAttachments(int caseId) async {
    final db = await database;
    final rows = await db.query(tableAttachments, where: 'case_id = ?', whereArgs: [caseId], orderBy: 'id DESC');
    return rows.map(AttachmentItem.fromMap).toList();
  }

  Future<List<CaseModel>> _getLifecycleCases({required String where, String? query, bool ascending = true}) async {
    final db = await database;
    final clauses = <String>[where];
    final args = <Object?>[];
    if (query != null && query.trim().isNotEmpty) {
      final like = '%${query.trim()}%';
      clauses.add('(mukadma_no LIKE ? OR crime_no LIKE ? OR sections LIKE ? OR parties LIKE ? OR prosecution_officer LIKE ? OR remarks LIKE ? OR EXISTS (SELECT 1 FROM $tableAccused a WHERE a.case_id = $tableCases.id AND a.name LIKE ?) OR EXISTS (SELECT 1 FROM $tableWitnesses w WHERE w.case_id = $tableCases.id AND w.name LIKE ?))');
      args.addAll([like, like, like, like, like, like, like, like]);
    }
    final rows = await db.query(tableCases, where: clauses.join(' AND '),
      whereArgs: args.isEmpty ? null : args, orderBy: 'next_date ${ascending ? 'ASC' : 'DESC'}, id DESC');
    return rows.map(CaseModel.fromMap).toList();
  }

  Future<List<CaseModel>> getArchivedCases({String? query, bool ascending = true}) =>
      _getLifecycleCases(where: 'archived_at_utc IS NOT NULL AND deleted_at_utc IS NULL',
        query: query, ascending: ascending);

  Future<List<CaseModel>> getDeletedCases({String? query, bool ascending = true}) =>
      _getLifecycleCases(where: 'deleted_at_utc IS NOT NULL', query: query, ascending: ascending);

  Future<int> getArchivedCaseCount() async {
    final db = await database;
    return Sqflite.firstIntValue(await db.rawQuery(
      'SELECT COUNT(*) FROM $tableCases WHERE archived_at_utc IS NOT NULL AND deleted_at_utc IS NULL')) ?? 0;
  }

  Future<int> getDeletedCaseCount() async {
    final db = await database;
    return Sqflite.firstIntValue(await db.rawQuery(
      'SELECT COUNT(*) FROM $tableCases WHERE deleted_at_utc IS NOT NULL')) ?? 0;
  }

  Future<List<CaseModel>> getFilteredCases({
    String? query, String? dateFrom, String? dateTo, bool overdueOnly = false,
    String? courtName, String? caseStage, String? fileCategory,
    String? custodyStatus, String? disposalStatus, String? summonStatus,
    int? year, bool ascending = true,
  }) async {
    final db = await database;
    final where = <String>['archived_at_utc IS NULL', 'deleted_at_utc IS NULL'];
    final args = <Object?>[];

    if (overdueOnly) {
      where.add("date(next_date) = next_date AND next_date < ? AND disposal_status = 'लंबित' AND COALESCE(NULLIF(TRIM(pairvi_done_date), ''), '') < next_date");
      args.add(AppConstants.todayYmd());
    } else {
      // Date-bounded register lists use the same valid ISO-date rule as the dashboard.
      if ((dateFrom != null && dateFrom.isNotEmpty) ||
          (dateTo != null && dateTo.isNotEmpty)) {
        where.add('date(next_date) = next_date');
      }
      if (dateFrom != null && dateFrom.isNotEmpty) { where.add('next_date >= ?'); args.add(dateFrom); }
      if (dateTo != null && dateTo.isNotEmpty) { where.add('next_date <= ?'); args.add(dateTo); }
    }
    if (courtName != null && courtName.isNotEmpty) { where.add('court_name = ?'); args.add(courtName); }
    if (caseStage != null && caseStage.isNotEmpty) { where.add('case_stage = ?'); args.add(caseStage); }
    if (fileCategory != null && fileCategory.isNotEmpty) { where.add('file_category = ?'); args.add(fileCategory); }
    if (custodyStatus != null && custodyStatus.isNotEmpty) { where.add('custody_status = ?'); args.add(custodyStatus); }
    if (disposalStatus != null && disposalStatus.isNotEmpty) { where.add('disposal_status = ?'); args.add(disposalStatus); }
    if (summonStatus != null && summonStatus.isNotEmpty) {
      where.add("COALESCE(NULLIF(TRIM(summon_status), ''), 'अनिर्दिष्ट') = ?");
      args.add(summonStatus);
    }
    if (year != null) { where.add('year = ?'); args.add(year); }
    if (query != null && query.trim().isNotEmpty) {
      final like = '%${query.trim()}%';
      where.add('(mukadma_no LIKE ? OR crime_no LIKE ? OR sections LIKE ? OR parties LIKE ? OR prosecution_officer LIKE ? OR remarks LIKE ? OR EXISTS (SELECT 1 FROM $tableAccused a WHERE a.case_id = $tableCases.id AND a.name LIKE ?) OR EXISTS (SELECT 1 FROM $tableWitnesses w WHERE w.case_id = $tableCases.id AND w.name LIKE ?))');
      args.addAll([like, like, like, like, like, like, like, like]);
    }

    final rows = await db.query(
      tableCases,
      where: where.isEmpty ? null : where.join(' AND '),
      whereArgs: args.isEmpty ? null : args,
      orderBy: 'next_date ${ascending ? 'ASC' : 'DESC'}, id DESC',
    );
    return rows.map(CaseModel.fromMap).toList();
  }

  Future<int> addPairviTask({
    required String title,
    required String priority,
    required String dueDate,
    String? reminderAtUtc,
  }) async {
    final cleanTitle = title.trim();
    if (cleanTitle.isEmpty || cleanTitle.length > 120) {
      throw ArgumentError('कार्य का नाम 1 से 120 अक्षरों के बीच होना चाहिए।');
    }
    if (!const {'high', 'normal', 'low'}.contains(priority)) {
      throw ArgumentError('कार्य की प्राथमिकता अमान्य है।');
    }
    if (!_isValidYmd(dueDate)) {
      throw ArgumentError('कार्य की नियत तारीख़ अमान्य है।');
    }
    if (reminderAtUtc != null &&
        (DateTime.tryParse(reminderAtUtc) == null ||
            !DateTime.parse(reminderAtUtc).isUtc)) {
      throw ArgumentError('रिमाइंडर का समय UTC प्रारूप में होना चाहिए।');
    }

    final db = await database;
    final now = DateTime.now().toUtc().toIso8601String();
    return db.transaction((txn) async {
      final id = await txn.insert(tablePairviTasks, {
        'title': cleanTitle,
        'priority': priority,
        'due_date': dueDate,
        'is_done': 0,
        'reminder_at_utc': reminderAtUtc,
        'created_at_utc': now,
        'updated_at_utc': now,
      });
      await AuditTrailService.append(
        txn,
        eventType: 'task.created',
        entityType: 'task',
        entityId: '$id',
        details: {'priority': priority, 'reminder_enabled': reminderAtUtc != null},
      );
      return id;
    });
  }

  Future<int> updatePairviTask({
    required int id,
    required String title,
    required String priority,
    required String dueDate,
    String? reminderAtUtc,
  }) async {
    final cleanTitle = title.trim();
    if (id <= 0 || cleanTitle.isEmpty || cleanTitle.length > 120) {
      throw ArgumentError('कार्य विवरण अमान्य है।');
    }
    if (!const {'high', 'normal', 'low'}.contains(priority)) {
      throw ArgumentError('कार्य की प्राथमिकता अमान्य है।');
    }
    if (!_isValidYmd(dueDate)) {
      throw ArgumentError('कार्य की नियत तारीख़ अमान्य है।');
    }
    if (reminderAtUtc != null &&
        (DateTime.tryParse(reminderAtUtc) == null ||
            !DateTime.parse(reminderAtUtc).isUtc)) {
      throw ArgumentError('रिमाइंडर का समय UTC प्रारूप में होना चाहिए।');
    }

    final db = await database;
    return db.transaction((txn) async {
      final changed = await txn.update(
        tablePairviTasks,
        {
          'title': cleanTitle,
          'priority': priority,
          'due_date': dueDate,
          'reminder_at_utc': reminderAtUtc,
          'updated_at_utc': DateTime.now().toUtc().toIso8601String(),
        },
        where: 'id = ?',
        whereArgs: [id],
      );
      if (changed > 0) {
        await AuditTrailService.append(
          txn,
          eventType: 'task.updated',
          entityType: 'task',
          entityId: '$id',
          details: {'priority': priority, 'reminder_enabled': reminderAtUtc != null},
        );
      }
      return changed;
    });
  }

  Future<int> setPairviTaskDone(int id, bool isDone) async {
    final db = await database;
    return db.transaction((txn) async {
      final changed = await txn.update(
        tablePairviTasks,
        {
          'is_done': isDone ? 1 : 0,
          'updated_at_utc': DateTime.now().toUtc().toIso8601String(),
        },
        where: 'id = ?',
        whereArgs: [id],
      );
      if (changed > 0) {
        await AuditTrailService.append(
          txn,
          eventType: isDone ? 'task.completed' : 'task.reopened',
          entityType: 'task',
          entityId: '$id',
        );
      }
      return changed;
    });
  }

  Future<int> deletePairviTask(int id) async {
    final db = await database;
    return db.transaction((txn) async {
      final deleted = await txn.delete(
        tablePairviTasks,
        where: 'id = ?',
        whereArgs: [id],
      );
      if (deleted > 0) {
        await AuditTrailService.append(
          txn,
          eventType: 'task.deleted',
          entityType: 'task',
          entityId: '$id',
        );
      }
      return deleted;
    });
  }

  Future<List<PairviTask>> getPairviTasks({
    int limit = 40,
    int offset = 0,
  }) async {
    final db = await database;
    final safeLimit = limit.clamp(1, 500).toInt();
    final safeOffset = offset < 0 ? 0 : offset;
    final rows = await db.query(
      tablePairviTasks,
      orderBy: "is_done ASC, CASE priority WHEN 'high' THEN 0 WHEN 'normal' THEN 1 ELSE 2 END, due_date ASC, id DESC",
      limit: safeLimit,
      offset: safeOffset,
    );
    return rows.map(PairviTask.fromMap).toList();
  }

  bool _isValidYmd(String value) {
    if (!RegExp(r'^\d{4}-\d{2}-\d{2}$').hasMatch(value)) return false;
    final parsed = DateTime.tryParse(value);
    return parsed != null && AppConstants.toYmd(parsed) == value;
  }

  Future<DashboardSummary> getDashboardSummary() async {
    final db = await database;
    final today = AppConstants.todayYmd();
    final weekEnd = AppConstants.addDaysYmd(7);

    // Keep all dashboard headline counts in one aggregate query so the
    // displayed totals use the same database snapshot and predicates.
    final aggregate = await db.rawQuery('''
      SELECT
        COUNT(*) AS total_count,
        SUM(CASE
          WHEN disposal_status = 'लंबित'
            AND date(next_date) = next_date
            AND next_date < ?
            AND COALESCE(NULLIF(TRIM(pairvi_done_date), ''), '') < next_date
          THEN 1 ELSE 0 END) AS overdue_count,
        SUM(CASE
          WHEN disposal_status NOT IN ('लंबित', 'सज़ा (Conviction)', 'दोषमुक्ति (Acquittal)', 'अन्य निस्तारण')
            OR disposal_status IS NULL OR TRIM(disposal_status) = ''
          THEN 1 ELSE 0 END) AS unknown_status_count,
        SUM(CASE
          WHEN next_date IS NULL OR TRIM(next_date) = ''
            OR date(next_date) IS NULL OR date(next_date) != next_date
          THEN 1 ELSE 0 END) AS unknown_date_count,
        SUM(CASE
          WHEN disposal_status = 'लंबित' AND date(next_date) = next_date AND next_date = ?
          THEN 1 ELSE 0 END) AS today_count,
        SUM(CASE
          WHEN disposal_status = 'लंबित' AND date(next_date) = next_date AND next_date > ? AND next_date <= ?
          THEN 1 ELSE 0 END) AS next7_count
      FROM $tableCases
      WHERE archived_at_utc IS NULL AND deleted_at_utc IS NULL
    ''', [today, today, today, weekEnd]);
    final counts = aggregate.single;

    final todayRows = await db.query(
      tableCases,
      where: "archived_at_utc IS NULL AND deleted_at_utc IS NULL AND date(next_date) = next_date AND next_date = ? AND disposal_status = 'लंबित'",
      whereArgs: [today],
      orderBy: 'court_name ASC, id DESC',
    );
    final upcomingRows = await db.query(
      tableCases,
      where: "archived_at_utc IS NULL AND deleted_at_utc IS NULL AND date(next_date) = next_date AND next_date > ? AND next_date <= ? AND disposal_status = 'लंबित'",
      whereArgs: [today, weekEnd],
      orderBy: 'next_date ASC, court_name ASC, id DESC',
    );

    int count(String key) => (counts[key] as num?)?.toInt() ?? 0;
    return DashboardSummary(
      totalCount: count('total_count'),
      todayCount: count('today_count'),
      next7DaysCount: count('next7_count'),
      overdueCount: count('overdue_count'),
      unknownStatusCount: count('unknown_status_count'),
      unknownDateCount: count('unknown_date_count'),
      todayCases: todayRows.map(CaseModel.fromMap).toList(),
      upcomingCases: upcomingRows.map(CaseModel.fromMap).toList(),
    );
  }

  Future<List<StatItem>> getGroupedCounts(String column) async {
    const allowed = {
      'court_name', 'year', 'case_stage', 'file_category',
      'disposal_status', 'custody_status', 'summon_status',
      'prosecution_officer', 'suchna_tag',
    };
    if (!allowed.contains(column)) return [];
    try {
      final db = await database;
      final labelExpr = column == 'year'
          ? 'CAST(year AS TEXT)'
          : "COALESCE(NULLIF(TRIM($column), ''), 'अनिर्दिष्ट')";
      final orderBy = column == 'year' ? 'year DESC' : 'total DESC';
      final rows = await db.rawQuery(
        'SELECT $labelExpr AS label, COUNT(*) AS total FROM $tableCases WHERE archived_at_utc IS NULL AND deleted_at_utc IS NULL GROUP BY $labelExpr ORDER BY $orderBy',
      );
      return rows
          .map((r) => StatItem(label: '${r['label'] ?? 'अनिर्दिष्ट'}', count: (r['total'] as int?) ?? 0))
          .toList();
    } catch (_) {
      return [];
    }
  }

  Future<List<int>> getDistinctYears() async {
    final db = await database;
    final rows = await db.rawQuery('SELECT DISTINCT year FROM $tableCases WHERE archived_at_utc IS NULL AND deleted_at_utc IS NULL ORDER BY year DESC');
    return rows.map((r) => (r['year'] as int?) ?? 0).where((y) => y > 0).toList();
  }

  Future<void> insertSampleCases() async {
    final today = AppConstants.todayYmd();
    final samples = [
      CaseModel(
        mukadmaNo: '142/2025', crimeNo: '218/2024', year: 2024,
        sections: '103(1), 3(5) BNS', parties: 'राज्य बनाम राजेश कुमार आदि',
        courtName: 'ASJ', caseStage: 'साक्ष्य', nextDate: today,
        prosecutionOfficer: 'श्री अनिल मिश्रा (DGC)', fileCategory: 'Operation Conviction',
        custodyStatus: 'जेल में', remarks: 'गवाह PW-2 को समन तामील कराया गया।',
      ),
      CaseModel(
        mukadmaNo: '89/2025', crimeNo: '104/2025', year: 2025,
        sections: '65(1) BNS व 5/6 POCSO Act', parties: 'राज्य बनाम सोनू उर्फ़ दीपक',
        courtName: 'POCSO', caseStage: 'बहस', nextDate: today,
        prosecutionOfficer: 'श्रीमती कविता शर्मा (ADGC)', fileCategory: 'Operation Conviction',
        custodyStatus: 'जेल में', remarks: 'अंतिम बहस हेतु नियत।',
      ),
      CaseModel(
        mukadmaNo: '225/2024', crimeNo: '176/2024', year: 2024,
        sections: '376, 506 IPC', parties: 'राज्य बनाम अजय पाल',
        courtName: 'FTC', caseStage: 'निर्णय', nextDate: AppConstants.addDaysYmd(5),
        prosecutionOfficer: 'श्री प्रदीप दुबे (ADGC)', fileCategory: 'Operation Conviction',
        custodyStatus: 'जेल में', disposalStatus: 'सज़ा (Conviction)',
        disposalNote: '10 वर्ष कठोर कारावास व ₹50,000 अर्थदंड',
        remarks: 'दोषसिद्ध।',
      ),
    ];
    for (final s in samples) {
      await insertCase(s);
    }
  }
}
).hasMatch(vaultId)) {
        throw StateError('एक attachment recovery record अमान्य है; रजिस्टर सुरक्षित रूप से लॉक रखा गया।');
      }
      final expectedStage = await vault.stagingPathFor(vaultId);
      final expectedFile = await vault.finalPathFor(vaultId);
      if (operation['staging_path'] != expectedStage ||
          operation['file_path'] != expectedFile) {
        throw StateError('एक attachment recovery path सत्यापित नहीं हुआ; कोई फ़ाइल नहीं हटाई गई।');
      }

      final status = (operation['status'] ?? '').toString();
      if (status == 'discard_pending') {
        await vault.deleteVaultArtifacts(vaultId);
        final removed = await db.delete(
          tableAttachmentWriteJournal,
          where: 'vault_id = ? AND status = ?',
          whereArgs: [vaultId, 'discard_pending'],
        );
        if (removed != 1) {
          throw StateError('लंबित अटैचमेंट हटाने का journal पूरा नहीं हुआ।');
        }
        continue;
      }
      if (status != 'pending' && status != 'ready') {
        throw StateError('एक attachment recovery स्थिति अमान्य है; कोई फ़ाइल नहीं बदली गई।');
      }

      final existingRows = await db.query(
        tableAttachments,
        where: 'vault_id = ? AND storage_kind = ?',
        whereArgs: [vaultId, 'vault'],
      );
      if (existingRows.length > 1) {
        throw StateError('एक vault attachment के duplicate records मिले; recovery रोक दी गई।');
      }
      if (existingRows.isNotEmpty) {
        final existing = existingRows.first;
        if (existing['file_path'] != expectedFile ||
            existing['file_name'] != operation['file_name'] ||
            existing['file_type'] != operation['file_type'] ||
            existing['case_id'] != operation['case_id']) {
          throw StateError('Attachment metadata journal से मेल नहीं खाता; recovery रोक दी गई।');
        }
        if (!await vault.isAvailableVaultFile(expectedFile)) {
          throw StateError('एक saved encrypted attachment सत्यापित नहीं हुआ; कोई fallback नहीं किया गया।');
        }
        final removed = await db.delete(
          tableAttachmentWriteJournal, where: 'vault_id = ?', whereArgs: [vaultId],
        );
        if (removed != 1) throw StateError('Attachment journal पूरा नहीं हुआ।');
        continue;
      }

      if (status == 'pending') {
        final promoted = await vault.promoteStagedFile(vaultId);
        if (!promoted) {
          // Encryption did not leave a filesystem artifact. No attachment row
          // was committed, so this write intent is safe to abandon.
          final removed = await db.delete(
            tableAttachmentWriteJournal,
            where: 'vault_id = ? AND status = ?',
            whereArgs: [vaultId, 'pending'],
          );
          if (removed != 1) throw StateError('खाली pending journal साफ़ नहीं हुआ।');
          continue;
        }
      }

      if (!await vault.isAvailableVaultFile(expectedFile)) {
        throw StateError('एक pending encrypted attachment सत्यापित नहीं हुआ; ciphertext सुरक्षित रखा गया।');
      }

      final caseId = operation['case_id'] as int?;
      if (caseId == null) {
        await db.update(
          tableAttachmentWriteJournal,
          {'status': 'ready'},
          where: 'vault_id = ?',
          whereArgs: [vaultId],
        );
        continue;
      }

      await db.transaction((txn) async {
        await _ensureCaseActive(txn, caseId);
        final linked = await txn.query(
          tableAttachments,
          where: 'vault_id = ? AND storage_kind = ?',
          whereArgs: [vaultId, 'vault'],
          limit: 1,
        );
        if (linked.isEmpty) {
          final id = await txn.insert(tableAttachments, {
            'case_id': caseId,
            'file_name': operation['file_name'],
            'file_path': expectedFile,
            'file_type': operation['file_type'],
            'storage_kind': 'vault',
            'vault_id': vaultId,
          }, conflictAlgorithm: ConflictAlgorithm.abort);
          await AuditTrailService.append(
            txn,
            eventType: 'attachment.created',
            entityType: 'attachment',
            entityId: '$id',
            details: {'case_id': caseId, 'recovered': true},
          );
        } else {
          final linkedRow = linked.first;
          if (linkedRow['case_id'] != caseId ||
              linkedRow['file_path'] != expectedFile) {
            throw StateError('Recovered attachment किसी दूसरे record से जुड़ा है।');
          }
        }
        final removed = await txn.delete(
          tableAttachmentWriteJournal,
          where: 'vault_id = ?',
          whereArgs: [vaultId],
        );
        if (removed != 1) throw StateError('Recovered attachment journal commit नहीं हुआ।');
      });
    }

    await processPendingAttachmentFileDeletions();
  }

  Future<int> archiveCase(int id, {required String reason}) async {
    final cleanReason = reason.trim();
    if (id <= 0 || cleanReason.isEmpty || cleanReason.length > 1000) throw ArgumentError('आर्काइव करने का कारण लिखें।');
    final db = await database;
    return db.transaction((txn) async {
      final rows = await txn.query(tableCases, columns: ['disposal_status', 'archived_at_utc', 'deleted_at_utc'],
        where: 'id = ?', whereArgs: [id], limit: 1);
      if (rows.isEmpty) throw StateError('मुकदमा रिकॉर्ड नहीं मिला।');
      final row = rows.first;
      final status = (row['disposal_status'] ?? '').toString();
      if (row['deleted_at_utc'] != null || row['archived_at_utc'] != null) throw StateError('मुकदमा पहले से आर्काइव या रीसायकल बिन में है।');
      if (!AppConstants.disposalOptions.contains(status) || status == 'लंबित') throw StateError('केवल निस्तारित मुकदमा आर्काइव किया जा सकता है।');
      final changed = await txn.update(tableCases, {'archived_at_utc': DateTime.now().toUtc().toIso8601String()},
        where: 'id = ? AND archived_at_utc IS NULL AND deleted_at_utc IS NULL', whereArgs: [id]);
      if (changed != 1) throw StateError('आर्काइव स्थिति सुरक्षित नहीं हुई।');
      await AuditTrailService.append(txn, eventType: 'case.archived', entityType: 'case',
        entityId: '$id', details: {'reason': cleanReason, 'disposal_status': status});
      return changed;
    });
  }

  Future<int> unarchiveCase(int id, {required String reason}) async {
    final cleanReason = reason.trim();
    if (id <= 0 || cleanReason.isEmpty || cleanReason.length > 1000) throw ArgumentError('आर्काइव से वापस लाने का कारण लिखें।');
    final db = await database;
    return db.transaction((txn) async {
      final rows = await txn.query(tableCases, columns: ['archived_at_utc', 'deleted_at_utc'], where: 'id = ?', whereArgs: [id], limit: 1);
      if (rows.isEmpty || rows.first['archived_at_utc'] == null) throw StateError('आर्काइव मुकदमा नहीं मिला।');
      if (rows.first['deleted_at_utc'] != null) throw StateError('रीसायकल बिन के मुकदमे को पहले Restore करें।');
      final changed = await txn.update(tableCases, {'archived_at_utc': null},
        where: 'id = ? AND archived_at_utc IS NOT NULL AND deleted_at_utc IS NULL', whereArgs: [id]);
      if (changed == 1) {
        await AuditTrailService.append(txn, eventType: 'case.unarchived', entityType: 'case',
          entityId: '$id', details: {'reason': cleanReason});
      }
      return changed;
    });
  }

  /// Reversible delete: preserve the case ID and every related record/file.
  Future<int> deleteCase(int id, {required String reason}) async {
    final cleanReason = reason.trim();
    if (id <= 0 || cleanReason.isEmpty || cleanReason.length > 1000) throw ArgumentError('हटाने का कारण लिखें।');
    final db = await database;
    return db.transaction((txn) async {
      final rows = await txn.query(tableCases, columns: ['deleted_at_utc'], where: 'id = ?', whereArgs: [id], limit: 1);
      if (rows.isEmpty) throw StateError('मुकदमा रिकॉर्ड नहीं मिला।');
      if (rows.first['deleted_at_utc'] != null) throw StateError('मुकदमा पहले से रीसायकल बिन में है।');
      final changed = await txn.update(tableCases, {'deleted_at_utc': DateTime.now().toUtc().toIso8601String()},
        where: 'id = ? AND deleted_at_utc IS NULL', whereArgs: [id]);
      if (changed != 1) throw StateError('मुकदमा रीसायकल बिन में नहीं भेजा जा सका।');
      await AuditTrailService.append(txn, eventType: 'case.deleted', entityType: 'case', entityId: '$id',
        details: {'reason': cleanReason});
      return changed;
    });
  }

  Future<int> restoreCase(int id, {required String reason}) async {
    final cleanReason = reason.trim();
    if (id <= 0 || cleanReason.isEmpty || cleanReason.length > 1000) throw ArgumentError('Restore करने का कारण लिखें।');
    final db = await database;
    return db.transaction((txn) async {
      final rows = await txn.query(tableCases, where: 'id = ?', whereArgs: [id], limit: 1);
      if (rows.isEmpty || rows.first['deleted_at_utc'] == null) throw StateError('रीसायकल बिन का मुकदमा नहीं मिला।');
      final item = CaseModel.fromMap(Map<String, dynamic>.from(rows.first));
      await _rejectDuplicate(txn, item);
      final changed = await txn.update(tableCases, {'deleted_at_utc': null},
        where: 'id = ? AND deleted_at_utc IS NOT NULL', whereArgs: [id]);
      if (changed != 1) throw StateError('मुकदमा Restore नहीं हो सका।');
      await AuditTrailService.append(txn, eventType: 'case.restored', entityType: 'case', entityId: '$id',
        details: {'reason': cleanReason});
      return changed;
    });
  }

  /// Permanent purge is recycle-bin-only and needs typed confirmation plus reason.
  Future<int> purgeCase(int id, {required String confirmationPhrase, required String reason}) async {
    final cleanReason = reason.trim();
    if (confirmationPhrase != 'PERMANENTLY DELETE') throw ArgumentError('स्थायी हटाने की पुष्टि सही नहीं है।');
    if (id <= 0 || cleanReason.isEmpty || cleanReason.length > 1000) throw ArgumentError('स्थायी हटाने का कारण लिखें।');
    final db = await database;
    final purged = await db.transaction((txn) async {
      final rows = await txn.query(tableCases, where: 'id = ? AND deleted_at_utc IS NOT NULL', whereArgs: [id], limit: 1);
      if (rows.isEmpty) throw StateError('स्थायी रूप से हटाने के लिए रिकॉर्ड रीसायकल बिन में होना चाहिए।');
      final attachments = await txn.query(tableAttachments, columns: ['file_path', 'storage_kind'], where: 'case_id = ?', whereArgs: [id]);
      final counts = <String, int>{
        'hearing_count': Sqflite.firstIntValue(await txn.rawQuery('SELECT COUNT(*) FROM $tableHistory WHERE case_id = ?', [id])) ?? 0,
        'witness_count': Sqflite.firstIntValue(await txn.rawQuery('SELECT COUNT(*) FROM $tableWitnesses WHERE case_id = ?', [id])) ?? 0,
        'accused_count': Sqflite.firstIntValue(await txn.rawQuery('SELECT COUNT(*) FROM $tableAccused WHERE case_id = ?', [id])) ?? 0,
        'checklist_count': Sqflite.firstIntValue(await txn.rawQuery('SELECT COUNT(*) FROM $tableCaseChecklistItems WHERE case_id = ?', [id])) ?? 0,
        'related_case_count': Sqflite.firstIntValue(await txn.rawQuery('SELECT COUNT(*) FROM $tableRelatedCases WHERE case_id = ? OR related_case_id = ?', [id, id])) ?? 0,
      };
      await AuditTrailService.append(txn, eventType: 'case.purged', entityType: 'case', entityId: '$id',
        details: {'reason': cleanReason, 'attachment_count': attachments.length, ...counts});
      await _queueAttachmentFileDeletions(txn, attachments);
      // Remove both incoming and outgoing links before physically deleting the case.
      await txn.delete(tableRelatedCases, where: 'case_id = ? OR related_case_id = ?', whereArgs: [id, id]);
      await txn.delete(tableHistory, where: 'case_id = ?', whereArgs: [id]);
      await txn.delete(tableCaseChecklistItems, where: 'case_id = ?', whereArgs: [id]);
      await txn.delete(tableWitnesses, where: 'case_id = ?', whereArgs: [id]);
      await txn.delete(tableAccused, where: 'case_id = ?', whereArgs: [id]);
      await txn.delete(tableAttachments, where: 'case_id = ?', whereArgs: [id]);
      final deleted = await txn.delete(tableCases, where: 'id = ?', whereArgs: [id]);
      if (deleted != 1) throw StateError('रिकॉर्ड स्थायी रूप से हटाया नहीं जा सका।');
      return deleted;
    });
    await processPendingAttachmentFileDeletions();
    return purged;
  }

  /// Legacy bulk delete now moves every record to the reversible recycle bin.
  Future<void> deleteAllCases({String reason = 'Bulk register delete'}) async {
    final cleanReason = reason.trim();
    if (cleanReason.isEmpty || cleanReason.length > 1000) throw ArgumentError('सभी मुकदमों को हटाने का कारण लिखें।');
    final db = await database;
    await db.transaction((txn) async {
      final count = Sqflite.firstIntValue(await txn.rawQuery('SELECT COUNT(*) FROM $tableCases WHERE deleted_at_utc IS NULL')) ?? 0;
      if (count == 0) return;
      await txn.update(tableCases, {'deleted_at_utc': DateTime.now().toUtc().toIso8601String()}, where: 'deleted_at_utc IS NULL');
      await AuditTrailService.append(txn, eventType: 'case.deleted_all', entityType: 'register',
        details: {'case_count': count, 'reason': cleanReason});
    });
  }

  /// Returns a consistent snapshot of every user-data table for a full backup.
  Future<Map<String, List<Map<String, Object?>>>> exportBackupTables() async {
    final db = await database;
    return db.transaction((txn) async {
      await AuditTrailService.append(txn, eventType: 'backup.export', entityType: 'backup',
        details: const {'format': 'database_snapshot'});
      final cases = await txn.query(tableCases, orderBy: 'id ASC');
      final accused = await txn.query(tableAccused, orderBy: 'id ASC');
      final witnesses = await txn.query(tableWitnesses, orderBy: 'id ASC');
      final history = await txn.query(tableHistory, orderBy: 'id ASC');
      final attachments = await txn.query(tableAttachments, orderBy: 'id ASC');
      final pairviTasks = await txn.query(tablePairviTasks, orderBy: 'id ASC');
      final relatedCases = await txn.query(tableRelatedCases, orderBy: 'case_id ASC, related_case_id ASC');
      return {
        'cases': cases,
        'case_related_cases': relatedCases,
        'accused': accused,
        'witnesses': witnesses,
        'hearing_history': history,
        'attachments': attachments,
        'pairvi_tasks': pairviTasks,
        AuditTrailService.tableName: await txn.query(
          AuditTrailService.tableName,
          orderBy: 'id ASC',
        ),
      };
    });
  }

  Future<List<String>> getAllAttachmentPaths() async {
    final db = await database;
    final rows = await db.query(tableAttachments, columns: ['file_path']);
    return rows.map((row) => (row['file_path'] ?? '').toString())
        .where((path) => path.isNotEmpty).toList();
  }

  /// Replaces all user data atomically. Attachment paths are mapped to files
  /// already copied and verified in the app's private documents directory.
  Future<void> restoreBackupTables(
    Map<String, dynamic> data,
    Map<String, String> restoredAttachmentPaths,
  ) async {
    final db = await database;
    List<Map<String, Object?>> rows(String key) {
      final value = data[key];
      if (value is! List) throw FormatException('बैकअप में $key सूची उपलब्ध नहीं है');
      return value.map((row) {
        if (row is! Map) throw FormatException('बैकअप में $key का रिकॉर्ड अमान्य है');
        return Map<String, Object?>.from(row);
      }).toList();
    }

    final cases = rows('cases');
    final accused = rows('accused');
    final witnesses = rows('witnesses');
    final history = rows('hearing_history');
    final attachments = rows('attachments');
    final pairviTasks = data['pairvi_tasks'] == null
        ? <Map<String, Object?>>[]
        : rows('pairvi_tasks');
    final caseChecklistItems = data['case_checklist_items'] == null
        ? <Map<String, Object?>>[]
        : rows('case_checklist_items');
    final relatedCases = data['case_related_cases'] == null
        ? <Map<String, Object?>>[]
        : rows('case_related_cases');

    await db.transaction((txn) async {
      await txn.delete(tablePairviTasks);
      await txn.delete(tableRelatedCases);
      await txn.delete(tableCaseChecklistItems);
      await txn.delete(tableAttachments);
      await txn.delete(tableHistory);
      await txn.delete(tableWitnesses);
      await txn.delete(tableAccused);
      await txn.delete(tableCases);

      Future<void> insertRows(String table, List<Map<String, Object?>> values) async {
        for (final row in values) {
          await txn.insert(table, row, conflictAlgorithm: ConflictAlgorithm.abort);
        }
      }

      await insertRows(tableCases, cases);
      await insertRows(tableRelatedCases, relatedCases);
      await insertRows(tableAccused, accused);
      await insertRows(tableWitnesses, witnesses);
      await insertRows(tableHistory, history);
      await insertRows(tablePairviTasks, pairviTasks);
      await insertRows(tableCaseChecklistItems, caseChecklistItems);

      for (final row in attachments) {
        final archivePath = (row['file_path'] ?? '').toString();
        final localPath = restoredAttachmentPaths[archivePath];
        if (localPath == null) {
          throw const FormatException('बैकअप की अटैचमेंट फ़ाइल उपलब्ध नहीं है');
        }
        row['file_path'] = localPath;
        await txn.insert(tableAttachments, row, conflictAlgorithm: ConflictAlgorithm.abort);
      }
      await AuditTrailService.append(txn, eventType: 'backup.restored', entityType: 'backup',
        details: {'case_count': cases.length});
    });
  }

  // CSV contains case rows only. Never delete related records during CSV import.
  Future<int> importCases(List<CaseModel> items) async {
    final db = await database;
    return db.transaction((txn) async {
      int count = 0;
      for (final item in items) {
        await _rejectDuplicate(txn, item);
        final map = item.toMap()..remove('id');
        final caseId = await txn.insert(
          tableCases,
          map,
          conflictAlgorithm: ConflictAlgorithm.abort,
        );
        await AuditTrailService.append(
          txn,
          eventType: 'case.imported',
          entityType: 'case',
          entityId: '$caseId',
          details: const {'source': 'csv'},
        );
        count++;
      }
      return count;
    });
  }

  // Hearing History CRUD
  Future<int> addHearingHistory(HearingHistoryItem item) async {
    final db = await database;
    return db.transaction((txn) async {
      await _ensureCaseActive(txn, item.caseId);
      final id = await txn.insert(tableHistory, item.toMap()..remove('id'));
      await AuditTrailService.append(txn, eventType: 'hearing.created', entityType: 'hearing',
        entityId: '$id', details: {'case_id': item.caseId});
      return id;
    });
  }

  Future<void> addHearingEntryAndUpdateCase(HearingHistoryItem item, {required String nextDate, required String caseStage}) async {
    final db = await database;
    await db.transaction((txn) async {
      await _ensureCaseActive(txn, item.caseId);
      await txn.insert(tableHistory, item.toMap()..remove('id'));
      final updated = await txn.update(tableCases, {'next_date': nextDate, 'case_stage': caseStage}, where: 'id = ?', whereArgs: [item.caseId]);
      if (updated != 1) throw StateError('मुकदमा रिकॉर्ड नहीं मिला; कार्यवाही सुरक्षित नहीं हुई');
      await AuditTrailService.append(txn, eventType: 'hearing.created', entityType: 'hearing',
        details: {'case_id': item.caseId});
    });
  }

  Future<List<HearingHistoryItem>> getHearingHistory(int caseId) async {
    final db = await database;
    final rows = await db.query(tableHistory, where: 'case_id = ?', whereArgs: [caseId], orderBy: 'hearing_date DESC, id DESC');
    return rows.map(HearingHistoryItem.fromMap).toList();
  }

  // Witness CRUD
  Future<void> replaceAccusedForCase(int caseId, List<AccusedItem> list) async {
    final db = await database;
    await db.transaction((txn) async {
      await _ensureCaseActive(txn, caseId);
      await txn.delete(tableAccused, where: 'case_id = ?', whereArgs: [caseId]);
      for (final a in list) {
        await txn.insert(tableAccused, a.toMap()..remove('id'));
      }
      await AuditTrailService.append(txn, eventType: 'accused.replaced', entityType: 'accused_group',
        entityId: '$caseId', details: {'count': list.length});
    });
  }

  Future<List<AccusedItem>> getAccused(int caseId) async {
    final db = await database;
    final rows = await db.query(tableAccused, where: 'case_id = ?', whereArgs: [caseId], orderBy: 'id ASC');
    return rows.map(AccusedItem.fromMap).toList();
  }

  Future<int> updateWitnessExamStatus(int id, String examStatus) async {
    final db = await database;
    return db.transaction((txn) async {
      final rows = await txn.query(tableWitnesses, columns: ['case_id'], where: 'id = ?', whereArgs: [id], limit: 1);
      if (rows.isEmpty) return 0;
      await _ensureCaseActive(txn, rows.first['case_id'] as int);
      final changed = await txn.update(tableWitnesses, {'exam_status': examStatus}, where: 'id = ?', whereArgs: [id]);
      if (changed > 0) {
        await AuditTrailService.append(txn, eventType: 'witness.updated', entityType: 'witness',
          entityId: '$id', details: const {'field': 'exam_status'});
      }
      return changed;
    });
  }

  Future<void> replaceWitnessesForCase(int caseId, List<WitnessItem> list) async {
    final db = await database;
    await db.transaction((txn) async {
      await _ensureCaseActive(txn, caseId);
      await txn.delete(tableWitnesses, where: 'case_id = ?', whereArgs: [caseId]);
      for (final w in list) {
        await txn.insert(tableWitnesses, w.toMap()..remove('id'));
      }
      await AuditTrailService.append(txn, eventType: 'witnesses.replaced', entityType: 'witness_group',
        entityId: '$caseId', details: {'count': list.length});
    });
  }

  Future<int> addWitness(WitnessItem item) async {
    final db = await database;
    return db.transaction((txn) async {
      await _ensureCaseActive(txn, item.caseId);
      final id = await txn.insert(tableWitnesses, item.toMap()..remove('id'));
      await AuditTrailService.append(txn, eventType: 'witness.created', entityType: 'witness',
        entityId: '$id', details: {'case_id': item.caseId});
      return id;
    });
  }

  Future<int> updateWitnessStatus(int id, String status) async {
    final db = await database;
    return db.transaction((txn) async {
      final rows = await txn.query(tableWitnesses, columns: ['case_id'], where: 'id = ?', whereArgs: [id], limit: 1);
      if (rows.isEmpty) return 0;
      await _ensureCaseActive(txn, rows.first['case_id'] as int);
      final changed = await txn.update(tableWitnesses, {'summon_status': status}, where: 'id = ?', whereArgs: [id]);
      if (changed > 0) {
        await AuditTrailService.append(txn, eventType: 'witness.updated', entityType: 'witness',
          entityId: '$id', details: const {'field': 'summon_status'});
      }
      return changed;
    });
  }

  Future<int> deleteWitness(int id) async {
    final db = await database;
    return db.transaction((txn) async {
      final rows = await txn.query(tableWitnesses, columns: ['case_id'], where: 'id = ?', whereArgs: [id], limit: 1);
      if (rows.isEmpty) return 0;
      await _ensureCaseActive(txn, rows.first['case_id'] as int);
      final deleted = await txn.delete(tableWitnesses, where: 'id = ?', whereArgs: [id]);
      if (deleted > 0) {
        await AuditTrailService.append(txn, eventType: 'witness.deleted', entityType: 'witness', entityId: '$id');
      }
      return deleted;
    });
  }

  Future<List<WitnessItem>> getWitnesses(int caseId) async {
    final db = await database;
    final rows = await db.query(tableWitnesses, where: 'case_id = ?', whereArgs: [caseId], orderBy: 'id ASC');
    return rows.map(WitnessItem.fromMap).toList();
  }

  // Attachment CRUD
  Future<int> addAttachment(AttachmentItem item) async {
    final db = await database;
    return db.transaction((txn) async {
      await _ensureCaseActive(txn, item.caseId);
      final id = await txn.insert(tableAttachments, item.toMap()..remove('id'));
      await AuditTrailService.append(txn, eventType: 'attachment.created', entityType: 'attachment',
        entityId: '$id', details: {'case_id': item.caseId});
      return id;
    });
  }

  Future<int> deleteAttachment(int id) async {
    final db = await database;
    final deleted = await db.transaction((txn) async {
      final rows = await txn.query(
        tableAttachments,
        columns: ['case_id', 'file_path', 'storage_kind'],
        where: 'id = ?',
        whereArgs: [id],
        limit: 1,
      );
      if (rows.isEmpty) return 0;
      await _ensureCaseActive(txn, rows.first['case_id'] as int);
      await _queueAttachmentFileDeletions(txn, rows);
      final deleted = await txn.delete(tableAttachments, where: 'id = ?', whereArgs: [id]);
      if (deleted > 0) {
        await AuditTrailService.append(txn, eventType: 'attachment.deleted', entityType: 'attachment', entityId: '$id');
      }
      return deleted;
    });
    await processPendingAttachmentFileDeletions();
    return deleted;
  }

  Future<int> renameAttachment(int id, String fileName, String filePath) async {
    final db = await database;
    return db.transaction((txn) async {
      final rows = await txn.query(tableAttachments, columns: ['case_id'], where: 'id = ?', whereArgs: [id], limit: 1);
      if (rows.isEmpty) return 0;
      await _ensureCaseActive(txn, rows.first['case_id'] as int);
      final changed = await txn.update(
        tableAttachments, {'file_name': fileName, 'file_path': filePath},
        where: 'id = ?', whereArgs: [id],
      );
      if (changed > 0) {
        await AuditTrailService.append(txn, eventType: 'attachment.renamed',
          entityType: 'attachment', entityId: '$id');
      }
      return changed;
    });
  }

  Future<List<AttachmentItem>> getAttachments(int caseId) async {
    final db = await database;
    final rows = await db.query(tableAttachments, where: 'case_id = ?', whereArgs: [caseId], orderBy: 'id DESC');
    return rows.map(AttachmentItem.fromMap).toList();
  }

  Future<List<CaseModel>> _getLifecycleCases({required String where, String? query, bool ascending = true}) async {
    final db = await database;
    final clauses = <String>[where];
    final args = <Object?>[];
    if (query != null && query.trim().isNotEmpty) {
      final like = '%${query.trim()}%';
      clauses.add('(mukadma_no LIKE ? OR crime_no LIKE ? OR sections LIKE ? OR parties LIKE ? OR prosecution_officer LIKE ? OR remarks LIKE ? OR EXISTS (SELECT 1 FROM $tableAccused a WHERE a.case_id = $tableCases.id AND a.name LIKE ?) OR EXISTS (SELECT 1 FROM $tableWitnesses w WHERE w.case_id = $tableCases.id AND w.name LIKE ?))');
      args.addAll([like, like, like, like, like, like, like, like]);
    }
    final rows = await db.query(tableCases, where: clauses.join(' AND '),
      whereArgs: args.isEmpty ? null : args, orderBy: 'next_date ${ascending ? 'ASC' : 'DESC'}, id DESC');
    return rows.map(CaseModel.fromMap).toList();
  }

  Future<List<CaseModel>> getArchivedCases({String? query, bool ascending = true}) =>
      _getLifecycleCases(where: 'archived_at_utc IS NOT NULL AND deleted_at_utc IS NULL',
        query: query, ascending: ascending);

  Future<List<CaseModel>> getDeletedCases({String? query, bool ascending = true}) =>
      _getLifecycleCases(where: 'deleted_at_utc IS NOT NULL', query: query, ascending: ascending);

  Future<int> getArchivedCaseCount() async {
    final db = await database;
    return Sqflite.firstIntValue(await db.rawQuery(
      'SELECT COUNT(*) FROM $tableCases WHERE archived_at_utc IS NOT NULL AND deleted_at_utc IS NULL')) ?? 0;
  }

  Future<int> getDeletedCaseCount() async {
    final db = await database;
    return Sqflite.firstIntValue(await db.rawQuery(
      'SELECT COUNT(*) FROM $tableCases WHERE deleted_at_utc IS NOT NULL')) ?? 0;
  }

  Future<List<CaseModel>> getFilteredCases({
    String? query, String? dateFrom, String? dateTo, bool overdueOnly = false,
    String? courtName, String? caseStage, String? fileCategory,
    String? custodyStatus, String? disposalStatus, String? summonStatus,
    int? year, bool ascending = true,
  }) async {
    final db = await database;
    final where = <String>['archived_at_utc IS NULL', 'deleted_at_utc IS NULL'];
    final args = <Object?>[];

    if (overdueOnly) {
      where.add("date(next_date) = next_date AND next_date < ? AND disposal_status = 'लंबित' AND COALESCE(NULLIF(TRIM(pairvi_done_date), ''), '') < next_date");
      args.add(AppConstants.todayYmd());
    } else {
      // Date-bounded register lists use the same valid ISO-date rule as the dashboard.
      if ((dateFrom != null && dateFrom.isNotEmpty) ||
          (dateTo != null && dateTo.isNotEmpty)) {
        where.add('date(next_date) = next_date');
      }
      if (dateFrom != null && dateFrom.isNotEmpty) { where.add('next_date >= ?'); args.add(dateFrom); }
      if (dateTo != null && dateTo.isNotEmpty) { where.add('next_date <= ?'); args.add(dateTo); }
    }
    if (courtName != null && courtName.isNotEmpty) { where.add('court_name = ?'); args.add(courtName); }
    if (caseStage != null && caseStage.isNotEmpty) { where.add('case_stage = ?'); args.add(caseStage); }
    if (fileCategory != null && fileCategory.isNotEmpty) { where.add('file_category = ?'); args.add(fileCategory); }
    if (custodyStatus != null && custodyStatus.isNotEmpty) { where.add('custody_status = ?'); args.add(custodyStatus); }
    if (disposalStatus != null && disposalStatus.isNotEmpty) { where.add('disposal_status = ?'); args.add(disposalStatus); }
    if (summonStatus != null && summonStatus.isNotEmpty) {
      where.add("COALESCE(NULLIF(TRIM(summon_status), ''), 'अनिर्दिष्ट') = ?");
      args.add(summonStatus);
    }
    if (year != null) { where.add('year = ?'); args.add(year); }
    if (query != null && query.trim().isNotEmpty) {
      final like = '%${query.trim()}%';
      where.add('(mukadma_no LIKE ? OR crime_no LIKE ? OR sections LIKE ? OR parties LIKE ? OR prosecution_officer LIKE ? OR remarks LIKE ? OR EXISTS (SELECT 1 FROM $tableAccused a WHERE a.case_id = $tableCases.id AND a.name LIKE ?) OR EXISTS (SELECT 1 FROM $tableWitnesses w WHERE w.case_id = $tableCases.id AND w.name LIKE ?))');
      args.addAll([like, like, like, like, like, like, like, like]);
    }

    final rows = await db.query(
      tableCases,
      where: where.isEmpty ? null : where.join(' AND '),
      whereArgs: args.isEmpty ? null : args,
      orderBy: 'next_date ${ascending ? 'ASC' : 'DESC'}, id DESC',
    );
    return rows.map(CaseModel.fromMap).toList();
  }

  Future<int> addPairviTask({
    required String title,
    required String priority,
    required String dueDate,
    String? reminderAtUtc,
  }) async {
    final cleanTitle = title.trim();
    if (cleanTitle.isEmpty || cleanTitle.length > 120) {
      throw ArgumentError('कार्य का नाम 1 से 120 अक्षरों के बीच होना चाहिए।');
    }
    if (!const {'high', 'normal', 'low'}.contains(priority)) {
      throw ArgumentError('कार्य की प्राथमिकता अमान्य है।');
    }
    if (!_isValidYmd(dueDate)) {
      throw ArgumentError('कार्य की नियत तारीख़ अमान्य है।');
    }
    if (reminderAtUtc != null &&
        (DateTime.tryParse(reminderAtUtc) == null ||
            !DateTime.parse(reminderAtUtc).isUtc)) {
      throw ArgumentError('रिमाइंडर का समय UTC प्रारूप में होना चाहिए।');
    }

    final db = await database;
    final now = DateTime.now().toUtc().toIso8601String();
    return db.transaction((txn) async {
      final id = await txn.insert(tablePairviTasks, {
        'title': cleanTitle,
        'priority': priority,
        'due_date': dueDate,
        'is_done': 0,
        'reminder_at_utc': reminderAtUtc,
        'created_at_utc': now,
        'updated_at_utc': now,
      });
      await AuditTrailService.append(
        txn,
        eventType: 'task.created',
        entityType: 'task',
        entityId: '$id',
        details: {'priority': priority, 'reminder_enabled': reminderAtUtc != null},
      );
      return id;
    });
  }

  Future<int> updatePairviTask({
    required int id,
    required String title,
    required String priority,
    required String dueDate,
    String? reminderAtUtc,
  }) async {
    final cleanTitle = title.trim();
    if (id <= 0 || cleanTitle.isEmpty || cleanTitle.length > 120) {
      throw ArgumentError('कार्य विवरण अमान्य है।');
    }
    if (!const {'high', 'normal', 'low'}.contains(priority)) {
      throw ArgumentError('कार्य की प्राथमिकता अमान्य है।');
    }
    if (!_isValidYmd(dueDate)) {
      throw ArgumentError('कार्य की नियत तारीख़ अमान्य है।');
    }
    if (reminderAtUtc != null &&
        (DateTime.tryParse(reminderAtUtc) == null ||
            !DateTime.parse(reminderAtUtc).isUtc)) {
      throw ArgumentError('रिमाइंडर का समय UTC प्रारूप में होना चाहिए।');
    }

    final db = await database;
    return db.transaction((txn) async {
      final changed = await txn.update(
        tablePairviTasks,
        {
          'title': cleanTitle,
          'priority': priority,
          'due_date': dueDate,
          'reminder_at_utc': reminderAtUtc,
          'updated_at_utc': DateTime.now().toUtc().toIso8601String(),
        },
        where: 'id = ?',
        whereArgs: [id],
      );
      if (changed > 0) {
        await AuditTrailService.append(
          txn,
          eventType: 'task.updated',
          entityType: 'task',
          entityId: '$id',
          details: {'priority': priority, 'reminder_enabled': reminderAtUtc != null},
        );
      }
      return changed;
    });
  }

  Future<int> setPairviTaskDone(int id, bool isDone) async {
    final db = await database;
    return db.transaction((txn) async {
      final changed = await txn.update(
        tablePairviTasks,
        {
          'is_done': isDone ? 1 : 0,
          'updated_at_utc': DateTime.now().toUtc().toIso8601String(),
        },
        where: 'id = ?',
        whereArgs: [id],
      );
      if (changed > 0) {
        await AuditTrailService.append(
          txn,
          eventType: isDone ? 'task.completed' : 'task.reopened',
          entityType: 'task',
          entityId: '$id',
        );
      }
      return changed;
    });
  }

  Future<int> deletePairviTask(int id) async {
    final db = await database;
    return db.transaction((txn) async {
      final deleted = await txn.delete(
        tablePairviTasks,
        where: 'id = ?',
        whereArgs: [id],
      );
      if (deleted > 0) {
        await AuditTrailService.append(
          txn,
          eventType: 'task.deleted',
          entityType: 'task',
          entityId: '$id',
        );
      }
      return deleted;
    });
  }

  Future<List<PairviTask>> getPairviTasks({
    int limit = 40,
    int offset = 0,
  }) async {
    final db = await database;
    final safeLimit = limit.clamp(1, 500).toInt();
    final safeOffset = offset < 0 ? 0 : offset;
    final rows = await db.query(
      tablePairviTasks,
      orderBy: "is_done ASC, CASE priority WHEN 'high' THEN 0 WHEN 'normal' THEN 1 ELSE 2 END, due_date ASC, id DESC",
      limit: safeLimit,
      offset: safeOffset,
    );
    return rows.map(PairviTask.fromMap).toList();
  }

  bool _isValidYmd(String value) {
    if (!RegExp(r'^\d{4}-\d{2}-\d{2}$').hasMatch(value)) return false;
    final parsed = DateTime.tryParse(value);
    return parsed != null && AppConstants.toYmd(parsed) == value;
  }

  Future<DashboardSummary> getDashboardSummary() async {
    final db = await database;
    final today = AppConstants.todayYmd();
    final weekEnd = AppConstants.addDaysYmd(7);

    // Keep all dashboard headline counts in one aggregate query so the
    // displayed totals use the same database snapshot and predicates.
    final aggregate = await db.rawQuery('''
      SELECT
        COUNT(*) AS total_count,
        SUM(CASE
          WHEN disposal_status = 'लंबित'
            AND date(next_date) = next_date
            AND next_date < ?
            AND COALESCE(NULLIF(TRIM(pairvi_done_date), ''), '') < next_date
          THEN 1 ELSE 0 END) AS overdue_count,
        SUM(CASE
          WHEN disposal_status NOT IN ('लंबित', 'सज़ा (Conviction)', 'दोषमुक्ति (Acquittal)', 'अन्य निस्तारण')
            OR disposal_status IS NULL OR TRIM(disposal_status) = ''
          THEN 1 ELSE 0 END) AS unknown_status_count,
        SUM(CASE
          WHEN next_date IS NULL OR TRIM(next_date) = ''
            OR date(next_date) IS NULL OR date(next_date) != next_date
          THEN 1 ELSE 0 END) AS unknown_date_count,
        SUM(CASE
          WHEN disposal_status = 'लंबित' AND date(next_date) = next_date AND next_date = ?
          THEN 1 ELSE 0 END) AS today_count,
        SUM(CASE
          WHEN disposal_status = 'लंबित' AND date(next_date) = next_date AND next_date > ? AND next_date <= ?
          THEN 1 ELSE 0 END) AS next7_count
      FROM $tableCases
      WHERE archived_at_utc IS NULL AND deleted_at_utc IS NULL
    ''', [today, today, today, weekEnd]);
    final counts = aggregate.single;

    final todayRows = await db.query(
      tableCases,
      where: "archived_at_utc IS NULL AND deleted_at_utc IS NULL AND date(next_date) = next_date AND next_date = ? AND disposal_status = 'लंबित'",
      whereArgs: [today],
      orderBy: 'court_name ASC, id DESC',
    );
    final upcomingRows = await db.query(
      tableCases,
      where: "archived_at_utc IS NULL AND deleted_at_utc IS NULL AND date(next_date) = next_date AND next_date > ? AND next_date <= ? AND disposal_status = 'लंबित'",
      whereArgs: [today, weekEnd],
      orderBy: 'next_date ASC, court_name ASC, id DESC',
    );

    int count(String key) => (counts[key] as num?)?.toInt() ?? 0;
    return DashboardSummary(
      totalCount: count('total_count'),
      todayCount: count('today_count'),
      next7DaysCount: count('next7_count'),
      overdueCount: count('overdue_count'),
      unknownStatusCount: count('unknown_status_count'),
      unknownDateCount: count('unknown_date_count'),
      todayCases: todayRows.map(CaseModel.fromMap).toList(),
      upcomingCases: upcomingRows.map(CaseModel.fromMap).toList(),
    );
  }

  Future<List<StatItem>> getGroupedCounts(String column) async {
    const allowed = {
      'court_name', 'year', 'case_stage', 'file_category',
      'disposal_status', 'custody_status', 'summon_status',
      'prosecution_officer', 'suchna_tag',
    };
    if (!allowed.contains(column)) return [];
    try {
      final db = await database;
      final labelExpr = column == 'year'
          ? 'CAST(year AS TEXT)'
          : "COALESCE(NULLIF(TRIM($column), ''), 'अनिर्दिष्ट')";
      final orderBy = column == 'year' ? 'year DESC' : 'total DESC';
      final rows = await db.rawQuery(
        'SELECT $labelExpr AS label, COUNT(*) AS total FROM $tableCases WHERE archived_at_utc IS NULL AND deleted_at_utc IS NULL GROUP BY $labelExpr ORDER BY $orderBy',
      );
      return rows
          .map((r) => StatItem(label: '${r['label'] ?? 'अनिर्दिष्ट'}', count: (r['total'] as int?) ?? 0))
          .toList();
    } catch (_) {
      return [];
    }
  }

  Future<List<int>> getDistinctYears() async {
    final db = await database;
    final rows = await db.rawQuery('SELECT DISTINCT year FROM $tableCases WHERE archived_at_utc IS NULL AND deleted_at_utc IS NULL ORDER BY year DESC');
    return rows.map((r) => (r['year'] as int?) ?? 0).where((y) => y > 0).toList();
  }

  Future<void> insertSampleCases() async {
    final today = AppConstants.todayYmd();
    final samples = [
      CaseModel(
        mukadmaNo: '142/2025', crimeNo: '218/2024', year: 2024,
        sections: '103(1), 3(5) BNS', parties: 'राज्य बनाम राजेश कुमार आदि',
        courtName: 'ASJ', caseStage: 'साक्ष्य', nextDate: today,
        prosecutionOfficer: 'श्री अनिल मिश्रा (DGC)', fileCategory: 'Operation Conviction',
        custodyStatus: 'जेल में', remarks: 'गवाह PW-2 को समन तामील कराया गया।',
      ),
      CaseModel(
        mukadmaNo: '89/2025', crimeNo: '104/2025', year: 2025,
        sections: '65(1) BNS व 5/6 POCSO Act', parties: 'राज्य बनाम सोनू उर्फ़ दीपक',
        courtName: 'POCSO', caseStage: 'बहस', nextDate: today,
        prosecutionOfficer: 'श्रीमती कविता शर्मा (ADGC)', fileCategory: 'Operation Conviction',
        custodyStatus: 'जेल में', remarks: 'अंतिम बहस हेतु नियत।',
      ),
      CaseModel(
        mukadmaNo: '225/2024', crimeNo: '176/2024', year: 2024,
        sections: '376, 506 IPC', parties: 'राज्य बनाम अजय पाल',
        courtName: 'FTC', caseStage: 'निर्णय', nextDate: AppConstants.addDaysYmd(5),
        prosecutionOfficer: 'श्री प्रदीप दुबे (ADGC)', fileCategory: 'Operation Conviction',
        custodyStatus: 'जेल में', disposalStatus: 'सज़ा (Conviction)',
        disposalNote: '10 वर्ष कठोर कारावास व ₹50,000 अर्थदंड',
        remarks: 'दोषसिद्ध।',
      ),
    ];
    for (final s in samples) {
      await insertCase(s);
    }
  }
}
).hasMatch(vaultId)) {
      throw ArgumentError('अटैचमेंट पहचान अमान्य है।');
    }
    final db = await database;
    final shouldReconcile = await db.transaction((txn) async {
      final rows = await txn.query(
        tableAttachmentWriteJournal,
        columns: ['status'],
        where: 'vault_id = ?',
        whereArgs: [vaultId],
        limit: 1,
      );
      if (rows.isEmpty) return false;
      if (rows.first['status'] != 'discard_pending') {
        await txn.update(
          tableAttachmentWriteJournal,
          {'status': 'discard_pending'},
          where: 'vault_id = ?',
          whereArgs: [vaultId],
        );
        await AuditTrailService.append(
          txn,
          eventType: 'attachment.staged_discarded',
          entityType: 'attachment',
          entityId: vaultId,
          details: const {'source': 'user_action'},
        );
      }
      return true;
    });
    if (shouldReconcile) await reconcilePendingAttachmentFileOperations();
  }

  Future<int> archiveCase(int id, {required String reason}) async {
    final cleanReason = reason.trim();
    if (id <= 0 || cleanReason.isEmpty || cleanReason.length > 1000) throw ArgumentError('आर्काइव करने का कारण लिखें।');
    final db = await database;
    return db.transaction((txn) async {
      final rows = await txn.query(tableCases, columns: ['disposal_status', 'archived_at_utc', 'deleted_at_utc'],
        where: 'id = ?', whereArgs: [id], limit: 1);
      if (rows.isEmpty) throw StateError('मुकदमा रिकॉर्ड नहीं मिला।');
      final row = rows.first;
      final status = (row['disposal_status'] ?? '').toString();
      if (row['deleted_at_utc'] != null || row['archived_at_utc'] != null) throw StateError('मुकदमा पहले से आर्काइव या रीसायकल बिन में है।');
      if (!AppConstants.disposalOptions.contains(status) || status == 'लंबित') throw StateError('केवल निस्तारित मुकदमा आर्काइव किया जा सकता है।');
      final changed = await txn.update(tableCases, {'archived_at_utc': DateTime.now().toUtc().toIso8601String()},
        where: 'id = ? AND archived_at_utc IS NULL AND deleted_at_utc IS NULL', whereArgs: [id]);
      if (changed != 1) throw StateError('आर्काइव स्थिति सुरक्षित नहीं हुई।');
      await AuditTrailService.append(txn, eventType: 'case.archived', entityType: 'case',
        entityId: '$id', details: {'reason': cleanReason, 'disposal_status': status});
      return changed;
    });
  }

  Future<int> unarchiveCase(int id, {required String reason}) async {
    final cleanReason = reason.trim();
    if (id <= 0 || cleanReason.isEmpty || cleanReason.length > 1000) throw ArgumentError('आर्काइव से वापस लाने का कारण लिखें।');
    final db = await database;
    return db.transaction((txn) async {
      final rows = await txn.query(tableCases, columns: ['archived_at_utc', 'deleted_at_utc'], where: 'id = ?', whereArgs: [id], limit: 1);
      if (rows.isEmpty || rows.first['archived_at_utc'] == null) throw StateError('आर्काइव मुकदमा नहीं मिला।');
      if (rows.first['deleted_at_utc'] != null) throw StateError('रीसायकल बिन के मुकदमे को पहले Restore करें।');
      final changed = await txn.update(tableCases, {'archived_at_utc': null},
        where: 'id = ? AND archived_at_utc IS NOT NULL AND deleted_at_utc IS NULL', whereArgs: [id]);
      if (changed == 1) {
        await AuditTrailService.append(txn, eventType: 'case.unarchived', entityType: 'case',
          entityId: '$id', details: {'reason': cleanReason});
      }
      return changed;
    });
  }

  /// Reversible delete: preserve the case ID and every related record/file.
  Future<int> deleteCase(int id, {required String reason}) async {
    final cleanReason = reason.trim();
    if (id <= 0 || cleanReason.isEmpty || cleanReason.length > 1000) throw ArgumentError('हटाने का कारण लिखें।');
    final db = await database;
    return db.transaction((txn) async {
      final rows = await txn.query(tableCases, columns: ['deleted_at_utc'], where: 'id = ?', whereArgs: [id], limit: 1);
      if (rows.isEmpty) throw StateError('मुकदमा रिकॉर्ड नहीं मिला।');
      if (rows.first['deleted_at_utc'] != null) throw StateError('मुकदमा पहले से रीसायकल बिन में है।');
      final changed = await txn.update(tableCases, {'deleted_at_utc': DateTime.now().toUtc().toIso8601String()},
        where: 'id = ? AND deleted_at_utc IS NULL', whereArgs: [id]);
      if (changed != 1) throw StateError('मुकदमा रीसायकल बिन में नहीं भेजा जा सका।');
      await AuditTrailService.append(txn, eventType: 'case.deleted', entityType: 'case', entityId: '$id',
        details: {'reason': cleanReason});
      return changed;
    });
  }

  Future<int> restoreCase(int id, {required String reason}) async {
    final cleanReason = reason.trim();
    if (id <= 0 || cleanReason.isEmpty || cleanReason.length > 1000) throw ArgumentError('Restore करने का कारण लिखें।');
    final db = await database;
    return db.transaction((txn) async {
      final rows = await txn.query(tableCases, where: 'id = ?', whereArgs: [id], limit: 1);
      if (rows.isEmpty || rows.first['deleted_at_utc'] == null) throw StateError('रीसायकल बिन का मुकदमा नहीं मिला।');
      final item = CaseModel.fromMap(Map<String, dynamic>.from(rows.first));
      await _rejectDuplicate(txn, item);
      final changed = await txn.update(tableCases, {'deleted_at_utc': null},
        where: 'id = ? AND deleted_at_utc IS NOT NULL', whereArgs: [id]);
      if (changed != 1) throw StateError('मुकदमा Restore नहीं हो सका।');
      await AuditTrailService.append(txn, eventType: 'case.restored', entityType: 'case', entityId: '$id',
        details: {'reason': cleanReason});
      return changed;
    });
  }

  /// Permanent purge is recycle-bin-only and needs typed confirmation plus reason.
  Future<int> purgeCase(int id, {required String confirmationPhrase, required String reason}) async {
    final cleanReason = reason.trim();
    if (confirmationPhrase != 'PERMANENTLY DELETE') throw ArgumentError('स्थायी हटाने की पुष्टि सही नहीं है।');
    if (id <= 0 || cleanReason.isEmpty || cleanReason.length > 1000) throw ArgumentError('स्थायी हटाने का कारण लिखें।');
    final db = await database;
    final purged = await db.transaction((txn) async {
      final rows = await txn.query(tableCases, where: 'id = ? AND deleted_at_utc IS NOT NULL', whereArgs: [id], limit: 1);
      if (rows.isEmpty) throw StateError('स्थायी रूप से हटाने के लिए रिकॉर्ड रीसायकल बिन में होना चाहिए।');
      final attachments = await txn.query(tableAttachments, columns: ['file_path', 'storage_kind'], where: 'case_id = ?', whereArgs: [id]);
      final counts = <String, int>{
        'hearing_count': Sqflite.firstIntValue(await txn.rawQuery('SELECT COUNT(*) FROM $tableHistory WHERE case_id = ?', [id])) ?? 0,
        'witness_count': Sqflite.firstIntValue(await txn.rawQuery('SELECT COUNT(*) FROM $tableWitnesses WHERE case_id = ?', [id])) ?? 0,
        'accused_count': Sqflite.firstIntValue(await txn.rawQuery('SELECT COUNT(*) FROM $tableAccused WHERE case_id = ?', [id])) ?? 0,
        'checklist_count': Sqflite.firstIntValue(await txn.rawQuery('SELECT COUNT(*) FROM $tableCaseChecklistItems WHERE case_id = ?', [id])) ?? 0,
        'related_case_count': Sqflite.firstIntValue(await txn.rawQuery('SELECT COUNT(*) FROM $tableRelatedCases WHERE case_id = ? OR related_case_id = ?', [id, id])) ?? 0,
      };
      await AuditTrailService.append(txn, eventType: 'case.purged', entityType: 'case', entityId: '$id',
        details: {'reason': cleanReason, 'attachment_count': attachments.length, ...counts});
      await _queueAttachmentFileDeletions(txn, attachments);
      // Remove both incoming and outgoing links before physically deleting the case.
      await txn.delete(tableRelatedCases, where: 'case_id = ? OR related_case_id = ?', whereArgs: [id, id]);
      await txn.delete(tableHistory, where: 'case_id = ?', whereArgs: [id]);
      await txn.delete(tableCaseChecklistItems, where: 'case_id = ?', whereArgs: [id]);
      await txn.delete(tableWitnesses, where: 'case_id = ?', whereArgs: [id]);
      await txn.delete(tableAccused, where: 'case_id = ?', whereArgs: [id]);
      await txn.delete(tableAttachments, where: 'case_id = ?', whereArgs: [id]);
      final deleted = await txn.delete(tableCases, where: 'id = ?', whereArgs: [id]);
      if (deleted != 1) throw StateError('रिकॉर्ड स्थायी रूप से हटाया नहीं जा सका।');
      return deleted;
    });
    await processPendingAttachmentFileDeletions();
    return purged;
  }

  /// Legacy bulk delete now moves every record to the reversible recycle bin.
  Future<void> deleteAllCases({String reason = 'Bulk register delete'}) async {
    final cleanReason = reason.trim();
    if (cleanReason.isEmpty || cleanReason.length > 1000) throw ArgumentError('सभी मुकदमों को हटाने का कारण लिखें।');
    final db = await database;
    await db.transaction((txn) async {
      final count = Sqflite.firstIntValue(await txn.rawQuery('SELECT COUNT(*) FROM $tableCases WHERE deleted_at_utc IS NULL')) ?? 0;
      if (count == 0) return;
      await txn.update(tableCases, {'deleted_at_utc': DateTime.now().toUtc().toIso8601String()}, where: 'deleted_at_utc IS NULL');
      await AuditTrailService.append(txn, eventType: 'case.deleted_all', entityType: 'register',
        details: {'case_count': count, 'reason': cleanReason});
    });
  }

  /// Returns a consistent snapshot of every user-data table for a full backup.
  Future<Map<String, List<Map<String, Object?>>>> exportBackupTables() async {
    final db = await database;
    return db.transaction((txn) async {
      await AuditTrailService.append(txn, eventType: 'backup.export', entityType: 'backup',
        details: const {'format': 'database_snapshot'});
      final cases = await txn.query(tableCases, orderBy: 'id ASC');
      final accused = await txn.query(tableAccused, orderBy: 'id ASC');
      final witnesses = await txn.query(tableWitnesses, orderBy: 'id ASC');
      final history = await txn.query(tableHistory, orderBy: 'id ASC');
      final attachments = await txn.query(tableAttachments, orderBy: 'id ASC');
      final pairviTasks = await txn.query(tablePairviTasks, orderBy: 'id ASC');
      final relatedCases = await txn.query(tableRelatedCases, orderBy: 'case_id ASC, related_case_id ASC');
      return {
        'cases': cases,
        'case_related_cases': relatedCases,
        'accused': accused,
        'witnesses': witnesses,
        'hearing_history': history,
        'attachments': attachments,
        'pairvi_tasks': pairviTasks,
        AuditTrailService.tableName: await txn.query(
          AuditTrailService.tableName,
          orderBy: 'id ASC',
        ),
      };
    });
  }

  Future<List<String>> getAllAttachmentPaths() async {
    final db = await database;
    final rows = await db.query(tableAttachments, columns: ['file_path']);
    return rows.map((row) => (row['file_path'] ?? '').toString())
        .where((path) => path.isNotEmpty).toList();
  }

  /// Replaces all user data atomically. Attachment paths are mapped to files
  /// already copied and verified in the app's private documents directory.
  Future<void> restoreBackupTables(
    Map<String, dynamic> data,
    Map<String, String> restoredAttachmentPaths,
  ) async {
    final db = await database;
    List<Map<String, Object?>> rows(String key) {
      final value = data[key];
      if (value is! List) throw FormatException('बैकअप में $key सूची उपलब्ध नहीं है');
      return value.map((row) {
        if (row is! Map) throw FormatException('बैकअप में $key का रिकॉर्ड अमान्य है');
        return Map<String, Object?>.from(row);
      }).toList();
    }

    final cases = rows('cases');
    final accused = rows('accused');
    final witnesses = rows('witnesses');
    final history = rows('hearing_history');
    final attachments = rows('attachments');
    final pairviTasks = data['pairvi_tasks'] == null
        ? <Map<String, Object?>>[]
        : rows('pairvi_tasks');
    final caseChecklistItems = data['case_checklist_items'] == null
        ? <Map<String, Object?>>[]
        : rows('case_checklist_items');
    final relatedCases = data['case_related_cases'] == null
        ? <Map<String, Object?>>[]
        : rows('case_related_cases');

    await db.transaction((txn) async {
      await txn.delete(tablePairviTasks);
      await txn.delete(tableRelatedCases);
      await txn.delete(tableCaseChecklistItems);
      await txn.delete(tableAttachments);
      await txn.delete(tableHistory);
      await txn.delete(tableWitnesses);
      await txn.delete(tableAccused);
      await txn.delete(tableCases);

      Future<void> insertRows(String table, List<Map<String, Object?>> values) async {
        for (final row in values) {
          await txn.insert(table, row, conflictAlgorithm: ConflictAlgorithm.abort);
        }
      }

      await insertRows(tableCases, cases);
      await insertRows(tableRelatedCases, relatedCases);
      await insertRows(tableAccused, accused);
      await insertRows(tableWitnesses, witnesses);
      await insertRows(tableHistory, history);
      await insertRows(tablePairviTasks, pairviTasks);
      await insertRows(tableCaseChecklistItems, caseChecklistItems);

      for (final row in attachments) {
        final archivePath = (row['file_path'] ?? '').toString();
        final localPath = restoredAttachmentPaths[archivePath];
        if (localPath == null) {
          throw const FormatException('बैकअप की अटैचमेंट फ़ाइल उपलब्ध नहीं है');
        }
        row['file_path'] = localPath;
        await txn.insert(tableAttachments, row, conflictAlgorithm: ConflictAlgorithm.abort);
      }
      await AuditTrailService.append(txn, eventType: 'backup.restored', entityType: 'backup',
        details: {'case_count': cases.length});
    });
  }

  // CSV contains case rows only. Never delete related records during CSV import.
  Future<int> importCases(List<CaseModel> items) async {
    final db = await database;
    return db.transaction((txn) async {
      int count = 0;
      for (final item in items) {
        await _rejectDuplicate(txn, item);
        final map = item.toMap()..remove('id');
        final caseId = await txn.insert(
          tableCases,
          map,
          conflictAlgorithm: ConflictAlgorithm.abort,
        );
        await AuditTrailService.append(
          txn,
          eventType: 'case.imported',
          entityType: 'case',
          entityId: '$caseId',
          details: const {'source': 'csv'},
        );
        count++;
      }
      return count;
    });
  }

  // Hearing History CRUD
  Future<int> addHearingHistory(HearingHistoryItem item) async {
    final db = await database;
    return db.transaction((txn) async {
      await _ensureCaseActive(txn, item.caseId);
      final id = await txn.insert(tableHistory, item.toMap()..remove('id'));
      await AuditTrailService.append(txn, eventType: 'hearing.created', entityType: 'hearing',
        entityId: '$id', details: {'case_id': item.caseId});
      return id;
    });
  }

  Future<void> addHearingEntryAndUpdateCase(HearingHistoryItem item, {required String nextDate, required String caseStage}) async {
    final db = await database;
    await db.transaction((txn) async {
      await _ensureCaseActive(txn, item.caseId);
      await txn.insert(tableHistory, item.toMap()..remove('id'));
      final updated = await txn.update(tableCases, {'next_date': nextDate, 'case_stage': caseStage}, where: 'id = ?', whereArgs: [item.caseId]);
      if (updated != 1) throw StateError('मुकदमा रिकॉर्ड नहीं मिला; कार्यवाही सुरक्षित नहीं हुई');
      await AuditTrailService.append(txn, eventType: 'hearing.created', entityType: 'hearing',
        details: {'case_id': item.caseId});
    });
  }

  Future<List<HearingHistoryItem>> getHearingHistory(int caseId) async {
    final db = await database;
    final rows = await db.query(tableHistory, where: 'case_id = ?', whereArgs: [caseId], orderBy: 'hearing_date DESC, id DESC');
    return rows.map(HearingHistoryItem.fromMap).toList();
  }

  // Witness CRUD
  Future<void> replaceAccusedForCase(int caseId, List<AccusedItem> list) async {
    final db = await database;
    await db.transaction((txn) async {
      await _ensureCaseActive(txn, caseId);
      await txn.delete(tableAccused, where: 'case_id = ?', whereArgs: [caseId]);
      for (final a in list) {
        await txn.insert(tableAccused, a.toMap()..remove('id'));
      }
      await AuditTrailService.append(txn, eventType: 'accused.replaced', entityType: 'accused_group',
        entityId: '$caseId', details: {'count': list.length});
    });
  }

  Future<List<AccusedItem>> getAccused(int caseId) async {
    final db = await database;
    final rows = await db.query(tableAccused, where: 'case_id = ?', whereArgs: [caseId], orderBy: 'id ASC');
    return rows.map(AccusedItem.fromMap).toList();
  }

  Future<int> updateWitnessExamStatus(int id, String examStatus) async {
    final db = await database;
    return db.transaction((txn) async {
      final rows = await txn.query(tableWitnesses, columns: ['case_id'], where: 'id = ?', whereArgs: [id], limit: 1);
      if (rows.isEmpty) return 0;
      await _ensureCaseActive(txn, rows.first['case_id'] as int);
      final changed = await txn.update(tableWitnesses, {'exam_status': examStatus}, where: 'id = ?', whereArgs: [id]);
      if (changed > 0) {
        await AuditTrailService.append(txn, eventType: 'witness.updated', entityType: 'witness',
          entityId: '$id', details: const {'field': 'exam_status'});
      }
      return changed;
    });
  }

  Future<void> replaceWitnessesForCase(int caseId, List<WitnessItem> list) async {
    final db = await database;
    await db.transaction((txn) async {
      await _ensureCaseActive(txn, caseId);
      await txn.delete(tableWitnesses, where: 'case_id = ?', whereArgs: [caseId]);
      for (final w in list) {
        await txn.insert(tableWitnesses, w.toMap()..remove('id'));
      }
      await AuditTrailService.append(txn, eventType: 'witnesses.replaced', entityType: 'witness_group',
        entityId: '$caseId', details: {'count': list.length});
    });
  }

  Future<int> addWitness(WitnessItem item) async {
    final db = await database;
    return db.transaction((txn) async {
      await _ensureCaseActive(txn, item.caseId);
      final id = await txn.insert(tableWitnesses, item.toMap()..remove('id'));
      await AuditTrailService.append(txn, eventType: 'witness.created', entityType: 'witness',
        entityId: '$id', details: {'case_id': item.caseId});
      return id;
    });
  }

  Future<int> updateWitnessStatus(int id, String status) async {
    final db = await database;
    return db.transaction((txn) async {
      final rows = await txn.query(tableWitnesses, columns: ['case_id'], where: 'id = ?', whereArgs: [id], limit: 1);
      if (rows.isEmpty) return 0;
      await _ensureCaseActive(txn, rows.first['case_id'] as int);
      final changed = await txn.update(tableWitnesses, {'summon_status': status}, where: 'id = ?', whereArgs: [id]);
      if (changed > 0) {
        await AuditTrailService.append(txn, eventType: 'witness.updated', entityType: 'witness',
          entityId: '$id', details: const {'field': 'summon_status'});
      }
      return changed;
    });
  }

  Future<int> deleteWitness(int id) async {
    final db = await database;
    return db.transaction((txn) async {
      final rows = await txn.query(tableWitnesses, columns: ['case_id'], where: 'id = ?', whereArgs: [id], limit: 1);
      if (rows.isEmpty) return 0;
      await _ensureCaseActive(txn, rows.first['case_id'] as int);
      final deleted = await txn.delete(tableWitnesses, where: 'id = ?', whereArgs: [id]);
      if (deleted > 0) {
        await AuditTrailService.append(txn, eventType: 'witness.deleted', entityType: 'witness', entityId: '$id');
      }
      return deleted;
    });
  }

  Future<List<WitnessItem>> getWitnesses(int caseId) async {
    final db = await database;
    final rows = await db.query(tableWitnesses, where: 'case_id = ?', whereArgs: [caseId], orderBy: 'id ASC');
    return rows.map(WitnessItem.fromMap).toList();
  }

  // Attachment CRUD
  Future<int> addAttachment(AttachmentItem item) async {
    final db = await database;
    if (item.storageKind == 'vault' &&
        !await AttachmentVaultService.instance.isAvailableVaultFile(item.filePath)) {
      throw StateError('Encrypted attachment सत्यापित नहीं हुआ; रिकॉर्ड नहीं जोड़ा गया।');
    }
    return db.transaction((txn) async {
      await _ensureCaseActive(txn, item.caseId);
      final id = await txn.insert(tableAttachments, item.toMap()..remove('id'));
      await _consumePendingVaultAttachment(txn, item, item.caseId);
      await AuditTrailService.append(txn, eventType: 'attachment.created', entityType: 'attachment',
        entityId: '$id', details: {'case_id': item.caseId});
      return id;
    });
  }

  Future<int> deleteAttachment(int id) async {
    final db = await database;
    final deleted = await db.transaction((txn) async {
      final rows = await txn.query(
        tableAttachments,
        columns: ['case_id', 'file_path', 'storage_kind'],
        where: 'id = ?',
        whereArgs: [id],
        limit: 1,
      );
      if (rows.isEmpty) return 0;
      await _ensureCaseActive(txn, rows.first['case_id'] as int);
      await _queueAttachmentFileDeletions(txn, rows);
      final deleted = await txn.delete(tableAttachments, where: 'id = ?', whereArgs: [id]);
      if (deleted > 0) {
        await AuditTrailService.append(txn, eventType: 'attachment.deleted', entityType: 'attachment', entityId: '$id');
      }
      return deleted;
    });
    await processPendingAttachmentFileDeletions();
    return deleted;
  }

  Future<int> renameAttachment(int id, String fileName, String filePath) async {
    final db = await database;
    return db.transaction((txn) async {
      final rows = await txn.query(tableAttachments, columns: ['case_id'], where: 'id = ?', whereArgs: [id], limit: 1);
      if (rows.isEmpty) return 0;
      await _ensureCaseActive(txn, rows.first['case_id'] as int);
      final changed = await txn.update(
        tableAttachments, {'file_name': fileName, 'file_path': filePath},
        where: 'id = ?', whereArgs: [id],
      );
      if (changed > 0) {
        await AuditTrailService.append(txn, eventType: 'attachment.renamed',
          entityType: 'attachment', entityId: '$id');
      }
      return changed;
    });
  }

  Future<List<AttachmentItem>> getAttachments(int caseId) async {
    final db = await database;
    final rows = await db.query(tableAttachments, where: 'case_id = ?', whereArgs: [caseId], orderBy: 'id DESC');
    return rows.map(AttachmentItem.fromMap).toList();
  }

  Future<List<CaseModel>> _getLifecycleCases({required String where, String? query, bool ascending = true}) async {
    final db = await database;
    final clauses = <String>[where];
    final args = <Object?>[];
    if (query != null && query.trim().isNotEmpty) {
      final like = '%${query.trim()}%';
      clauses.add('(mukadma_no LIKE ? OR crime_no LIKE ? OR sections LIKE ? OR parties LIKE ? OR prosecution_officer LIKE ? OR remarks LIKE ? OR EXISTS (SELECT 1 FROM $tableAccused a WHERE a.case_id = $tableCases.id AND a.name LIKE ?) OR EXISTS (SELECT 1 FROM $tableWitnesses w WHERE w.case_id = $tableCases.id AND w.name LIKE ?))');
      args.addAll([like, like, like, like, like, like, like, like]);
    }
    final rows = await db.query(tableCases, where: clauses.join(' AND '),
      whereArgs: args.isEmpty ? null : args, orderBy: 'next_date ${ascending ? 'ASC' : 'DESC'}, id DESC');
    return rows.map(CaseModel.fromMap).toList();
  }

  Future<List<CaseModel>> getArchivedCases({String? query, bool ascending = true}) =>
      _getLifecycleCases(where: 'archived_at_utc IS NOT NULL AND deleted_at_utc IS NULL',
        query: query, ascending: ascending);

  Future<List<CaseModel>> getDeletedCases({String? query, bool ascending = true}) =>
      _getLifecycleCases(where: 'deleted_at_utc IS NOT NULL', query: query, ascending: ascending);

  Future<int> getArchivedCaseCount() async {
    final db = await database;
    return Sqflite.firstIntValue(await db.rawQuery(
      'SELECT COUNT(*) FROM $tableCases WHERE archived_at_utc IS NOT NULL AND deleted_at_utc IS NULL')) ?? 0;
  }

  Future<int> getDeletedCaseCount() async {
    final db = await database;
    return Sqflite.firstIntValue(await db.rawQuery(
      'SELECT COUNT(*) FROM $tableCases WHERE deleted_at_utc IS NOT NULL')) ?? 0;
  }

  Future<List<CaseModel>> getFilteredCases({
    String? query, String? dateFrom, String? dateTo, bool overdueOnly = false,
    String? courtName, String? caseStage, String? fileCategory,
    String? custodyStatus, String? disposalStatus, String? summonStatus,
    int? year, bool ascending = true,
  }) async {
    final db = await database;
    final where = <String>['archived_at_utc IS NULL', 'deleted_at_utc IS NULL'];
    final args = <Object?>[];

    if (overdueOnly) {
      where.add("date(next_date) = next_date AND next_date < ? AND disposal_status = 'लंबित' AND COALESCE(NULLIF(TRIM(pairvi_done_date), ''), '') < next_date");
      args.add(AppConstants.todayYmd());
    } else {
      // Date-bounded register lists use the same valid ISO-date rule as the dashboard.
      if ((dateFrom != null && dateFrom.isNotEmpty) ||
          (dateTo != null && dateTo.isNotEmpty)) {
        where.add('date(next_date) = next_date');
      }
      if (dateFrom != null && dateFrom.isNotEmpty) { where.add('next_date >= ?'); args.add(dateFrom); }
      if (dateTo != null && dateTo.isNotEmpty) { where.add('next_date <= ?'); args.add(dateTo); }
    }
    if (courtName != null && courtName.isNotEmpty) { where.add('court_name = ?'); args.add(courtName); }
    if (caseStage != null && caseStage.isNotEmpty) { where.add('case_stage = ?'); args.add(caseStage); }
    if (fileCategory != null && fileCategory.isNotEmpty) { where.add('file_category = ?'); args.add(fileCategory); }
    if (custodyStatus != null && custodyStatus.isNotEmpty) { where.add('custody_status = ?'); args.add(custodyStatus); }
    if (disposalStatus != null && disposalStatus.isNotEmpty) { where.add('disposal_status = ?'); args.add(disposalStatus); }
    if (summonStatus != null && summonStatus.isNotEmpty) {
      where.add("COALESCE(NULLIF(TRIM(summon_status), ''), 'अनिर्दिष्ट') = ?");
      args.add(summonStatus);
    }
    if (year != null) { where.add('year = ?'); args.add(year); }
    if (query != null && query.trim().isNotEmpty) {
      final like = '%${query.trim()}%';
      where.add('(mukadma_no LIKE ? OR crime_no LIKE ? OR sections LIKE ? OR parties LIKE ? OR prosecution_officer LIKE ? OR remarks LIKE ? OR EXISTS (SELECT 1 FROM $tableAccused a WHERE a.case_id = $tableCases.id AND a.name LIKE ?) OR EXISTS (SELECT 1 FROM $tableWitnesses w WHERE w.case_id = $tableCases.id AND w.name LIKE ?))');
      args.addAll([like, like, like, like, like, like, like, like]);
    }

    final rows = await db.query(
      tableCases,
      where: where.isEmpty ? null : where.join(' AND '),
      whereArgs: args.isEmpty ? null : args,
      orderBy: 'next_date ${ascending ? 'ASC' : 'DESC'}, id DESC',
    );
    return rows.map(CaseModel.fromMap).toList();
  }

  Future<int> addPairviTask({
    required String title,
    required String priority,
    required String dueDate,
    String? reminderAtUtc,
  }) async {
    final cleanTitle = title.trim();
    if (cleanTitle.isEmpty || cleanTitle.length > 120) {
      throw ArgumentError('कार्य का नाम 1 से 120 अक्षरों के बीच होना चाहिए।');
    }
    if (!const {'high', 'normal', 'low'}.contains(priority)) {
      throw ArgumentError('कार्य की प्राथमिकता अमान्य है।');
    }
    if (!_isValidYmd(dueDate)) {
      throw ArgumentError('कार्य की नियत तारीख़ अमान्य है।');
    }
    if (reminderAtUtc != null &&
        (DateTime.tryParse(reminderAtUtc) == null ||
            !DateTime.parse(reminderAtUtc).isUtc)) {
      throw ArgumentError('रिमाइंडर का समय UTC प्रारूप में होना चाहिए।');
    }

    final db = await database;
    final now = DateTime.now().toUtc().toIso8601String();
    return db.transaction((txn) async {
      final id = await txn.insert(tablePairviTasks, {
        'title': cleanTitle,
        'priority': priority,
        'due_date': dueDate,
        'is_done': 0,
        'reminder_at_utc': reminderAtUtc,
        'created_at_utc': now,
        'updated_at_utc': now,
      });
      await AuditTrailService.append(
        txn,
        eventType: 'task.created',
        entityType: 'task',
        entityId: '$id',
        details: {'priority': priority, 'reminder_enabled': reminderAtUtc != null},
      );
      return id;
    });
  }

  Future<int> updatePairviTask({
    required int id,
    required String title,
    required String priority,
    required String dueDate,
    String? reminderAtUtc,
  }) async {
    final cleanTitle = title.trim();
    if (id <= 0 || cleanTitle.isEmpty || cleanTitle.length > 120) {
      throw ArgumentError('कार्य विवरण अमान्य है।');
    }
    if (!const {'high', 'normal', 'low'}.contains(priority)) {
      throw ArgumentError('कार्य की प्राथमिकता अमान्य है।');
    }
    if (!_isValidYmd(dueDate)) {
      throw ArgumentError('कार्य की नियत तारीख़ अमान्य है।');
    }
    if (reminderAtUtc != null &&
        (DateTime.tryParse(reminderAtUtc) == null ||
            !DateTime.parse(reminderAtUtc).isUtc)) {
      throw ArgumentError('रिमाइंडर का समय UTC प्रारूप में होना चाहिए।');
    }

    final db = await database;
    return db.transaction((txn) async {
      final changed = await txn.update(
        tablePairviTasks,
        {
          'title': cleanTitle,
          'priority': priority,
          'due_date': dueDate,
          'reminder_at_utc': reminderAtUtc,
          'updated_at_utc': DateTime.now().toUtc().toIso8601String(),
        },
        where: 'id = ?',
        whereArgs: [id],
      );
      if (changed > 0) {
        await AuditTrailService.append(
          txn,
          eventType: 'task.updated',
          entityType: 'task',
          entityId: '$id',
          details: {'priority': priority, 'reminder_enabled': reminderAtUtc != null},
        );
      }
      return changed;
    });
  }

  Future<int> setPairviTaskDone(int id, bool isDone) async {
    final db = await database;
    return db.transaction((txn) async {
      final changed = await txn.update(
        tablePairviTasks,
        {
          'is_done': isDone ? 1 : 0,
          'updated_at_utc': DateTime.now().toUtc().toIso8601String(),
        },
        where: 'id = ?',
        whereArgs: [id],
      );
      if (changed > 0) {
        await AuditTrailService.append(
          txn,
          eventType: isDone ? 'task.completed' : 'task.reopened',
          entityType: 'task',
          entityId: '$id',
        );
      }
      return changed;
    });
  }

  Future<int> deletePairviTask(int id) async {
    final db = await database;
    return db.transaction((txn) async {
      final deleted = await txn.delete(
        tablePairviTasks,
        where: 'id = ?',
        whereArgs: [id],
      );
      if (deleted > 0) {
        await AuditTrailService.append(
          txn,
          eventType: 'task.deleted',
          entityType: 'task',
          entityId: '$id',
        );
      }
      return deleted;
    });
  }

  Future<List<PairviTask>> getPairviTasks({
    int limit = 40,
    int offset = 0,
  }) async {
    final db = await database;
    final safeLimit = limit.clamp(1, 500).toInt();
    final safeOffset = offset < 0 ? 0 : offset;
    final rows = await db.query(
      tablePairviTasks,
      orderBy: "is_done ASC, CASE priority WHEN 'high' THEN 0 WHEN 'normal' THEN 1 ELSE 2 END, due_date ASC, id DESC",
      limit: safeLimit,
      offset: safeOffset,
    );
    return rows.map(PairviTask.fromMap).toList();
  }

  bool _isValidYmd(String value) {
    if (!RegExp(r'^\d{4}-\d{2}-\d{2}$').hasMatch(value)) return false;
    final parsed = DateTime.tryParse(value);
    return parsed != null && AppConstants.toYmd(parsed) == value;
  }

  Future<DashboardSummary> getDashboardSummary() async {
    final db = await database;
    final today = AppConstants.todayYmd();
    final weekEnd = AppConstants.addDaysYmd(7);

    // Keep all dashboard headline counts in one aggregate query so the
    // displayed totals use the same database snapshot and predicates.
    final aggregate = await db.rawQuery('''
      SELECT
        COUNT(*) AS total_count,
        SUM(CASE
          WHEN disposal_status = 'लंबित'
            AND date(next_date) = next_date
            AND next_date < ?
            AND COALESCE(NULLIF(TRIM(pairvi_done_date), ''), '') < next_date
          THEN 1 ELSE 0 END) AS overdue_count,
        SUM(CASE
          WHEN disposal_status NOT IN ('लंबित', 'सज़ा (Conviction)', 'दोषमुक्ति (Acquittal)', 'अन्य निस्तारण')
            OR disposal_status IS NULL OR TRIM(disposal_status) = ''
          THEN 1 ELSE 0 END) AS unknown_status_count,
        SUM(CASE
          WHEN next_date IS NULL OR TRIM(next_date) = ''
            OR date(next_date) IS NULL OR date(next_date) != next_date
          THEN 1 ELSE 0 END) AS unknown_date_count,
        SUM(CASE
          WHEN disposal_status = 'लंबित' AND date(next_date) = next_date AND next_date = ?
          THEN 1 ELSE 0 END) AS today_count,
        SUM(CASE
          WHEN disposal_status = 'लंबित' AND date(next_date) = next_date AND next_date > ? AND next_date <= ?
          THEN 1 ELSE 0 END) AS next7_count
      FROM $tableCases
      WHERE archived_at_utc IS NULL AND deleted_at_utc IS NULL
    ''', [today, today, today, weekEnd]);
    final counts = aggregate.single;

    final todayRows = await db.query(
      tableCases,
      where: "archived_at_utc IS NULL AND deleted_at_utc IS NULL AND date(next_date) = next_date AND next_date = ? AND disposal_status = 'लंबित'",
      whereArgs: [today],
      orderBy: 'court_name ASC, id DESC',
    );
    final upcomingRows = await db.query(
      tableCases,
      where: "archived_at_utc IS NULL AND deleted_at_utc IS NULL AND date(next_date) = next_date AND next_date > ? AND next_date <= ? AND disposal_status = 'लंबित'",
      whereArgs: [today, weekEnd],
      orderBy: 'next_date ASC, court_name ASC, id DESC',
    );

    int count(String key) => (counts[key] as num?)?.toInt() ?? 0;
    return DashboardSummary(
      totalCount: count('total_count'),
      todayCount: count('today_count'),
      next7DaysCount: count('next7_count'),
      overdueCount: count('overdue_count'),
      unknownStatusCount: count('unknown_status_count'),
      unknownDateCount: count('unknown_date_count'),
      todayCases: todayRows.map(CaseModel.fromMap).toList(),
      upcomingCases: upcomingRows.map(CaseModel.fromMap).toList(),
    );
  }

  Future<List<StatItem>> getGroupedCounts(String column) async {
    const allowed = {
      'court_name', 'year', 'case_stage', 'file_category',
      'disposal_status', 'custody_status', 'summon_status',
      'prosecution_officer', 'suchna_tag',
    };
    if (!allowed.contains(column)) return [];
    try {
      final db = await database;
      final labelExpr = column == 'year'
          ? 'CAST(year AS TEXT)'
          : "COALESCE(NULLIF(TRIM($column), ''), 'अनिर्दिष्ट')";
      final orderBy = column == 'year' ? 'year DESC' : 'total DESC';
      final rows = await db.rawQuery(
        'SELECT $labelExpr AS label, COUNT(*) AS total FROM $tableCases WHERE archived_at_utc IS NULL AND deleted_at_utc IS NULL GROUP BY $labelExpr ORDER BY $orderBy',
      );
      return rows
          .map((r) => StatItem(label: '${r['label'] ?? 'अनिर्दिष्ट'}', count: (r['total'] as int?) ?? 0))
          .toList();
    } catch (_) {
      return [];
    }
  }

  Future<List<int>> getDistinctYears() async {
    final db = await database;
    final rows = await db.rawQuery('SELECT DISTINCT year FROM $tableCases WHERE archived_at_utc IS NULL AND deleted_at_utc IS NULL ORDER BY year DESC');
    return rows.map((r) => (r['year'] as int?) ?? 0).where((y) => y > 0).toList();
  }

  Future<void> insertSampleCases() async {
    final today = AppConstants.todayYmd();
    final samples = [
      CaseModel(
        mukadmaNo: '142/2025', crimeNo: '218/2024', year: 2024,
        sections: '103(1), 3(5) BNS', parties: 'राज्य बनाम राजेश कुमार आदि',
        courtName: 'ASJ', caseStage: 'साक्ष्य', nextDate: today,
        prosecutionOfficer: 'श्री अनिल मिश्रा (DGC)', fileCategory: 'Operation Conviction',
        custodyStatus: 'जेल में', remarks: 'गवाह PW-2 को समन तामील कराया गया।',
      ),
      CaseModel(
        mukadmaNo: '89/2025', crimeNo: '104/2025', year: 2025,
        sections: '65(1) BNS व 5/6 POCSO Act', parties: 'राज्य बनाम सोनू उर्फ़ दीपक',
        courtName: 'POCSO', caseStage: 'बहस', nextDate: today,
        prosecutionOfficer: 'श्रीमती कविता शर्मा (ADGC)', fileCategory: 'Operation Conviction',
        custodyStatus: 'जेल में', remarks: 'अंतिम बहस हेतु नियत।',
      ),
      CaseModel(
        mukadmaNo: '225/2024', crimeNo: '176/2024', year: 2024,
        sections: '376, 506 IPC', parties: 'राज्य बनाम अजय पाल',
        courtName: 'FTC', caseStage: 'निर्णय', nextDate: AppConstants.addDaysYmd(5),
        prosecutionOfficer: 'श्री प्रदीप दुबे (ADGC)', fileCategory: 'Operation Conviction',
        custodyStatus: 'जेल में', disposalStatus: 'सज़ा (Conviction)',
        disposalNote: '10 वर्ष कठोर कारावास व ₹50,000 अर्थदंड',
        remarks: 'दोषसिद्ध।',
      ),
    ];
    for (final s in samples) {
      await insertCase(s);
    }
  }
}
).hasMatch(vaultId)) {
      throw ArgumentError('अटैचमेंट पहचान अमान्य है।');
    }
    final db = await database;
    final changed = await db.update(
      tableAttachmentWriteJournal,
      {'status': 'discard_pending'},
      where: 'vault_id = ?',
      whereArgs: [vaultId],
    );
    if (changed == 0) return;
    await reconcilePendingAttachmentFileOperations();
  }

  Future<void> commitStagedAttachmentJournal(
    DatabaseExecutor txn, {
    required String vaultId,
    required String filePath,
    required String fileName,
    required String fileType,
    required int caseId,
  }) async {
    final rows = await txn.query(
      tableAttachmentWriteJournal,
      where: 'vault_id = ?',
      whereArgs: [vaultId],
      limit: 1,
    );
    if (rows.length != 1) {
      throw StateError('अटैचमेंट का recovery journal नहीं मिला।');
    }
    final row = rows.first;
    if (row['status'] != 'ready' || row['file_path'] != filePath ||
        row['file_name'] != fileName || row['file_type'] != fileType ||
        row['case_id'] != null && row['case_id'] != caseId) {
      throw StateError('अटैचमेंट metadata और recovery journal मेल नहीं खाते।');
    }
    final removed = await txn.delete(
      tableAttachmentWriteJournal,
      where: 'vault_id = ? AND status = ?',
      whereArgs: [vaultId, 'ready'],
    );
    if (removed != 1) throw StateError('अटैचमेंट journal commit नहीं हुआ।');
  }

  Future<void> _consumePendingVaultAttachment(
    DatabaseExecutor txn,
    AttachmentItem item,
    int caseId,
  ) async {
    if (item.storageKind != 'vault') return;
    final vaultId = item.vaultId;
    if (vaultId == null || !RegExp(r'^[a-f0-9]{32}    final cleanReason = reason.trim();
    if (id <= 0 || cleanReason.isEmpty || cleanReason.length > 1000) throw ArgumentError('आर्काइव करने का कारण लिखें।');
    final db = await database;
    return db.transaction((txn) async {
      final rows = await txn.query(tableCases, columns: ['disposal_status', 'archived_at_utc', 'deleted_at_utc'],
        where: 'id = ?', whereArgs: [id], limit: 1);
      if (rows.isEmpty) throw StateError('मुकदमा रिकॉर्ड नहीं मिला।');
      final row = rows.first;
      final status = (row['disposal_status'] ?? '').toString();
      if (row['deleted_at_utc'] != null || row['archived_at_utc'] != null) throw StateError('मुकदमा पहले से आर्काइव या रीसायकल बिन में है।');
      if (!AppConstants.disposalOptions.contains(status) || status == 'लंबित') throw StateError('केवल निस्तारित मुकदमा आर्काइव किया जा सकता है।');
      final changed = await txn.update(tableCases, {'archived_at_utc': DateTime.now().toUtc().toIso8601String()},
        where: 'id = ? AND archived_at_utc IS NULL AND deleted_at_utc IS NULL', whereArgs: [id]);
      if (changed != 1) throw StateError('आर्काइव स्थिति सुरक्षित नहीं हुई।');
      await AuditTrailService.append(txn, eventType: 'case.archived', entityType: 'case',
        entityId: '$id', details: {'reason': cleanReason, 'disposal_status': status});
      return changed;
    });
  }

  Future<int> unarchiveCase(int id, {required String reason}) async {
    final cleanReason = reason.trim();
    if (id <= 0 || cleanReason.isEmpty || cleanReason.length > 1000) throw ArgumentError('आर्काइव से वापस लाने का कारण लिखें।');
    final db = await database;
    return db.transaction((txn) async {
      final rows = await txn.query(tableCases, columns: ['archived_at_utc', 'deleted_at_utc'], where: 'id = ?', whereArgs: [id], limit: 1);
      if (rows.isEmpty || rows.first['archived_at_utc'] == null) throw StateError('आर्काइव मुकदमा नहीं मिला।');
      if (rows.first['deleted_at_utc'] != null) throw StateError('रीसायकल बिन के मुकदमे को पहले Restore करें।');
      final changed = await txn.update(tableCases, {'archived_at_utc': null},
        where: 'id = ? AND archived_at_utc IS NOT NULL AND deleted_at_utc IS NULL', whereArgs: [id]);
      if (changed == 1) {
        await AuditTrailService.append(txn, eventType: 'case.unarchived', entityType: 'case',
          entityId: '$id', details: {'reason': cleanReason});
      }
      return changed;
    });
  }

  /// Reversible delete: preserve the case ID and every related record/file.
  Future<int> deleteCase(int id, {required String reason}) async {
    final cleanReason = reason.trim();
    if (id <= 0 || cleanReason.isEmpty || cleanReason.length > 1000) throw ArgumentError('हटाने का कारण लिखें।');
    final db = await database;
    return db.transaction((txn) async {
      final rows = await txn.query(tableCases, columns: ['deleted_at_utc'], where: 'id = ?', whereArgs: [id], limit: 1);
      if (rows.isEmpty) throw StateError('मुकदमा रिकॉर्ड नहीं मिला।');
      if (rows.first['deleted_at_utc'] != null) throw StateError('मुकदमा पहले से रीसायकल बिन में है।');
      final changed = await txn.update(tableCases, {'deleted_at_utc': DateTime.now().toUtc().toIso8601String()},
        where: 'id = ? AND deleted_at_utc IS NULL', whereArgs: [id]);
      if (changed != 1) throw StateError('मुकदमा रीसायकल बिन में नहीं भेजा जा सका।');
      await AuditTrailService.append(txn, eventType: 'case.deleted', entityType: 'case', entityId: '$id',
        details: {'reason': cleanReason});
      return changed;
    });
  }

  Future<int> restoreCase(int id, {required String reason}) async {
    final cleanReason = reason.trim();
    if (id <= 0 || cleanReason.isEmpty || cleanReason.length > 1000) throw ArgumentError('Restore करने का कारण लिखें।');
    final db = await database;
    return db.transaction((txn) async {
      final rows = await txn.query(tableCases, where: 'id = ?', whereArgs: [id], limit: 1);
      if (rows.isEmpty || rows.first['deleted_at_utc'] == null) throw StateError('रीसायकल बिन का मुकदमा नहीं मिला।');
      final item = CaseModel.fromMap(Map<String, dynamic>.from(rows.first));
      await _rejectDuplicate(txn, item);
      final changed = await txn.update(tableCases, {'deleted_at_utc': null},
        where: 'id = ? AND deleted_at_utc IS NOT NULL', whereArgs: [id]);
      if (changed != 1) throw StateError('मुकदमा Restore नहीं हो सका।');
      await AuditTrailService.append(txn, eventType: 'case.restored', entityType: 'case', entityId: '$id',
        details: {'reason': cleanReason});
      return changed;
    });
  }

  /// Permanent purge is recycle-bin-only and needs typed confirmation plus reason.
  Future<int> purgeCase(int id, {required String confirmationPhrase, required String reason}) async {
    final cleanReason = reason.trim();
    if (confirmationPhrase != 'PERMANENTLY DELETE') throw ArgumentError('स्थायी हटाने की पुष्टि सही नहीं है।');
    if (id <= 0 || cleanReason.isEmpty || cleanReason.length > 1000) throw ArgumentError('स्थायी हटाने का कारण लिखें।');
    final db = await database;
    final purged = await db.transaction((txn) async {
      final rows = await txn.query(tableCases, where: 'id = ? AND deleted_at_utc IS NOT NULL', whereArgs: [id], limit: 1);
      if (rows.isEmpty) throw StateError('स्थायी रूप से हटाने के लिए रिकॉर्ड रीसायकल बिन में होना चाहिए।');
      final attachments = await txn.query(tableAttachments, columns: ['file_path', 'storage_kind'], where: 'case_id = ?', whereArgs: [id]);
      final counts = <String, int>{
        'hearing_count': Sqflite.firstIntValue(await txn.rawQuery('SELECT COUNT(*) FROM $tableHistory WHERE case_id = ?', [id])) ?? 0,
        'witness_count': Sqflite.firstIntValue(await txn.rawQuery('SELECT COUNT(*) FROM $tableWitnesses WHERE case_id = ?', [id])) ?? 0,
        'accused_count': Sqflite.firstIntValue(await txn.rawQuery('SELECT COUNT(*) FROM $tableAccused WHERE case_id = ?', [id])) ?? 0,
        'checklist_count': Sqflite.firstIntValue(await txn.rawQuery('SELECT COUNT(*) FROM $tableCaseChecklistItems WHERE case_id = ?', [id])) ?? 0,
        'related_case_count': Sqflite.firstIntValue(await txn.rawQuery('SELECT COUNT(*) FROM $tableRelatedCases WHERE case_id = ? OR related_case_id = ?', [id, id])) ?? 0,
      };
      await AuditTrailService.append(txn, eventType: 'case.purged', entityType: 'case', entityId: '$id',
        details: {'reason': cleanReason, 'attachment_count': attachments.length, ...counts});
      await _queueAttachmentFileDeletions(txn, attachments);
      // Remove both incoming and outgoing links before physically deleting the case.
      await txn.delete(tableRelatedCases, where: 'case_id = ? OR related_case_id = ?', whereArgs: [id, id]);
      await txn.delete(tableHistory, where: 'case_id = ?', whereArgs: [id]);
      await txn.delete(tableCaseChecklistItems, where: 'case_id = ?', whereArgs: [id]);
      await txn.delete(tableWitnesses, where: 'case_id = ?', whereArgs: [id]);
      await txn.delete(tableAccused, where: 'case_id = ?', whereArgs: [id]);
      await txn.delete(tableAttachments, where: 'case_id = ?', whereArgs: [id]);
      final deleted = await txn.delete(tableCases, where: 'id = ?', whereArgs: [id]);
      if (deleted != 1) throw StateError('रिकॉर्ड स्थायी रूप से हटाया नहीं जा सका।');
      return deleted;
    });
    await processPendingAttachmentFileDeletions();
    return purged;
  }

  /// Legacy bulk delete now moves every record to the reversible recycle bin.
  Future<void> deleteAllCases({String reason = 'Bulk register delete'}) async {
    final cleanReason = reason.trim();
    if (cleanReason.isEmpty || cleanReason.length > 1000) throw ArgumentError('सभी मुकदमों को हटाने का कारण लिखें।');
    final db = await database;
    await db.transaction((txn) async {
      final count = Sqflite.firstIntValue(await txn.rawQuery('SELECT COUNT(*) FROM $tableCases WHERE deleted_at_utc IS NULL')) ?? 0;
      if (count == 0) return;
      await txn.update(tableCases, {'deleted_at_utc': DateTime.now().toUtc().toIso8601String()}, where: 'deleted_at_utc IS NULL');
      await AuditTrailService.append(txn, eventType: 'case.deleted_all', entityType: 'register',
        details: {'case_count': count, 'reason': cleanReason});
    });
  }

  /// Returns a consistent snapshot of every user-data table for a full backup.
  Future<Map<String, List<Map<String, Object?>>>> exportBackupTables() async {
    final db = await database;
    return db.transaction((txn) async {
      await AuditTrailService.append(txn, eventType: 'backup.export', entityType: 'backup',
        details: const {'format': 'database_snapshot'});
      final cases = await txn.query(tableCases, orderBy: 'id ASC');
      final accused = await txn.query(tableAccused, orderBy: 'id ASC');
      final witnesses = await txn.query(tableWitnesses, orderBy: 'id ASC');
      final history = await txn.query(tableHistory, orderBy: 'id ASC');
      final attachments = await txn.query(tableAttachments, orderBy: 'id ASC');
      final pairviTasks = await txn.query(tablePairviTasks, orderBy: 'id ASC');
      final relatedCases = await txn.query(tableRelatedCases, orderBy: 'case_id ASC, related_case_id ASC');
      return {
        'cases': cases,
        'case_related_cases': relatedCases,
        'accused': accused,
        'witnesses': witnesses,
        'hearing_history': history,
        'attachments': attachments,
        'pairvi_tasks': pairviTasks,
        AuditTrailService.tableName: await txn.query(
          AuditTrailService.tableName,
          orderBy: 'id ASC',
        ),
      };
    });
  }

  Future<List<String>> getAllAttachmentPaths() async {
    final db = await database;
    final rows = await db.query(tableAttachments, columns: ['file_path']);
    return rows.map((row) => (row['file_path'] ?? '').toString())
        .where((path) => path.isNotEmpty).toList();
  }

  /// Replaces all user data atomically. Attachment paths are mapped to files
  /// already copied and verified in the app's private documents directory.
  Future<void> restoreBackupTables(
    Map<String, dynamic> data,
    Map<String, String> restoredAttachmentPaths,
  ) async {
    final db = await database;
    List<Map<String, Object?>> rows(String key) {
      final value = data[key];
      if (value is! List) throw FormatException('बैकअप में $key सूची उपलब्ध नहीं है');
      return value.map((row) {
        if (row is! Map) throw FormatException('बैकअप में $key का रिकॉर्ड अमान्य है');
        return Map<String, Object?>.from(row);
      }).toList();
    }

    final cases = rows('cases');
    final accused = rows('accused');
    final witnesses = rows('witnesses');
    final history = rows('hearing_history');
    final attachments = rows('attachments');
    final pairviTasks = data['pairvi_tasks'] == null
        ? <Map<String, Object?>>[]
        : rows('pairvi_tasks');
    final caseChecklistItems = data['case_checklist_items'] == null
        ? <Map<String, Object?>>[]
        : rows('case_checklist_items');
    final relatedCases = data['case_related_cases'] == null
        ? <Map<String, Object?>>[]
        : rows('case_related_cases');

    await db.transaction((txn) async {
      await txn.delete(tablePairviTasks);
      await txn.delete(tableRelatedCases);
      await txn.delete(tableCaseChecklistItems);
      await txn.delete(tableAttachments);
      await txn.delete(tableHistory);
      await txn.delete(tableWitnesses);
      await txn.delete(tableAccused);
      await txn.delete(tableCases);

      Future<void> insertRows(String table, List<Map<String, Object?>> values) async {
        for (final row in values) {
          await txn.insert(table, row, conflictAlgorithm: ConflictAlgorithm.abort);
        }
      }

      await insertRows(tableCases, cases);
      await insertRows(tableRelatedCases, relatedCases);
      await insertRows(tableAccused, accused);
      await insertRows(tableWitnesses, witnesses);
      await insertRows(tableHistory, history);
      await insertRows(tablePairviTasks, pairviTasks);
      await insertRows(tableCaseChecklistItems, caseChecklistItems);

      for (final row in attachments) {
        final archivePath = (row['file_path'] ?? '').toString();
        final localPath = restoredAttachmentPaths[archivePath];
        if (localPath == null) {
          throw const FormatException('बैकअप की अटैचमेंट फ़ाइल उपलब्ध नहीं है');
        }
        row['file_path'] = localPath;
        await txn.insert(tableAttachments, row, conflictAlgorithm: ConflictAlgorithm.abort);
      }
      await AuditTrailService.append(txn, eventType: 'backup.restored', entityType: 'backup',
        details: {'case_count': cases.length});
    });
  }

  // CSV contains case rows only. Never delete related records during CSV import.
  Future<int> importCases(List<CaseModel> items) async {
    final db = await database;
    return db.transaction((txn) async {
      int count = 0;
      for (final item in items) {
        await _rejectDuplicate(txn, item);
        final map = item.toMap()..remove('id');
        final caseId = await txn.insert(
          tableCases,
          map,
          conflictAlgorithm: ConflictAlgorithm.abort,
        );
        await AuditTrailService.append(
          txn,
          eventType: 'case.imported',
          entityType: 'case',
          entityId: '$caseId',
          details: const {'source': 'csv'},
        );
        count++;
      }
      return count;
    });
  }

  // Hearing History CRUD
  Future<int> addHearingHistory(HearingHistoryItem item) async {
    final db = await database;
    return db.transaction((txn) async {
      await _ensureCaseActive(txn, item.caseId);
      final id = await txn.insert(tableHistory, item.toMap()..remove('id'));
      await AuditTrailService.append(txn, eventType: 'hearing.created', entityType: 'hearing',
        entityId: '$id', details: {'case_id': item.caseId});
      return id;
    });
  }

  Future<void> addHearingEntryAndUpdateCase(HearingHistoryItem item, {required String nextDate, required String caseStage}) async {
    final db = await database;
    await db.transaction((txn) async {
      await _ensureCaseActive(txn, item.caseId);
      await txn.insert(tableHistory, item.toMap()..remove('id'));
      final updated = await txn.update(tableCases, {'next_date': nextDate, 'case_stage': caseStage}, where: 'id = ?', whereArgs: [item.caseId]);
      if (updated != 1) throw StateError('मुकदमा रिकॉर्ड नहीं मिला; कार्यवाही सुरक्षित नहीं हुई');
      await AuditTrailService.append(txn, eventType: 'hearing.created', entityType: 'hearing',
        details: {'case_id': item.caseId});
    });
  }

  Future<List<HearingHistoryItem>> getHearingHistory(int caseId) async {
    final db = await database;
    final rows = await db.query(tableHistory, where: 'case_id = ?', whereArgs: [caseId], orderBy: 'hearing_date DESC, id DESC');
    return rows.map(HearingHistoryItem.fromMap).toList();
  }

  // Witness CRUD
  Future<void> replaceAccusedForCase(int caseId, List<AccusedItem> list) async {
    final db = await database;
    await db.transaction((txn) async {
      await _ensureCaseActive(txn, caseId);
      await txn.delete(tableAccused, where: 'case_id = ?', whereArgs: [caseId]);
      for (final a in list) {
        await txn.insert(tableAccused, a.toMap()..remove('id'));
      }
      await AuditTrailService.append(txn, eventType: 'accused.replaced', entityType: 'accused_group',
        entityId: '$caseId', details: {'count': list.length});
    });
  }

  Future<List<AccusedItem>> getAccused(int caseId) async {
    final db = await database;
    final rows = await db.query(tableAccused, where: 'case_id = ?', whereArgs: [caseId], orderBy: 'id ASC');
    return rows.map(AccusedItem.fromMap).toList();
  }

  Future<int> updateWitnessExamStatus(int id, String examStatus) async {
    final db = await database;
    return db.transaction((txn) async {
      final rows = await txn.query(tableWitnesses, columns: ['case_id'], where: 'id = ?', whereArgs: [id], limit: 1);
      if (rows.isEmpty) return 0;
      await _ensureCaseActive(txn, rows.first['case_id'] as int);
      final changed = await txn.update(tableWitnesses, {'exam_status': examStatus}, where: 'id = ?', whereArgs: [id]);
      if (changed > 0) {
        await AuditTrailService.append(txn, eventType: 'witness.updated', entityType: 'witness',
          entityId: '$id', details: const {'field': 'exam_status'});
      }
      return changed;
    });
  }

  Future<void> replaceWitnessesForCase(int caseId, List<WitnessItem> list) async {
    final db = await database;
    await db.transaction((txn) async {
      await _ensureCaseActive(txn, caseId);
      await txn.delete(tableWitnesses, where: 'case_id = ?', whereArgs: [caseId]);
      for (final w in list) {
        await txn.insert(tableWitnesses, w.toMap()..remove('id'));
      }
      await AuditTrailService.append(txn, eventType: 'witnesses.replaced', entityType: 'witness_group',
        entityId: '$caseId', details: {'count': list.length});
    });
  }

  Future<int> addWitness(WitnessItem item) async {
    final db = await database;
    return db.transaction((txn) async {
      await _ensureCaseActive(txn, item.caseId);
      final id = await txn.insert(tableWitnesses, item.toMap()..remove('id'));
      await AuditTrailService.append(txn, eventType: 'witness.created', entityType: 'witness',
        entityId: '$id', details: {'case_id': item.caseId});
      return id;
    });
  }

  Future<int> updateWitnessStatus(int id, String status) async {
    final db = await database;
    return db.transaction((txn) async {
      final rows = await txn.query(tableWitnesses, columns: ['case_id'], where: 'id = ?', whereArgs: [id], limit: 1);
      if (rows.isEmpty) return 0;
      await _ensureCaseActive(txn, rows.first['case_id'] as int);
      final changed = await txn.update(tableWitnesses, {'summon_status': status}, where: 'id = ?', whereArgs: [id]);
      if (changed > 0) {
        await AuditTrailService.append(txn, eventType: 'witness.updated', entityType: 'witness',
          entityId: '$id', details: const {'field': 'summon_status'});
      }
      return changed;
    });
  }

  Future<int> deleteWitness(int id) async {
    final db = await database;
    return db.transaction((txn) async {
      final rows = await txn.query(tableWitnesses, columns: ['case_id'], where: 'id = ?', whereArgs: [id], limit: 1);
      if (rows.isEmpty) return 0;
      await _ensureCaseActive(txn, rows.first['case_id'] as int);
      final deleted = await txn.delete(tableWitnesses, where: 'id = ?', whereArgs: [id]);
      if (deleted > 0) {
        await AuditTrailService.append(txn, eventType: 'witness.deleted', entityType: 'witness', entityId: '$id');
      }
      return deleted;
    });
  }

  Future<List<WitnessItem>> getWitnesses(int caseId) async {
    final db = await database;
    final rows = await db.query(tableWitnesses, where: 'case_id = ?', whereArgs: [caseId], orderBy: 'id ASC');
    return rows.map(WitnessItem.fromMap).toList();
  }

  // Attachment CRUD
  Future<int> addAttachment(AttachmentItem item) async {
    final db = await database;
    return db.transaction((txn) async {
      await _ensureCaseActive(txn, item.caseId);
      final id = await txn.insert(tableAttachments, item.toMap()..remove('id'));
      await AuditTrailService.append(txn, eventType: 'attachment.created', entityType: 'attachment',
        entityId: '$id', details: {'case_id': item.caseId});
      return id;
    });
  }

  Future<int> deleteAttachment(int id) async {
    final db = await database;
    final deleted = await db.transaction((txn) async {
      final rows = await txn.query(
        tableAttachments,
        columns: ['case_id', 'file_path', 'storage_kind'],
        where: 'id = ?',
        whereArgs: [id],
        limit: 1,
      );
      if (rows.isEmpty) return 0;
      await _ensureCaseActive(txn, rows.first['case_id'] as int);
      await _queueAttachmentFileDeletions(txn, rows);
      final deleted = await txn.delete(tableAttachments, where: 'id = ?', whereArgs: [id]);
      if (deleted > 0) {
        await AuditTrailService.append(txn, eventType: 'attachment.deleted', entityType: 'attachment', entityId: '$id');
      }
      return deleted;
    });
    await processPendingAttachmentFileDeletions();
    return deleted;
  }

  Future<int> renameAttachment(int id, String fileName, String filePath) async {
    final db = await database;
    return db.transaction((txn) async {
      final rows = await txn.query(tableAttachments, columns: ['case_id'], where: 'id = ?', whereArgs: [id], limit: 1);
      if (rows.isEmpty) return 0;
      await _ensureCaseActive(txn, rows.first['case_id'] as int);
      final changed = await txn.update(
        tableAttachments, {'file_name': fileName, 'file_path': filePath},
        where: 'id = ?', whereArgs: [id],
      );
      if (changed > 0) {
        await AuditTrailService.append(txn, eventType: 'attachment.renamed',
          entityType: 'attachment', entityId: '$id');
      }
      return changed;
    });
  }

  Future<List<AttachmentItem>> getAttachments(int caseId) async {
    final db = await database;
    final rows = await db.query(tableAttachments, where: 'case_id = ?', whereArgs: [caseId], orderBy: 'id DESC');
    return rows.map(AttachmentItem.fromMap).toList();
  }

  Future<List<CaseModel>> _getLifecycleCases({required String where, String? query, bool ascending = true}) async {
    final db = await database;
    final clauses = <String>[where];
    final args = <Object?>[];
    if (query != null && query.trim().isNotEmpty) {
      final like = '%${query.trim()}%';
      clauses.add('(mukadma_no LIKE ? OR crime_no LIKE ? OR sections LIKE ? OR parties LIKE ? OR prosecution_officer LIKE ? OR remarks LIKE ? OR EXISTS (SELECT 1 FROM $tableAccused a WHERE a.case_id = $tableCases.id AND a.name LIKE ?) OR EXISTS (SELECT 1 FROM $tableWitnesses w WHERE w.case_id = $tableCases.id AND w.name LIKE ?))');
      args.addAll([like, like, like, like, like, like, like, like]);
    }
    final rows = await db.query(tableCases, where: clauses.join(' AND '),
      whereArgs: args.isEmpty ? null : args, orderBy: 'next_date ${ascending ? 'ASC' : 'DESC'}, id DESC');
    return rows.map(CaseModel.fromMap).toList();
  }

  Future<List<CaseModel>> getArchivedCases({String? query, bool ascending = true}) =>
      _getLifecycleCases(where: 'archived_at_utc IS NOT NULL AND deleted_at_utc IS NULL',
        query: query, ascending: ascending);

  Future<List<CaseModel>> getDeletedCases({String? query, bool ascending = true}) =>
      _getLifecycleCases(where: 'deleted_at_utc IS NOT NULL', query: query, ascending: ascending);

  Future<int> getArchivedCaseCount() async {
    final db = await database;
    return Sqflite.firstIntValue(await db.rawQuery(
      'SELECT COUNT(*) FROM $tableCases WHERE archived_at_utc IS NOT NULL AND deleted_at_utc IS NULL')) ?? 0;
  }

  Future<int> getDeletedCaseCount() async {
    final db = await database;
    return Sqflite.firstIntValue(await db.rawQuery(
      'SELECT COUNT(*) FROM $tableCases WHERE deleted_at_utc IS NOT NULL')) ?? 0;
  }

  Future<List<CaseModel>> getFilteredCases({
    String? query, String? dateFrom, String? dateTo, bool overdueOnly = false,
    String? courtName, String? caseStage, String? fileCategory,
    String? custodyStatus, String? disposalStatus, String? summonStatus,
    int? year, bool ascending = true,
  }) async {
    final db = await database;
    final where = <String>['archived_at_utc IS NULL', 'deleted_at_utc IS NULL'];
    final args = <Object?>[];

    if (overdueOnly) {
      where.add("date(next_date) = next_date AND next_date < ? AND disposal_status = 'लंबित' AND COALESCE(NULLIF(TRIM(pairvi_done_date), ''), '') < next_date");
      args.add(AppConstants.todayYmd());
    } else {
      // Date-bounded register lists use the same valid ISO-date rule as the dashboard.
      if ((dateFrom != null && dateFrom.isNotEmpty) ||
          (dateTo != null && dateTo.isNotEmpty)) {
        where.add('date(next_date) = next_date');
      }
      if (dateFrom != null && dateFrom.isNotEmpty) { where.add('next_date >= ?'); args.add(dateFrom); }
      if (dateTo != null && dateTo.isNotEmpty) { where.add('next_date <= ?'); args.add(dateTo); }
    }
    if (courtName != null && courtName.isNotEmpty) { where.add('court_name = ?'); args.add(courtName); }
    if (caseStage != null && caseStage.isNotEmpty) { where.add('case_stage = ?'); args.add(caseStage); }
    if (fileCategory != null && fileCategory.isNotEmpty) { where.add('file_category = ?'); args.add(fileCategory); }
    if (custodyStatus != null && custodyStatus.isNotEmpty) { where.add('custody_status = ?'); args.add(custodyStatus); }
    if (disposalStatus != null && disposalStatus.isNotEmpty) { where.add('disposal_status = ?'); args.add(disposalStatus); }
    if (summonStatus != null && summonStatus.isNotEmpty) {
      where.add("COALESCE(NULLIF(TRIM(summon_status), ''), 'अनिर्दिष्ट') = ?");
      args.add(summonStatus);
    }
    if (year != null) { where.add('year = ?'); args.add(year); }
    if (query != null && query.trim().isNotEmpty) {
      final like = '%${query.trim()}%';
      where.add('(mukadma_no LIKE ? OR crime_no LIKE ? OR sections LIKE ? OR parties LIKE ? OR prosecution_officer LIKE ? OR remarks LIKE ? OR EXISTS (SELECT 1 FROM $tableAccused a WHERE a.case_id = $tableCases.id AND a.name LIKE ?) OR EXISTS (SELECT 1 FROM $tableWitnesses w WHERE w.case_id = $tableCases.id AND w.name LIKE ?))');
      args.addAll([like, like, like, like, like, like, like, like]);
    }

    final rows = await db.query(
      tableCases,
      where: where.isEmpty ? null : where.join(' AND '),
      whereArgs: args.isEmpty ? null : args,
      orderBy: 'next_date ${ascending ? 'ASC' : 'DESC'}, id DESC',
    );
    return rows.map(CaseModel.fromMap).toList();
  }

  Future<int> addPairviTask({
    required String title,
    required String priority,
    required String dueDate,
    String? reminderAtUtc,
  }) async {
    final cleanTitle = title.trim();
    if (cleanTitle.isEmpty || cleanTitle.length > 120) {
      throw ArgumentError('कार्य का नाम 1 से 120 अक्षरों के बीच होना चाहिए।');
    }
    if (!const {'high', 'normal', 'low'}.contains(priority)) {
      throw ArgumentError('कार्य की प्राथमिकता अमान्य है।');
    }
    if (!_isValidYmd(dueDate)) {
      throw ArgumentError('कार्य की नियत तारीख़ अमान्य है।');
    }
    if (reminderAtUtc != null &&
        (DateTime.tryParse(reminderAtUtc) == null ||
            !DateTime.parse(reminderAtUtc).isUtc)) {
      throw ArgumentError('रिमाइंडर का समय UTC प्रारूप में होना चाहिए।');
    }

    final db = await database;
    final now = DateTime.now().toUtc().toIso8601String();
    return db.transaction((txn) async {
      final id = await txn.insert(tablePairviTasks, {
        'title': cleanTitle,
        'priority': priority,
        'due_date': dueDate,
        'is_done': 0,
        'reminder_at_utc': reminderAtUtc,
        'created_at_utc': now,
        'updated_at_utc': now,
      });
      await AuditTrailService.append(
        txn,
        eventType: 'task.created',
        entityType: 'task',
        entityId: '$id',
        details: {'priority': priority, 'reminder_enabled': reminderAtUtc != null},
      );
      return id;
    });
  }

  Future<int> updatePairviTask({
    required int id,
    required String title,
    required String priority,
    required String dueDate,
    String? reminderAtUtc,
  }) async {
    final cleanTitle = title.trim();
    if (id <= 0 || cleanTitle.isEmpty || cleanTitle.length > 120) {
      throw ArgumentError('कार्य विवरण अमान्य है।');
    }
    if (!const {'high', 'normal', 'low'}.contains(priority)) {
      throw ArgumentError('कार्य की प्राथमिकता अमान्य है।');
    }
    if (!_isValidYmd(dueDate)) {
      throw ArgumentError('कार्य की नियत तारीख़ अमान्य है।');
    }
    if (reminderAtUtc != null &&
        (DateTime.tryParse(reminderAtUtc) == null ||
            !DateTime.parse(reminderAtUtc).isUtc)) {
      throw ArgumentError('रिमाइंडर का समय UTC प्रारूप में होना चाहिए।');
    }

    final db = await database;
    return db.transaction((txn) async {
      final changed = await txn.update(
        tablePairviTasks,
        {
          'title': cleanTitle,
          'priority': priority,
          'due_date': dueDate,
          'reminder_at_utc': reminderAtUtc,
          'updated_at_utc': DateTime.now().toUtc().toIso8601String(),
        },
        where: 'id = ?',
        whereArgs: [id],
      );
      if (changed > 0) {
        await AuditTrailService.append(
          txn,
          eventType: 'task.updated',
          entityType: 'task',
          entityId: '$id',
          details: {'priority': priority, 'reminder_enabled': reminderAtUtc != null},
        );
      }
      return changed;
    });
  }

  Future<int> setPairviTaskDone(int id, bool isDone) async {
    final db = await database;
    return db.transaction((txn) async {
      final changed = await txn.update(
        tablePairviTasks,
        {
          'is_done': isDone ? 1 : 0,
          'updated_at_utc': DateTime.now().toUtc().toIso8601String(),
        },
        where: 'id = ?',
        whereArgs: [id],
      );
      if (changed > 0) {
        await AuditTrailService.append(
          txn,
          eventType: isDone ? 'task.completed' : 'task.reopened',
          entityType: 'task',
          entityId: '$id',
        );
      }
      return changed;
    });
  }

  Future<int> deletePairviTask(int id) async {
    final db = await database;
    return db.transaction((txn) async {
      final deleted = await txn.delete(
        tablePairviTasks,
        where: 'id = ?',
        whereArgs: [id],
      );
      if (deleted > 0) {
        await AuditTrailService.append(
          txn,
          eventType: 'task.deleted',
          entityType: 'task',
          entityId: '$id',
        );
      }
      return deleted;
    });
  }

  Future<List<PairviTask>> getPairviTasks({
    int limit = 40,
    int offset = 0,
  }) async {
    final db = await database;
    final safeLimit = limit.clamp(1, 500).toInt();
    final safeOffset = offset < 0 ? 0 : offset;
    final rows = await db.query(
      tablePairviTasks,
      orderBy: "is_done ASC, CASE priority WHEN 'high' THEN 0 WHEN 'normal' THEN 1 ELSE 2 END, due_date ASC, id DESC",
      limit: safeLimit,
      offset: safeOffset,
    );
    return rows.map(PairviTask.fromMap).toList();
  }

  bool _isValidYmd(String value) {
    if (!RegExp(r'^\d{4}-\d{2}-\d{2}$').hasMatch(value)) return false;
    final parsed = DateTime.tryParse(value);
    return parsed != null && AppConstants.toYmd(parsed) == value;
  }

  Future<DashboardSummary> getDashboardSummary() async {
    final db = await database;
    final today = AppConstants.todayYmd();
    final weekEnd = AppConstants.addDaysYmd(7);

    // Keep all dashboard headline counts in one aggregate query so the
    // displayed totals use the same database snapshot and predicates.
    final aggregate = await db.rawQuery('''
      SELECT
        COUNT(*) AS total_count,
        SUM(CASE
          WHEN disposal_status = 'लंबित'
            AND date(next_date) = next_date
            AND next_date < ?
            AND COALESCE(NULLIF(TRIM(pairvi_done_date), ''), '') < next_date
          THEN 1 ELSE 0 END) AS overdue_count,
        SUM(CASE
          WHEN disposal_status NOT IN ('लंबित', 'सज़ा (Conviction)', 'दोषमुक्ति (Acquittal)', 'अन्य निस्तारण')
            OR disposal_status IS NULL OR TRIM(disposal_status) = ''
          THEN 1 ELSE 0 END) AS unknown_status_count,
        SUM(CASE
          WHEN next_date IS NULL OR TRIM(next_date) = ''
            OR date(next_date) IS NULL OR date(next_date) != next_date
          THEN 1 ELSE 0 END) AS unknown_date_count,
        SUM(CASE
          WHEN disposal_status = 'लंबित' AND date(next_date) = next_date AND next_date = ?
          THEN 1 ELSE 0 END) AS today_count,
        SUM(CASE
          WHEN disposal_status = 'लंबित' AND date(next_date) = next_date AND next_date > ? AND next_date <= ?
          THEN 1 ELSE 0 END) AS next7_count
      FROM $tableCases
      WHERE archived_at_utc IS NULL AND deleted_at_utc IS NULL
    ''', [today, today, today, weekEnd]);
    final counts = aggregate.single;

    final todayRows = await db.query(
      tableCases,
      where: "archived_at_utc IS NULL AND deleted_at_utc IS NULL AND date(next_date) = next_date AND next_date = ? AND disposal_status = 'लंबित'",
      whereArgs: [today],
      orderBy: 'court_name ASC, id DESC',
    );
    final upcomingRows = await db.query(
      tableCases,
      where: "archived_at_utc IS NULL AND deleted_at_utc IS NULL AND date(next_date) = next_date AND next_date > ? AND next_date <= ? AND disposal_status = 'लंबित'",
      whereArgs: [today, weekEnd],
      orderBy: 'next_date ASC, court_name ASC, id DESC',
    );

    int count(String key) => (counts[key] as num?)?.toInt() ?? 0;
    return DashboardSummary(
      totalCount: count('total_count'),
      todayCount: count('today_count'),
      next7DaysCount: count('next7_count'),
      overdueCount: count('overdue_count'),
      unknownStatusCount: count('unknown_status_count'),
      unknownDateCount: count('unknown_date_count'),
      todayCases: todayRows.map(CaseModel.fromMap).toList(),
      upcomingCases: upcomingRows.map(CaseModel.fromMap).toList(),
    );
  }

  Future<List<StatItem>> getGroupedCounts(String column) async {
    const allowed = {
      'court_name', 'year', 'case_stage', 'file_category',
      'disposal_status', 'custody_status', 'summon_status',
      'prosecution_officer', 'suchna_tag',
    };
    if (!allowed.contains(column)) return [];
    try {
      final db = await database;
      final labelExpr = column == 'year'
          ? 'CAST(year AS TEXT)'
          : "COALESCE(NULLIF(TRIM($column), ''), 'अनिर्दिष्ट')";
      final orderBy = column == 'year' ? 'year DESC' : 'total DESC';
      final rows = await db.rawQuery(
        'SELECT $labelExpr AS label, COUNT(*) AS total FROM $tableCases WHERE archived_at_utc IS NULL AND deleted_at_utc IS NULL GROUP BY $labelExpr ORDER BY $orderBy',
      );
      return rows
          .map((r) => StatItem(label: '${r['label'] ?? 'अनिर्दिष्ट'}', count: (r['total'] as int?) ?? 0))
          .toList();
    } catch (_) {
      return [];
    }
  }

  Future<List<int>> getDistinctYears() async {
    final db = await database;
    final rows = await db.rawQuery('SELECT DISTINCT year FROM $tableCases WHERE archived_at_utc IS NULL AND deleted_at_utc IS NULL ORDER BY year DESC');
    return rows.map((r) => (r['year'] as int?) ?? 0).where((y) => y > 0).toList();
  }

  Future<void> insertSampleCases() async {
    final today = AppConstants.todayYmd();
    final samples = [
      CaseModel(
        mukadmaNo: '142/2025', crimeNo: '218/2024', year: 2024,
        sections: '103(1), 3(5) BNS', parties: 'राज्य बनाम राजेश कुमार आदि',
        courtName: 'ASJ', caseStage: 'साक्ष्य', nextDate: today,
        prosecutionOfficer: 'श्री अनिल मिश्रा (DGC)', fileCategory: 'Operation Conviction',
        custodyStatus: 'जेल में', remarks: 'गवाह PW-2 को समन तामील कराया गया।',
      ),
      CaseModel(
        mukadmaNo: '89/2025', crimeNo: '104/2025', year: 2025,
        sections: '65(1) BNS व 5/6 POCSO Act', parties: 'राज्य बनाम सोनू उर्फ़ दीपक',
        courtName: 'POCSO', caseStage: 'बहस', nextDate: today,
        prosecutionOfficer: 'श्रीमती कविता शर्मा (ADGC)', fileCategory: 'Operation Conviction',
        custodyStatus: 'जेल में', remarks: 'अंतिम बहस हेतु नियत।',
      ),
      CaseModel(
        mukadmaNo: '225/2024', crimeNo: '176/2024', year: 2024,
        sections: '376, 506 IPC', parties: 'राज्य बनाम अजय पाल',
        courtName: 'FTC', caseStage: 'निर्णय', nextDate: AppConstants.addDaysYmd(5),
        prosecutionOfficer: 'श्री प्रदीप दुबे (ADGC)', fileCategory: 'Operation Conviction',
        custodyStatus: 'जेल में', disposalStatus: 'सज़ा (Conviction)',
        disposalNote: '10 वर्ष कठोर कारावास व ₹50,000 अर्थदंड',
        remarks: 'दोषसिद्ध।',
      ),
    ];
    for (final s in samples) {
      await insertCase(s);
    }
  }
}
).hasMatch(vaultId)) {
      throw StateError('अटैचमेंट का सुरक्षित journal नहीं मिला; रिकॉर्ड नहीं जोड़ा गया।');
    }
    final rows = await txn.query(
      tableAttachmentWriteJournal,
      where: 'vault_id = ?',
      whereArgs: [vaultId],
      limit: 1,
    );
    if (rows.length != 1) {
      throw StateError('अटैचमेंट का pending journal नहीं मिला; रिकॉर्ड नहीं जोड़ा गया।');
    }
    final row = rows.first;
    if (row['status'] != 'ready' ||
        row['file_path'] != item.filePath ||
        row['file_name'] != item.fileName ||
        row['file_type'] != item.fileType ||
        (row['case_id'] != null && row['case_id'] != caseId)) {
      throw StateError('अटैचमेंट journal और चुनी गई फ़ाइल मेल नहीं खाते।');
    }
    final removed = await txn.delete(
      tableAttachmentWriteJournal,
      where: 'vault_id = ? AND status = ?',
      whereArgs: [vaultId, 'ready'],
    );
    if (removed != 1) {
      throw StateError('अटैचमेंट journal commit नहीं हुआ।');
    }
  }

  /// Reconcile both sides of the file/SQLite boundary. Every step is safe to
  /// retry: ciphertext promotion is atomic, metadata insert checks vault ID,
  /// and the DB journal is removed in the same transaction as its row.
  Future<void> reconcilePendingAttachmentFileOperations() async {
    final db = await database;
    final vault = AttachmentVaultService.instance;
    final pending = await db.query(
      tableAttachmentWriteJournal,
      orderBy: 'created_at_utc ASC, vault_id ASC',
    );

    for (final operation in pending) {
      final vaultId = (operation['vault_id'] ?? '').toString();
      if (!RegExp(r'^[a-f0-9]{32}    final cleanReason = reason.trim();
    if (id <= 0 || cleanReason.isEmpty || cleanReason.length > 1000) throw ArgumentError('आर्काइव करने का कारण लिखें।');
    final db = await database;
    return db.transaction((txn) async {
      final rows = await txn.query(tableCases, columns: ['disposal_status', 'archived_at_utc', 'deleted_at_utc'],
        where: 'id = ?', whereArgs: [id], limit: 1);
      if (rows.isEmpty) throw StateError('मुकदमा रिकॉर्ड नहीं मिला।');
      final row = rows.first;
      final status = (row['disposal_status'] ?? '').toString();
      if (row['deleted_at_utc'] != null || row['archived_at_utc'] != null) throw StateError('मुकदमा पहले से आर्काइव या रीसायकल बिन में है।');
      if (!AppConstants.disposalOptions.contains(status) || status == 'लंबित') throw StateError('केवल निस्तारित मुकदमा आर्काइव किया जा सकता है।');
      final changed = await txn.update(tableCases, {'archived_at_utc': DateTime.now().toUtc().toIso8601String()},
        where: 'id = ? AND archived_at_utc IS NULL AND deleted_at_utc IS NULL', whereArgs: [id]);
      if (changed != 1) throw StateError('आर्काइव स्थिति सुरक्षित नहीं हुई।');
      await AuditTrailService.append(txn, eventType: 'case.archived', entityType: 'case',
        entityId: '$id', details: {'reason': cleanReason, 'disposal_status': status});
      return changed;
    });
  }

  Future<int> unarchiveCase(int id, {required String reason}) async {
    final cleanReason = reason.trim();
    if (id <= 0 || cleanReason.isEmpty || cleanReason.length > 1000) throw ArgumentError('आर्काइव से वापस लाने का कारण लिखें।');
    final db = await database;
    return db.transaction((txn) async {
      final rows = await txn.query(tableCases, columns: ['archived_at_utc', 'deleted_at_utc'], where: 'id = ?', whereArgs: [id], limit: 1);
      if (rows.isEmpty || rows.first['archived_at_utc'] == null) throw StateError('आर्काइव मुकदमा नहीं मिला।');
      if (rows.first['deleted_at_utc'] != null) throw StateError('रीसायकल बिन के मुकदमे को पहले Restore करें।');
      final changed = await txn.update(tableCases, {'archived_at_utc': null},
        where: 'id = ? AND archived_at_utc IS NOT NULL AND deleted_at_utc IS NULL', whereArgs: [id]);
      if (changed == 1) {
        await AuditTrailService.append(txn, eventType: 'case.unarchived', entityType: 'case',
          entityId: '$id', details: {'reason': cleanReason});
      }
      return changed;
    });
  }

  /// Reversible delete: preserve the case ID and every related record/file.
  Future<int> deleteCase(int id, {required String reason}) async {
    final cleanReason = reason.trim();
    if (id <= 0 || cleanReason.isEmpty || cleanReason.length > 1000) throw ArgumentError('हटाने का कारण लिखें।');
    final db = await database;
    return db.transaction((txn) async {
      final rows = await txn.query(tableCases, columns: ['deleted_at_utc'], where: 'id = ?', whereArgs: [id], limit: 1);
      if (rows.isEmpty) throw StateError('मुकदमा रिकॉर्ड नहीं मिला।');
      if (rows.first['deleted_at_utc'] != null) throw StateError('मुकदमा पहले से रीसायकल बिन में है।');
      final changed = await txn.update(tableCases, {'deleted_at_utc': DateTime.now().toUtc().toIso8601String()},
        where: 'id = ? AND deleted_at_utc IS NULL', whereArgs: [id]);
      if (changed != 1) throw StateError('मुकदमा रीसायकल बिन में नहीं भेजा जा सका।');
      await AuditTrailService.append(txn, eventType: 'case.deleted', entityType: 'case', entityId: '$id',
        details: {'reason': cleanReason});
      return changed;
    });
  }

  Future<int> restoreCase(int id, {required String reason}) async {
    final cleanReason = reason.trim();
    if (id <= 0 || cleanReason.isEmpty || cleanReason.length > 1000) throw ArgumentError('Restore करने का कारण लिखें।');
    final db = await database;
    return db.transaction((txn) async {
      final rows = await txn.query(tableCases, where: 'id = ?', whereArgs: [id], limit: 1);
      if (rows.isEmpty || rows.first['deleted_at_utc'] == null) throw StateError('रीसायकल बिन का मुकदमा नहीं मिला।');
      final item = CaseModel.fromMap(Map<String, dynamic>.from(rows.first));
      await _rejectDuplicate(txn, item);
      final changed = await txn.update(tableCases, {'deleted_at_utc': null},
        where: 'id = ? AND deleted_at_utc IS NOT NULL', whereArgs: [id]);
      if (changed != 1) throw StateError('मुकदमा Restore नहीं हो सका।');
      await AuditTrailService.append(txn, eventType: 'case.restored', entityType: 'case', entityId: '$id',
        details: {'reason': cleanReason});
      return changed;
    });
  }

  /// Permanent purge is recycle-bin-only and needs typed confirmation plus reason.
  Future<int> purgeCase(int id, {required String confirmationPhrase, required String reason}) async {
    final cleanReason = reason.trim();
    if (confirmationPhrase != 'PERMANENTLY DELETE') throw ArgumentError('स्थायी हटाने की पुष्टि सही नहीं है।');
    if (id <= 0 || cleanReason.isEmpty || cleanReason.length > 1000) throw ArgumentError('स्थायी हटाने का कारण लिखें।');
    final db = await database;
    final purged = await db.transaction((txn) async {
      final rows = await txn.query(tableCases, where: 'id = ? AND deleted_at_utc IS NOT NULL', whereArgs: [id], limit: 1);
      if (rows.isEmpty) throw StateError('स्थायी रूप से हटाने के लिए रिकॉर्ड रीसायकल बिन में होना चाहिए।');
      final attachments = await txn.query(tableAttachments, columns: ['file_path', 'storage_kind'], where: 'case_id = ?', whereArgs: [id]);
      final counts = <String, int>{
        'hearing_count': Sqflite.firstIntValue(await txn.rawQuery('SELECT COUNT(*) FROM $tableHistory WHERE case_id = ?', [id])) ?? 0,
        'witness_count': Sqflite.firstIntValue(await txn.rawQuery('SELECT COUNT(*) FROM $tableWitnesses WHERE case_id = ?', [id])) ?? 0,
        'accused_count': Sqflite.firstIntValue(await txn.rawQuery('SELECT COUNT(*) FROM $tableAccused WHERE case_id = ?', [id])) ?? 0,
        'checklist_count': Sqflite.firstIntValue(await txn.rawQuery('SELECT COUNT(*) FROM $tableCaseChecklistItems WHERE case_id = ?', [id])) ?? 0,
        'related_case_count': Sqflite.firstIntValue(await txn.rawQuery('SELECT COUNT(*) FROM $tableRelatedCases WHERE case_id = ? OR related_case_id = ?', [id, id])) ?? 0,
      };
      await AuditTrailService.append(txn, eventType: 'case.purged', entityType: 'case', entityId: '$id',
        details: {'reason': cleanReason, 'attachment_count': attachments.length, ...counts});
      await _queueAttachmentFileDeletions(txn, attachments);
      // Remove both incoming and outgoing links before physically deleting the case.
      await txn.delete(tableRelatedCases, where: 'case_id = ? OR related_case_id = ?', whereArgs: [id, id]);
      await txn.delete(tableHistory, where: 'case_id = ?', whereArgs: [id]);
      await txn.delete(tableCaseChecklistItems, where: 'case_id = ?', whereArgs: [id]);
      await txn.delete(tableWitnesses, where: 'case_id = ?', whereArgs: [id]);
      await txn.delete(tableAccused, where: 'case_id = ?', whereArgs: [id]);
      await txn.delete(tableAttachments, where: 'case_id = ?', whereArgs: [id]);
      final deleted = await txn.delete(tableCases, where: 'id = ?', whereArgs: [id]);
      if (deleted != 1) throw StateError('रिकॉर्ड स्थायी रूप से हटाया नहीं जा सका।');
      return deleted;
    });
    await processPendingAttachmentFileDeletions();
    return purged;
  }

  /// Legacy bulk delete now moves every record to the reversible recycle bin.
  Future<void> deleteAllCases({String reason = 'Bulk register delete'}) async {
    final cleanReason = reason.trim();
    if (cleanReason.isEmpty || cleanReason.length > 1000) throw ArgumentError('सभी मुकदमों को हटाने का कारण लिखें।');
    final db = await database;
    await db.transaction((txn) async {
      final count = Sqflite.firstIntValue(await txn.rawQuery('SELECT COUNT(*) FROM $tableCases WHERE deleted_at_utc IS NULL')) ?? 0;
      if (count == 0) return;
      await txn.update(tableCases, {'deleted_at_utc': DateTime.now().toUtc().toIso8601String()}, where: 'deleted_at_utc IS NULL');
      await AuditTrailService.append(txn, eventType: 'case.deleted_all', entityType: 'register',
        details: {'case_count': count, 'reason': cleanReason});
    });
  }

  /// Returns a consistent snapshot of every user-data table for a full backup.
  Future<Map<String, List<Map<String, Object?>>>> exportBackupTables() async {
    final db = await database;
    return db.transaction((txn) async {
      await AuditTrailService.append(txn, eventType: 'backup.export', entityType: 'backup',
        details: const {'format': 'database_snapshot'});
      final cases = await txn.query(tableCases, orderBy: 'id ASC');
      final accused = await txn.query(tableAccused, orderBy: 'id ASC');
      final witnesses = await txn.query(tableWitnesses, orderBy: 'id ASC');
      final history = await txn.query(tableHistory, orderBy: 'id ASC');
      final attachments = await txn.query(tableAttachments, orderBy: 'id ASC');
      final pairviTasks = await txn.query(tablePairviTasks, orderBy: 'id ASC');
      final relatedCases = await txn.query(tableRelatedCases, orderBy: 'case_id ASC, related_case_id ASC');
      return {
        'cases': cases,
        'case_related_cases': relatedCases,
        'accused': accused,
        'witnesses': witnesses,
        'hearing_history': history,
        'attachments': attachments,
        'pairvi_tasks': pairviTasks,
        AuditTrailService.tableName: await txn.query(
          AuditTrailService.tableName,
          orderBy: 'id ASC',
        ),
      };
    });
  }

  Future<List<String>> getAllAttachmentPaths() async {
    final db = await database;
    final rows = await db.query(tableAttachments, columns: ['file_path']);
    return rows.map((row) => (row['file_path'] ?? '').toString())
        .where((path) => path.isNotEmpty).toList();
  }

  /// Replaces all user data atomically. Attachment paths are mapped to files
  /// already copied and verified in the app's private documents directory.
  Future<void> restoreBackupTables(
    Map<String, dynamic> data,
    Map<String, String> restoredAttachmentPaths,
  ) async {
    final db = await database;
    List<Map<String, Object?>> rows(String key) {
      final value = data[key];
      if (value is! List) throw FormatException('बैकअप में $key सूची उपलब्ध नहीं है');
      return value.map((row) {
        if (row is! Map) throw FormatException('बैकअप में $key का रिकॉर्ड अमान्य है');
        return Map<String, Object?>.from(row);
      }).toList();
    }

    final cases = rows('cases');
    final accused = rows('accused');
    final witnesses = rows('witnesses');
    final history = rows('hearing_history');
    final attachments = rows('attachments');
    final pairviTasks = data['pairvi_tasks'] == null
        ? <Map<String, Object?>>[]
        : rows('pairvi_tasks');
    final caseChecklistItems = data['case_checklist_items'] == null
        ? <Map<String, Object?>>[]
        : rows('case_checklist_items');
    final relatedCases = data['case_related_cases'] == null
        ? <Map<String, Object?>>[]
        : rows('case_related_cases');

    await db.transaction((txn) async {
      await txn.delete(tablePairviTasks);
      await txn.delete(tableRelatedCases);
      await txn.delete(tableCaseChecklistItems);
      await txn.delete(tableAttachments);
      await txn.delete(tableHistory);
      await txn.delete(tableWitnesses);
      await txn.delete(tableAccused);
      await txn.delete(tableCases);

      Future<void> insertRows(String table, List<Map<String, Object?>> values) async {
        for (final row in values) {
          await txn.insert(table, row, conflictAlgorithm: ConflictAlgorithm.abort);
        }
      }

      await insertRows(tableCases, cases);
      await insertRows(tableRelatedCases, relatedCases);
      await insertRows(tableAccused, accused);
      await insertRows(tableWitnesses, witnesses);
      await insertRows(tableHistory, history);
      await insertRows(tablePairviTasks, pairviTasks);
      await insertRows(tableCaseChecklistItems, caseChecklistItems);

      for (final row in attachments) {
        final archivePath = (row['file_path'] ?? '').toString();
        final localPath = restoredAttachmentPaths[archivePath];
        if (localPath == null) {
          throw const FormatException('बैकअप की अटैचमेंट फ़ाइल उपलब्ध नहीं है');
        }
        row['file_path'] = localPath;
        await txn.insert(tableAttachments, row, conflictAlgorithm: ConflictAlgorithm.abort);
      }
      await AuditTrailService.append(txn, eventType: 'backup.restored', entityType: 'backup',
        details: {'case_count': cases.length});
    });
  }

  // CSV contains case rows only. Never delete related records during CSV import.
  Future<int> importCases(List<CaseModel> items) async {
    final db = await database;
    return db.transaction((txn) async {
      int count = 0;
      for (final item in items) {
        await _rejectDuplicate(txn, item);
        final map = item.toMap()..remove('id');
        final caseId = await txn.insert(
          tableCases,
          map,
          conflictAlgorithm: ConflictAlgorithm.abort,
        );
        await AuditTrailService.append(
          txn,
          eventType: 'case.imported',
          entityType: 'case',
          entityId: '$caseId',
          details: const {'source': 'csv'},
        );
        count++;
      }
      return count;
    });
  }

  // Hearing History CRUD
  Future<int> addHearingHistory(HearingHistoryItem item) async {
    final db = await database;
    return db.transaction((txn) async {
      await _ensureCaseActive(txn, item.caseId);
      final id = await txn.insert(tableHistory, item.toMap()..remove('id'));
      await AuditTrailService.append(txn, eventType: 'hearing.created', entityType: 'hearing',
        entityId: '$id', details: {'case_id': item.caseId});
      return id;
    });
  }

  Future<void> addHearingEntryAndUpdateCase(HearingHistoryItem item, {required String nextDate, required String caseStage}) async {
    final db = await database;
    await db.transaction((txn) async {
      await _ensureCaseActive(txn, item.caseId);
      await txn.insert(tableHistory, item.toMap()..remove('id'));
      final updated = await txn.update(tableCases, {'next_date': nextDate, 'case_stage': caseStage}, where: 'id = ?', whereArgs: [item.caseId]);
      if (updated != 1) throw StateError('मुकदमा रिकॉर्ड नहीं मिला; कार्यवाही सुरक्षित नहीं हुई');
      await AuditTrailService.append(txn, eventType: 'hearing.created', entityType: 'hearing',
        details: {'case_id': item.caseId});
    });
  }

  Future<List<HearingHistoryItem>> getHearingHistory(int caseId) async {
    final db = await database;
    final rows = await db.query(tableHistory, where: 'case_id = ?', whereArgs: [caseId], orderBy: 'hearing_date DESC, id DESC');
    return rows.map(HearingHistoryItem.fromMap).toList();
  }

  // Witness CRUD
  Future<void> replaceAccusedForCase(int caseId, List<AccusedItem> list) async {
    final db = await database;
    await db.transaction((txn) async {
      await _ensureCaseActive(txn, caseId);
      await txn.delete(tableAccused, where: 'case_id = ?', whereArgs: [caseId]);
      for (final a in list) {
        await txn.insert(tableAccused, a.toMap()..remove('id'));
      }
      await AuditTrailService.append(txn, eventType: 'accused.replaced', entityType: 'accused_group',
        entityId: '$caseId', details: {'count': list.length});
    });
  }

  Future<List<AccusedItem>> getAccused(int caseId) async {
    final db = await database;
    final rows = await db.query(tableAccused, where: 'case_id = ?', whereArgs: [caseId], orderBy: 'id ASC');
    return rows.map(AccusedItem.fromMap).toList();
  }

  Future<int> updateWitnessExamStatus(int id, String examStatus) async {
    final db = await database;
    return db.transaction((txn) async {
      final rows = await txn.query(tableWitnesses, columns: ['case_id'], where: 'id = ?', whereArgs: [id], limit: 1);
      if (rows.isEmpty) return 0;
      await _ensureCaseActive(txn, rows.first['case_id'] as int);
      final changed = await txn.update(tableWitnesses, {'exam_status': examStatus}, where: 'id = ?', whereArgs: [id]);
      if (changed > 0) {
        await AuditTrailService.append(txn, eventType: 'witness.updated', entityType: 'witness',
          entityId: '$id', details: const {'field': 'exam_status'});
      }
      return changed;
    });
  }

  Future<void> replaceWitnessesForCase(int caseId, List<WitnessItem> list) async {
    final db = await database;
    await db.transaction((txn) async {
      await _ensureCaseActive(txn, caseId);
      await txn.delete(tableWitnesses, where: 'case_id = ?', whereArgs: [caseId]);
      for (final w in list) {
        await txn.insert(tableWitnesses, w.toMap()..remove('id'));
      }
      await AuditTrailService.append(txn, eventType: 'witnesses.replaced', entityType: 'witness_group',
        entityId: '$caseId', details: {'count': list.length});
    });
  }

  Future<int> addWitness(WitnessItem item) async {
    final db = await database;
    return db.transaction((txn) async {
      await _ensureCaseActive(txn, item.caseId);
      final id = await txn.insert(tableWitnesses, item.toMap()..remove('id'));
      await AuditTrailService.append(txn, eventType: 'witness.created', entityType: 'witness',
        entityId: '$id', details: {'case_id': item.caseId});
      return id;
    });
  }

  Future<int> updateWitnessStatus(int id, String status) async {
    final db = await database;
    return db.transaction((txn) async {
      final rows = await txn.query(tableWitnesses, columns: ['case_id'], where: 'id = ?', whereArgs: [id], limit: 1);
      if (rows.isEmpty) return 0;
      await _ensureCaseActive(txn, rows.first['case_id'] as int);
      final changed = await txn.update(tableWitnesses, {'summon_status': status}, where: 'id = ?', whereArgs: [id]);
      if (changed > 0) {
        await AuditTrailService.append(txn, eventType: 'witness.updated', entityType: 'witness',
          entityId: '$id', details: const {'field': 'summon_status'});
      }
      return changed;
    });
  }

  Future<int> deleteWitness(int id) async {
    final db = await database;
    return db.transaction((txn) async {
      final rows = await txn.query(tableWitnesses, columns: ['case_id'], where: 'id = ?', whereArgs: [id], limit: 1);
      if (rows.isEmpty) return 0;
      await _ensureCaseActive(txn, rows.first['case_id'] as int);
      final deleted = await txn.delete(tableWitnesses, where: 'id = ?', whereArgs: [id]);
      if (deleted > 0) {
        await AuditTrailService.append(txn, eventType: 'witness.deleted', entityType: 'witness', entityId: '$id');
      }
      return deleted;
    });
  }

  Future<List<WitnessItem>> getWitnesses(int caseId) async {
    final db = await database;
    final rows = await db.query(tableWitnesses, where: 'case_id = ?', whereArgs: [caseId], orderBy: 'id ASC');
    return rows.map(WitnessItem.fromMap).toList();
  }

  // Attachment CRUD
  Future<int> addAttachment(AttachmentItem item) async {
    final db = await database;
    return db.transaction((txn) async {
      await _ensureCaseActive(txn, item.caseId);
      final id = await txn.insert(tableAttachments, item.toMap()..remove('id'));
      await AuditTrailService.append(txn, eventType: 'attachment.created', entityType: 'attachment',
        entityId: '$id', details: {'case_id': item.caseId});
      return id;
    });
  }

  Future<int> deleteAttachment(int id) async {
    final db = await database;
    final deleted = await db.transaction((txn) async {
      final rows = await txn.query(
        tableAttachments,
        columns: ['case_id', 'file_path', 'storage_kind'],
        where: 'id = ?',
        whereArgs: [id],
        limit: 1,
      );
      if (rows.isEmpty) return 0;
      await _ensureCaseActive(txn, rows.first['case_id'] as int);
      await _queueAttachmentFileDeletions(txn, rows);
      final deleted = await txn.delete(tableAttachments, where: 'id = ?', whereArgs: [id]);
      if (deleted > 0) {
        await AuditTrailService.append(txn, eventType: 'attachment.deleted', entityType: 'attachment', entityId: '$id');
      }
      return deleted;
    });
    await processPendingAttachmentFileDeletions();
    return deleted;
  }

  Future<int> renameAttachment(int id, String fileName, String filePath) async {
    final db = await database;
    return db.transaction((txn) async {
      final rows = await txn.query(tableAttachments, columns: ['case_id'], where: 'id = ?', whereArgs: [id], limit: 1);
      if (rows.isEmpty) return 0;
      await _ensureCaseActive(txn, rows.first['case_id'] as int);
      final changed = await txn.update(
        tableAttachments, {'file_name': fileName, 'file_path': filePath},
        where: 'id = ?', whereArgs: [id],
      );
      if (changed > 0) {
        await AuditTrailService.append(txn, eventType: 'attachment.renamed',
          entityType: 'attachment', entityId: '$id');
      }
      return changed;
    });
  }

  Future<List<AttachmentItem>> getAttachments(int caseId) async {
    final db = await database;
    final rows = await db.query(tableAttachments, where: 'case_id = ?', whereArgs: [caseId], orderBy: 'id DESC');
    return rows.map(AttachmentItem.fromMap).toList();
  }

  Future<List<CaseModel>> _getLifecycleCases({required String where, String? query, bool ascending = true}) async {
    final db = await database;
    final clauses = <String>[where];
    final args = <Object?>[];
    if (query != null && query.trim().isNotEmpty) {
      final like = '%${query.trim()}%';
      clauses.add('(mukadma_no LIKE ? OR crime_no LIKE ? OR sections LIKE ? OR parties LIKE ? OR prosecution_officer LIKE ? OR remarks LIKE ? OR EXISTS (SELECT 1 FROM $tableAccused a WHERE a.case_id = $tableCases.id AND a.name LIKE ?) OR EXISTS (SELECT 1 FROM $tableWitnesses w WHERE w.case_id = $tableCases.id AND w.name LIKE ?))');
      args.addAll([like, like, like, like, like, like, like, like]);
    }
    final rows = await db.query(tableCases, where: clauses.join(' AND '),
      whereArgs: args.isEmpty ? null : args, orderBy: 'next_date ${ascending ? 'ASC' : 'DESC'}, id DESC');
    return rows.map(CaseModel.fromMap).toList();
  }

  Future<List<CaseModel>> getArchivedCases({String? query, bool ascending = true}) =>
      _getLifecycleCases(where: 'archived_at_utc IS NOT NULL AND deleted_at_utc IS NULL',
        query: query, ascending: ascending);

  Future<List<CaseModel>> getDeletedCases({String? query, bool ascending = true}) =>
      _getLifecycleCases(where: 'deleted_at_utc IS NOT NULL', query: query, ascending: ascending);

  Future<int> getArchivedCaseCount() async {
    final db = await database;
    return Sqflite.firstIntValue(await db.rawQuery(
      'SELECT COUNT(*) FROM $tableCases WHERE archived_at_utc IS NOT NULL AND deleted_at_utc IS NULL')) ?? 0;
  }

  Future<int> getDeletedCaseCount() async {
    final db = await database;
    return Sqflite.firstIntValue(await db.rawQuery(
      'SELECT COUNT(*) FROM $tableCases WHERE deleted_at_utc IS NOT NULL')) ?? 0;
  }

  Future<List<CaseModel>> getFilteredCases({
    String? query, String? dateFrom, String? dateTo, bool overdueOnly = false,
    String? courtName, String? caseStage, String? fileCategory,
    String? custodyStatus, String? disposalStatus, String? summonStatus,
    int? year, bool ascending = true,
  }) async {
    final db = await database;
    final where = <String>['archived_at_utc IS NULL', 'deleted_at_utc IS NULL'];
    final args = <Object?>[];

    if (overdueOnly) {
      where.add("date(next_date) = next_date AND next_date < ? AND disposal_status = 'लंबित' AND COALESCE(NULLIF(TRIM(pairvi_done_date), ''), '') < next_date");
      args.add(AppConstants.todayYmd());
    } else {
      // Date-bounded register lists use the same valid ISO-date rule as the dashboard.
      if ((dateFrom != null && dateFrom.isNotEmpty) ||
          (dateTo != null && dateTo.isNotEmpty)) {
        where.add('date(next_date) = next_date');
      }
      if (dateFrom != null && dateFrom.isNotEmpty) { where.add('next_date >= ?'); args.add(dateFrom); }
      if (dateTo != null && dateTo.isNotEmpty) { where.add('next_date <= ?'); args.add(dateTo); }
    }
    if (courtName != null && courtName.isNotEmpty) { where.add('court_name = ?'); args.add(courtName); }
    if (caseStage != null && caseStage.isNotEmpty) { where.add('case_stage = ?'); args.add(caseStage); }
    if (fileCategory != null && fileCategory.isNotEmpty) { where.add('file_category = ?'); args.add(fileCategory); }
    if (custodyStatus != null && custodyStatus.isNotEmpty) { where.add('custody_status = ?'); args.add(custodyStatus); }
    if (disposalStatus != null && disposalStatus.isNotEmpty) { where.add('disposal_status = ?'); args.add(disposalStatus); }
    if (summonStatus != null && summonStatus.isNotEmpty) {
      where.add("COALESCE(NULLIF(TRIM(summon_status), ''), 'अनिर्दिष्ट') = ?");
      args.add(summonStatus);
    }
    if (year != null) { where.add('year = ?'); args.add(year); }
    if (query != null && query.trim().isNotEmpty) {
      final like = '%${query.trim()}%';
      where.add('(mukadma_no LIKE ? OR crime_no LIKE ? OR sections LIKE ? OR parties LIKE ? OR prosecution_officer LIKE ? OR remarks LIKE ? OR EXISTS (SELECT 1 FROM $tableAccused a WHERE a.case_id = $tableCases.id AND a.name LIKE ?) OR EXISTS (SELECT 1 FROM $tableWitnesses w WHERE w.case_id = $tableCases.id AND w.name LIKE ?))');
      args.addAll([like, like, like, like, like, like, like, like]);
    }

    final rows = await db.query(
      tableCases,
      where: where.isEmpty ? null : where.join(' AND '),
      whereArgs: args.isEmpty ? null : args,
      orderBy: 'next_date ${ascending ? 'ASC' : 'DESC'}, id DESC',
    );
    return rows.map(CaseModel.fromMap).toList();
  }

  Future<int> addPairviTask({
    required String title,
    required String priority,
    required String dueDate,
    String? reminderAtUtc,
  }) async {
    final cleanTitle = title.trim();
    if (cleanTitle.isEmpty || cleanTitle.length > 120) {
      throw ArgumentError('कार्य का नाम 1 से 120 अक्षरों के बीच होना चाहिए।');
    }
    if (!const {'high', 'normal', 'low'}.contains(priority)) {
      throw ArgumentError('कार्य की प्राथमिकता अमान्य है।');
    }
    if (!_isValidYmd(dueDate)) {
      throw ArgumentError('कार्य की नियत तारीख़ अमान्य है।');
    }
    if (reminderAtUtc != null &&
        (DateTime.tryParse(reminderAtUtc) == null ||
            !DateTime.parse(reminderAtUtc).isUtc)) {
      throw ArgumentError('रिमाइंडर का समय UTC प्रारूप में होना चाहिए।');
    }

    final db = await database;
    final now = DateTime.now().toUtc().toIso8601String();
    return db.transaction((txn) async {
      final id = await txn.insert(tablePairviTasks, {
        'title': cleanTitle,
        'priority': priority,
        'due_date': dueDate,
        'is_done': 0,
        'reminder_at_utc': reminderAtUtc,
        'created_at_utc': now,
        'updated_at_utc': now,
      });
      await AuditTrailService.append(
        txn,
        eventType: 'task.created',
        entityType: 'task',
        entityId: '$id',
        details: {'priority': priority, 'reminder_enabled': reminderAtUtc != null},
      );
      return id;
    });
  }

  Future<int> updatePairviTask({
    required int id,
    required String title,
    required String priority,
    required String dueDate,
    String? reminderAtUtc,
  }) async {
    final cleanTitle = title.trim();
    if (id <= 0 || cleanTitle.isEmpty || cleanTitle.length > 120) {
      throw ArgumentError('कार्य विवरण अमान्य है।');
    }
    if (!const {'high', 'normal', 'low'}.contains(priority)) {
      throw ArgumentError('कार्य की प्राथमिकता अमान्य है।');
    }
    if (!_isValidYmd(dueDate)) {
      throw ArgumentError('कार्य की नियत तारीख़ अमान्य है।');
    }
    if (reminderAtUtc != null &&
        (DateTime.tryParse(reminderAtUtc) == null ||
            !DateTime.parse(reminderAtUtc).isUtc)) {
      throw ArgumentError('रिमाइंडर का समय UTC प्रारूप में होना चाहिए।');
    }

    final db = await database;
    return db.transaction((txn) async {
      final changed = await txn.update(
        tablePairviTasks,
        {
          'title': cleanTitle,
          'priority': priority,
          'due_date': dueDate,
          'reminder_at_utc': reminderAtUtc,
          'updated_at_utc': DateTime.now().toUtc().toIso8601String(),
        },
        where: 'id = ?',
        whereArgs: [id],
      );
      if (changed > 0) {
        await AuditTrailService.append(
          txn,
          eventType: 'task.updated',
          entityType: 'task',
          entityId: '$id',
          details: {'priority': priority, 'reminder_enabled': reminderAtUtc != null},
        );
      }
      return changed;
    });
  }

  Future<int> setPairviTaskDone(int id, bool isDone) async {
    final db = await database;
    return db.transaction((txn) async {
      final changed = await txn.update(
        tablePairviTasks,
        {
          'is_done': isDone ? 1 : 0,
          'updated_at_utc': DateTime.now().toUtc().toIso8601String(),
        },
        where: 'id = ?',
        whereArgs: [id],
      );
      if (changed > 0) {
        await AuditTrailService.append(
          txn,
          eventType: isDone ? 'task.completed' : 'task.reopened',
          entityType: 'task',
          entityId: '$id',
        );
      }
      return changed;
    });
  }

  Future<int> deletePairviTask(int id) async {
    final db = await database;
    return db.transaction((txn) async {
      final deleted = await txn.delete(
        tablePairviTasks,
        where: 'id = ?',
        whereArgs: [id],
      );
      if (deleted > 0) {
        await AuditTrailService.append(
          txn,
          eventType: 'task.deleted',
          entityType: 'task',
          entityId: '$id',
        );
      }
      return deleted;
    });
  }

  Future<List<PairviTask>> getPairviTasks({
    int limit = 40,
    int offset = 0,
  }) async {
    final db = await database;
    final safeLimit = limit.clamp(1, 500).toInt();
    final safeOffset = offset < 0 ? 0 : offset;
    final rows = await db.query(
      tablePairviTasks,
      orderBy: "is_done ASC, CASE priority WHEN 'high' THEN 0 WHEN 'normal' THEN 1 ELSE 2 END, due_date ASC, id DESC",
      limit: safeLimit,
      offset: safeOffset,
    );
    return rows.map(PairviTask.fromMap).toList();
  }

  bool _isValidYmd(String value) {
    if (!RegExp(r'^\d{4}-\d{2}-\d{2}$').hasMatch(value)) return false;
    final parsed = DateTime.tryParse(value);
    return parsed != null && AppConstants.toYmd(parsed) == value;
  }

  Future<DashboardSummary> getDashboardSummary() async {
    final db = await database;
    final today = AppConstants.todayYmd();
    final weekEnd = AppConstants.addDaysYmd(7);

    // Keep all dashboard headline counts in one aggregate query so the
    // displayed totals use the same database snapshot and predicates.
    final aggregate = await db.rawQuery('''
      SELECT
        COUNT(*) AS total_count,
        SUM(CASE
          WHEN disposal_status = 'लंबित'
            AND date(next_date) = next_date
            AND next_date < ?
            AND COALESCE(NULLIF(TRIM(pairvi_done_date), ''), '') < next_date
          THEN 1 ELSE 0 END) AS overdue_count,
        SUM(CASE
          WHEN disposal_status NOT IN ('लंबित', 'सज़ा (Conviction)', 'दोषमुक्ति (Acquittal)', 'अन्य निस्तारण')
            OR disposal_status IS NULL OR TRIM(disposal_status) = ''
          THEN 1 ELSE 0 END) AS unknown_status_count,
        SUM(CASE
          WHEN next_date IS NULL OR TRIM(next_date) = ''
            OR date(next_date) IS NULL OR date(next_date) != next_date
          THEN 1 ELSE 0 END) AS unknown_date_count,
        SUM(CASE
          WHEN disposal_status = 'लंबित' AND date(next_date) = next_date AND next_date = ?
          THEN 1 ELSE 0 END) AS today_count,
        SUM(CASE
          WHEN disposal_status = 'लंबित' AND date(next_date) = next_date AND next_date > ? AND next_date <= ?
          THEN 1 ELSE 0 END) AS next7_count
      FROM $tableCases
      WHERE archived_at_utc IS NULL AND deleted_at_utc IS NULL
    ''', [today, today, today, weekEnd]);
    final counts = aggregate.single;

    final todayRows = await db.query(
      tableCases,
      where: "archived_at_utc IS NULL AND deleted_at_utc IS NULL AND date(next_date) = next_date AND next_date = ? AND disposal_status = 'लंबित'",
      whereArgs: [today],
      orderBy: 'court_name ASC, id DESC',
    );
    final upcomingRows = await db.query(
      tableCases,
      where: "archived_at_utc IS NULL AND deleted_at_utc IS NULL AND date(next_date) = next_date AND next_date > ? AND next_date <= ? AND disposal_status = 'लंबित'",
      whereArgs: [today, weekEnd],
      orderBy: 'next_date ASC, court_name ASC, id DESC',
    );

    int count(String key) => (counts[key] as num?)?.toInt() ?? 0;
    return DashboardSummary(
      totalCount: count('total_count'),
      todayCount: count('today_count'),
      next7DaysCount: count('next7_count'),
      overdueCount: count('overdue_count'),
      unknownStatusCount: count('unknown_status_count'),
      unknownDateCount: count('unknown_date_count'),
      todayCases: todayRows.map(CaseModel.fromMap).toList(),
      upcomingCases: upcomingRows.map(CaseModel.fromMap).toList(),
    );
  }

  Future<List<StatItem>> getGroupedCounts(String column) async {
    const allowed = {
      'court_name', 'year', 'case_stage', 'file_category',
      'disposal_status', 'custody_status', 'summon_status',
      'prosecution_officer', 'suchna_tag',
    };
    if (!allowed.contains(column)) return [];
    try {
      final db = await database;
      final labelExpr = column == 'year'
          ? 'CAST(year AS TEXT)'
          : "COALESCE(NULLIF(TRIM($column), ''), 'अनिर्दिष्ट')";
      final orderBy = column == 'year' ? 'year DESC' : 'total DESC';
      final rows = await db.rawQuery(
        'SELECT $labelExpr AS label, COUNT(*) AS total FROM $tableCases WHERE archived_at_utc IS NULL AND deleted_at_utc IS NULL GROUP BY $labelExpr ORDER BY $orderBy',
      );
      return rows
          .map((r) => StatItem(label: '${r['label'] ?? 'अनिर्दिष्ट'}', count: (r['total'] as int?) ?? 0))
          .toList();
    } catch (_) {
      return [];
    }
  }

  Future<List<int>> getDistinctYears() async {
    final db = await database;
    final rows = await db.rawQuery('SELECT DISTINCT year FROM $tableCases WHERE archived_at_utc IS NULL AND deleted_at_utc IS NULL ORDER BY year DESC');
    return rows.map((r) => (r['year'] as int?) ?? 0).where((y) => y > 0).toList();
  }

  Future<void> insertSampleCases() async {
    final today = AppConstants.todayYmd();
    final samples = [
      CaseModel(
        mukadmaNo: '142/2025', crimeNo: '218/2024', year: 2024,
        sections: '103(1), 3(5) BNS', parties: 'राज्य बनाम राजेश कुमार आदि',
        courtName: 'ASJ', caseStage: 'साक्ष्य', nextDate: today,
        prosecutionOfficer: 'श्री अनिल मिश्रा (DGC)', fileCategory: 'Operation Conviction',
        custodyStatus: 'जेल में', remarks: 'गवाह PW-2 को समन तामील कराया गया।',
      ),
      CaseModel(
        mukadmaNo: '89/2025', crimeNo: '104/2025', year: 2025,
        sections: '65(1) BNS व 5/6 POCSO Act', parties: 'राज्य बनाम सोनू उर्फ़ दीपक',
        courtName: 'POCSO', caseStage: 'बहस', nextDate: today,
        prosecutionOfficer: 'श्रीमती कविता शर्मा (ADGC)', fileCategory: 'Operation Conviction',
        custodyStatus: 'जेल में', remarks: 'अंतिम बहस हेतु नियत।',
      ),
      CaseModel(
        mukadmaNo: '225/2024', crimeNo: '176/2024', year: 2024,
        sections: '376, 506 IPC', parties: 'राज्य बनाम अजय पाल',
        courtName: 'FTC', caseStage: 'निर्णय', nextDate: AppConstants.addDaysYmd(5),
        prosecutionOfficer: 'श्री प्रदीप दुबे (ADGC)', fileCategory: 'Operation Conviction',
        custodyStatus: 'जेल में', disposalStatus: 'सज़ा (Conviction)',
        disposalNote: '10 वर्ष कठोर कारावास व ₹50,000 अर्थदंड',
        remarks: 'दोषसिद्ध।',
      ),
    ];
    for (final s in samples) {
      await insertCase(s);
    }
  }
}
).hasMatch(vaultId)) {
        throw StateError('एक attachment recovery record अमान्य है; रजिस्टर सुरक्षित रूप से लॉक रखा गया।');
      }
      final expectedStage = await vault.stagingPathFor(vaultId);
      final expectedFile = await vault.finalPathFor(vaultId);
      if (operation['staging_path'] != expectedStage ||
          operation['file_path'] != expectedFile) {
        throw StateError('एक attachment recovery path सत्यापित नहीं हुआ; कोई फ़ाइल नहीं हटाई गई।');
      }

      final status = (operation['status'] ?? '').toString();
      if (status == 'discard_pending') {
        await vault.deleteVaultArtifacts(vaultId);
        final removed = await db.delete(
          tableAttachmentWriteJournal,
          where: 'vault_id = ? AND status = ?',
          whereArgs: [vaultId, 'discard_pending'],
        );
        if (removed != 1) {
          throw StateError('लंबित अटैचमेंट हटाने का journal पूरा नहीं हुआ।');
        }
        continue;
      }
      if (status != 'pending' && status != 'ready') {
        throw StateError('एक attachment recovery स्थिति अमान्य है; कोई फ़ाइल नहीं बदली गई।');
      }

      final existingRows = await db.query(
        tableAttachments,
        where: 'vault_id = ? AND storage_kind = ?',
        whereArgs: [vaultId, 'vault'],
      );
      if (existingRows.length > 1) {
        throw StateError('एक vault attachment के duplicate records मिले; recovery रोक दी गई।');
      }
      if (existingRows.isNotEmpty) {
        final existing = existingRows.first;
        if (existing['file_path'] != expectedFile ||
            existing['file_name'] != operation['file_name'] ||
            existing['file_type'] != operation['file_type'] ||
            existing['case_id'] != operation['case_id']) {
          throw StateError('Attachment metadata journal से मेल नहीं खाता; recovery रोक दी गई।');
        }
        if (!await vault.isAvailableVaultFile(expectedFile)) {
          throw StateError('एक saved encrypted attachment सत्यापित नहीं हुआ; कोई fallback नहीं किया गया।');
        }
        final removed = await db.delete(
          tableAttachmentWriteJournal, where: 'vault_id = ?', whereArgs: [vaultId],
        );
        if (removed != 1) throw StateError('Attachment journal पूरा नहीं हुआ।');
        continue;
      }

      if (status == 'pending') {
        final promoted = await vault.promoteStagedFile(vaultId);
        if (!promoted) {
          // Encryption did not leave a filesystem artifact. No attachment row
          // was committed, so this write intent is safe to abandon.
          final removed = await db.delete(
            tableAttachmentWriteJournal,
            where: 'vault_id = ? AND status = ?',
            whereArgs: [vaultId, 'pending'],
          );
          if (removed != 1) throw StateError('खाली pending journal साफ़ नहीं हुआ।');
          continue;
        }
      }

      if (!await vault.isAvailableVaultFile(expectedFile)) {
        throw StateError('एक pending encrypted attachment सत्यापित नहीं हुआ; ciphertext सुरक्षित रखा गया।');
      }

      final caseId = operation['case_id'] as int?;
      if (caseId == null) {
        await db.update(
          tableAttachmentWriteJournal,
          {'status': 'ready'},
          where: 'vault_id = ?',
          whereArgs: [vaultId],
        );
        continue;
      }

      await db.transaction((txn) async {
        await _ensureCaseActive(txn, caseId);
        final linked = await txn.query(
          tableAttachments,
          where: 'vault_id = ? AND storage_kind = ?',
          whereArgs: [vaultId, 'vault'],
          limit: 1,
        );
        if (linked.isEmpty) {
          final id = await txn.insert(tableAttachments, {
            'case_id': caseId,
            'file_name': operation['file_name'],
            'file_path': expectedFile,
            'file_type': operation['file_type'],
            'storage_kind': 'vault',
            'vault_id': vaultId,
          }, conflictAlgorithm: ConflictAlgorithm.abort);
          await AuditTrailService.append(
            txn,
            eventType: 'attachment.created',
            entityType: 'attachment',
            entityId: '$id',
            details: {'case_id': caseId, 'recovered': true},
          );
        } else {
          final linkedRow = linked.first;
          if (linkedRow['case_id'] != caseId ||
              linkedRow['file_path'] != expectedFile) {
            throw StateError('Recovered attachment किसी दूसरे record से जुड़ा है।');
          }
        }
        final removed = await txn.delete(
          tableAttachmentWriteJournal,
          where: 'vault_id = ?',
          whereArgs: [vaultId],
        );
        if (removed != 1) throw StateError('Recovered attachment journal commit नहीं हुआ।');
      });
    }

    await processPendingAttachmentFileDeletions();
  }

  Future<int> archiveCase(int id, {required String reason}) async {
    final cleanReason = reason.trim();
    if (id <= 0 || cleanReason.isEmpty || cleanReason.length > 1000) throw ArgumentError('आर्काइव करने का कारण लिखें।');
    final db = await database;
    return db.transaction((txn) async {
      final rows = await txn.query(tableCases, columns: ['disposal_status', 'archived_at_utc', 'deleted_at_utc'],
        where: 'id = ?', whereArgs: [id], limit: 1);
      if (rows.isEmpty) throw StateError('मुकदमा रिकॉर्ड नहीं मिला।');
      final row = rows.first;
      final status = (row['disposal_status'] ?? '').toString();
      if (row['deleted_at_utc'] != null || row['archived_at_utc'] != null) throw StateError('मुकदमा पहले से आर्काइव या रीसायकल बिन में है।');
      if (!AppConstants.disposalOptions.contains(status) || status == 'लंबित') throw StateError('केवल निस्तारित मुकदमा आर्काइव किया जा सकता है।');
      final changed = await txn.update(tableCases, {'archived_at_utc': DateTime.now().toUtc().toIso8601String()},
        where: 'id = ? AND archived_at_utc IS NULL AND deleted_at_utc IS NULL', whereArgs: [id]);
      if (changed != 1) throw StateError('आर्काइव स्थिति सुरक्षित नहीं हुई।');
      await AuditTrailService.append(txn, eventType: 'case.archived', entityType: 'case',
        entityId: '$id', details: {'reason': cleanReason, 'disposal_status': status});
      return changed;
    });
  }

  Future<int> unarchiveCase(int id, {required String reason}) async {
    final cleanReason = reason.trim();
    if (id <= 0 || cleanReason.isEmpty || cleanReason.length > 1000) throw ArgumentError('आर्काइव से वापस लाने का कारण लिखें।');
    final db = await database;
    return db.transaction((txn) async {
      final rows = await txn.query(tableCases, columns: ['archived_at_utc', 'deleted_at_utc'], where: 'id = ?', whereArgs: [id], limit: 1);
      if (rows.isEmpty || rows.first['archived_at_utc'] == null) throw StateError('आर्काइव मुकदमा नहीं मिला।');
      if (rows.first['deleted_at_utc'] != null) throw StateError('रीसायकल बिन के मुकदमे को पहले Restore करें।');
      final changed = await txn.update(tableCases, {'archived_at_utc': null},
        where: 'id = ? AND archived_at_utc IS NOT NULL AND deleted_at_utc IS NULL', whereArgs: [id]);
      if (changed == 1) {
        await AuditTrailService.append(txn, eventType: 'case.unarchived', entityType: 'case',
          entityId: '$id', details: {'reason': cleanReason});
      }
      return changed;
    });
  }

  /// Reversible delete: preserve the case ID and every related record/file.
  Future<int> deleteCase(int id, {required String reason}) async {
    final cleanReason = reason.trim();
    if (id <= 0 || cleanReason.isEmpty || cleanReason.length > 1000) throw ArgumentError('हटाने का कारण लिखें।');
    final db = await database;
    return db.transaction((txn) async {
      final rows = await txn.query(tableCases, columns: ['deleted_at_utc'], where: 'id = ?', whereArgs: [id], limit: 1);
      if (rows.isEmpty) throw StateError('मुकदमा रिकॉर्ड नहीं मिला।');
      if (rows.first['deleted_at_utc'] != null) throw StateError('मुकदमा पहले से रीसायकल बिन में है।');
      final changed = await txn.update(tableCases, {'deleted_at_utc': DateTime.now().toUtc().toIso8601String()},
        where: 'id = ? AND deleted_at_utc IS NULL', whereArgs: [id]);
      if (changed != 1) throw StateError('मुकदमा रीसायकल बिन में नहीं भेजा जा सका।');
      await AuditTrailService.append(txn, eventType: 'case.deleted', entityType: 'case', entityId: '$id',
        details: {'reason': cleanReason});
      return changed;
    });
  }

  Future<int> restoreCase(int id, {required String reason}) async {
    final cleanReason = reason.trim();
    if (id <= 0 || cleanReason.isEmpty || cleanReason.length > 1000) throw ArgumentError('Restore करने का कारण लिखें।');
    final db = await database;
    return db.transaction((txn) async {
      final rows = await txn.query(tableCases, where: 'id = ?', whereArgs: [id], limit: 1);
      if (rows.isEmpty || rows.first['deleted_at_utc'] == null) throw StateError('रीसायकल बिन का मुकदमा नहीं मिला।');
      final item = CaseModel.fromMap(Map<String, dynamic>.from(rows.first));
      await _rejectDuplicate(txn, item);
      final changed = await txn.update(tableCases, {'deleted_at_utc': null},
        where: 'id = ? AND deleted_at_utc IS NOT NULL', whereArgs: [id]);
      if (changed != 1) throw StateError('मुकदमा Restore नहीं हो सका।');
      await AuditTrailService.append(txn, eventType: 'case.restored', entityType: 'case', entityId: '$id',
        details: {'reason': cleanReason});
      return changed;
    });
  }

  /// Permanent purge is recycle-bin-only and needs typed confirmation plus reason.
  Future<int> purgeCase(int id, {required String confirmationPhrase, required String reason}) async {
    final cleanReason = reason.trim();
    if (confirmationPhrase != 'PERMANENTLY DELETE') throw ArgumentError('स्थायी हटाने की पुष्टि सही नहीं है।');
    if (id <= 0 || cleanReason.isEmpty || cleanReason.length > 1000) throw ArgumentError('स्थायी हटाने का कारण लिखें।');
    final db = await database;
    final purged = await db.transaction((txn) async {
      final rows = await txn.query(tableCases, where: 'id = ? AND deleted_at_utc IS NOT NULL', whereArgs: [id], limit: 1);
      if (rows.isEmpty) throw StateError('स्थायी रूप से हटाने के लिए रिकॉर्ड रीसायकल बिन में होना चाहिए।');
      final attachments = await txn.query(tableAttachments, columns: ['file_path', 'storage_kind'], where: 'case_id = ?', whereArgs: [id]);
      final counts = <String, int>{
        'hearing_count': Sqflite.firstIntValue(await txn.rawQuery('SELECT COUNT(*) FROM $tableHistory WHERE case_id = ?', [id])) ?? 0,
        'witness_count': Sqflite.firstIntValue(await txn.rawQuery('SELECT COUNT(*) FROM $tableWitnesses WHERE case_id = ?', [id])) ?? 0,
        'accused_count': Sqflite.firstIntValue(await txn.rawQuery('SELECT COUNT(*) FROM $tableAccused WHERE case_id = ?', [id])) ?? 0,
        'checklist_count': Sqflite.firstIntValue(await txn.rawQuery('SELECT COUNT(*) FROM $tableCaseChecklistItems WHERE case_id = ?', [id])) ?? 0,
        'related_case_count': Sqflite.firstIntValue(await txn.rawQuery('SELECT COUNT(*) FROM $tableRelatedCases WHERE case_id = ? OR related_case_id = ?', [id, id])) ?? 0,
      };
      await AuditTrailService.append(txn, eventType: 'case.purged', entityType: 'case', entityId: '$id',
        details: {'reason': cleanReason, 'attachment_count': attachments.length, ...counts});
      await _queueAttachmentFileDeletions(txn, attachments);
      // Remove both incoming and outgoing links before physically deleting the case.
      await txn.delete(tableRelatedCases, where: 'case_id = ? OR related_case_id = ?', whereArgs: [id, id]);
      await txn.delete(tableHistory, where: 'case_id = ?', whereArgs: [id]);
      await txn.delete(tableCaseChecklistItems, where: 'case_id = ?', whereArgs: [id]);
      await txn.delete(tableWitnesses, where: 'case_id = ?', whereArgs: [id]);
      await txn.delete(tableAccused, where: 'case_id = ?', whereArgs: [id]);
      await txn.delete(tableAttachments, where: 'case_id = ?', whereArgs: [id]);
      final deleted = await txn.delete(tableCases, where: 'id = ?', whereArgs: [id]);
      if (deleted != 1) throw StateError('रिकॉर्ड स्थायी रूप से हटाया नहीं जा सका।');
      return deleted;
    });
    await processPendingAttachmentFileDeletions();
    return purged;
  }

  /// Legacy bulk delete now moves every record to the reversible recycle bin.
  Future<void> deleteAllCases({String reason = 'Bulk register delete'}) async {
    final cleanReason = reason.trim();
    if (cleanReason.isEmpty || cleanReason.length > 1000) throw ArgumentError('सभी मुकदमों को हटाने का कारण लिखें।');
    final db = await database;
    await db.transaction((txn) async {
      final count = Sqflite.firstIntValue(await txn.rawQuery('SELECT COUNT(*) FROM $tableCases WHERE deleted_at_utc IS NULL')) ?? 0;
      if (count == 0) return;
      await txn.update(tableCases, {'deleted_at_utc': DateTime.now().toUtc().toIso8601String()}, where: 'deleted_at_utc IS NULL');
      await AuditTrailService.append(txn, eventType: 'case.deleted_all', entityType: 'register',
        details: {'case_count': count, 'reason': cleanReason});
    });
  }

  /// Returns a consistent snapshot of every user-data table for a full backup.
  Future<Map<String, List<Map<String, Object?>>>> exportBackupTables() async {
    final db = await database;
    return db.transaction((txn) async {
      await AuditTrailService.append(txn, eventType: 'backup.export', entityType: 'backup',
        details: const {'format': 'database_snapshot'});
      final cases = await txn.query(tableCases, orderBy: 'id ASC');
      final accused = await txn.query(tableAccused, orderBy: 'id ASC');
      final witnesses = await txn.query(tableWitnesses, orderBy: 'id ASC');
      final history = await txn.query(tableHistory, orderBy: 'id ASC');
      final attachments = await txn.query(tableAttachments, orderBy: 'id ASC');
      final pairviTasks = await txn.query(tablePairviTasks, orderBy: 'id ASC');
      final relatedCases = await txn.query(tableRelatedCases, orderBy: 'case_id ASC, related_case_id ASC');
      return {
        'cases': cases,
        'case_related_cases': relatedCases,
        'accused': accused,
        'witnesses': witnesses,
        'hearing_history': history,
        'attachments': attachments,
        'pairvi_tasks': pairviTasks,
        AuditTrailService.tableName: await txn.query(
          AuditTrailService.tableName,
          orderBy: 'id ASC',
        ),
      };
    });
  }

  Future<List<String>> getAllAttachmentPaths() async {
    final db = await database;
    final rows = await db.query(tableAttachments, columns: ['file_path']);
    return rows.map((row) => (row['file_path'] ?? '').toString())
        .where((path) => path.isNotEmpty).toList();
  }

  /// Replaces all user data atomically. Attachment paths are mapped to files
  /// already copied and verified in the app's private documents directory.
  Future<void> restoreBackupTables(
    Map<String, dynamic> data,
    Map<String, String> restoredAttachmentPaths,
  ) async {
    final db = await database;
    List<Map<String, Object?>> rows(String key) {
      final value = data[key];
      if (value is! List) throw FormatException('बैकअप में $key सूची उपलब्ध नहीं है');
      return value.map((row) {
        if (row is! Map) throw FormatException('बैकअप में $key का रिकॉर्ड अमान्य है');
        return Map<String, Object?>.from(row);
      }).toList();
    }

    final cases = rows('cases');
    final accused = rows('accused');
    final witnesses = rows('witnesses');
    final history = rows('hearing_history');
    final attachments = rows('attachments');
    final pairviTasks = data['pairvi_tasks'] == null
        ? <Map<String, Object?>>[]
        : rows('pairvi_tasks');
    final caseChecklistItems = data['case_checklist_items'] == null
        ? <Map<String, Object?>>[]
        : rows('case_checklist_items');
    final relatedCases = data['case_related_cases'] == null
        ? <Map<String, Object?>>[]
        : rows('case_related_cases');

    await db.transaction((txn) async {
      await txn.delete(tablePairviTasks);
      await txn.delete(tableRelatedCases);
      await txn.delete(tableCaseChecklistItems);
      await txn.delete(tableAttachments);
      await txn.delete(tableHistory);
      await txn.delete(tableWitnesses);
      await txn.delete(tableAccused);
      await txn.delete(tableCases);

      Future<void> insertRows(String table, List<Map<String, Object?>> values) async {
        for (final row in values) {
          await txn.insert(table, row, conflictAlgorithm: ConflictAlgorithm.abort);
        }
      }

      await insertRows(tableCases, cases);
      await insertRows(tableRelatedCases, relatedCases);
      await insertRows(tableAccused, accused);
      await insertRows(tableWitnesses, witnesses);
      await insertRows(tableHistory, history);
      await insertRows(tablePairviTasks, pairviTasks);
      await insertRows(tableCaseChecklistItems, caseChecklistItems);

      for (final row in attachments) {
        final archivePath = (row['file_path'] ?? '').toString();
        final localPath = restoredAttachmentPaths[archivePath];
        if (localPath == null) {
          throw const FormatException('बैकअप की अटैचमेंट फ़ाइल उपलब्ध नहीं है');
        }
        row['file_path'] = localPath;
        await txn.insert(tableAttachments, row, conflictAlgorithm: ConflictAlgorithm.abort);
      }
      await AuditTrailService.append(txn, eventType: 'backup.restored', entityType: 'backup',
        details: {'case_count': cases.length});
    });
  }

  // CSV contains case rows only. Never delete related records during CSV import.
  Future<int> importCases(List<CaseModel> items) async {
    final db = await database;
    return db.transaction((txn) async {
      int count = 0;
      for (final item in items) {
        await _rejectDuplicate(txn, item);
        final map = item.toMap()..remove('id');
        final caseId = await txn.insert(
          tableCases,
          map,
          conflictAlgorithm: ConflictAlgorithm.abort,
        );
        await AuditTrailService.append(
          txn,
          eventType: 'case.imported',
          entityType: 'case',
          entityId: '$caseId',
          details: const {'source': 'csv'},
        );
        count++;
      }
      return count;
    });
  }

  // Hearing History CRUD
  Future<int> addHearingHistory(HearingHistoryItem item) async {
    final db = await database;
    return db.transaction((txn) async {
      await _ensureCaseActive(txn, item.caseId);
      final id = await txn.insert(tableHistory, item.toMap()..remove('id'));
      await AuditTrailService.append(txn, eventType: 'hearing.created', entityType: 'hearing',
        entityId: '$id', details: {'case_id': item.caseId});
      return id;
    });
  }

  Future<void> addHearingEntryAndUpdateCase(HearingHistoryItem item, {required String nextDate, required String caseStage}) async {
    final db = await database;
    await db.transaction((txn) async {
      await _ensureCaseActive(txn, item.caseId);
      await txn.insert(tableHistory, item.toMap()..remove('id'));
      final updated = await txn.update(tableCases, {'next_date': nextDate, 'case_stage': caseStage}, where: 'id = ?', whereArgs: [item.caseId]);
      if (updated != 1) throw StateError('मुकदमा रिकॉर्ड नहीं मिला; कार्यवाही सुरक्षित नहीं हुई');
      await AuditTrailService.append(txn, eventType: 'hearing.created', entityType: 'hearing',
        details: {'case_id': item.caseId});
    });
  }

  Future<List<HearingHistoryItem>> getHearingHistory(int caseId) async {
    final db = await database;
    final rows = await db.query(tableHistory, where: 'case_id = ?', whereArgs: [caseId], orderBy: 'hearing_date DESC, id DESC');
    return rows.map(HearingHistoryItem.fromMap).toList();
  }

  // Witness CRUD
  Future<void> replaceAccusedForCase(int caseId, List<AccusedItem> list) async {
    final db = await database;
    await db.transaction((txn) async {
      await _ensureCaseActive(txn, caseId);
      await txn.delete(tableAccused, where: 'case_id = ?', whereArgs: [caseId]);
      for (final a in list) {
        await txn.insert(tableAccused, a.toMap()..remove('id'));
      }
      await AuditTrailService.append(txn, eventType: 'accused.replaced', entityType: 'accused_group',
        entityId: '$caseId', details: {'count': list.length});
    });
  }

  Future<List<AccusedItem>> getAccused(int caseId) async {
    final db = await database;
    final rows = await db.query(tableAccused, where: 'case_id = ?', whereArgs: [caseId], orderBy: 'id ASC');
    return rows.map(AccusedItem.fromMap).toList();
  }

  Future<int> updateWitnessExamStatus(int id, String examStatus) async {
    final db = await database;
    return db.transaction((txn) async {
      final rows = await txn.query(tableWitnesses, columns: ['case_id'], where: 'id = ?', whereArgs: [id], limit: 1);
      if (rows.isEmpty) return 0;
      await _ensureCaseActive(txn, rows.first['case_id'] as int);
      final changed = await txn.update(tableWitnesses, {'exam_status': examStatus}, where: 'id = ?', whereArgs: [id]);
      if (changed > 0) {
        await AuditTrailService.append(txn, eventType: 'witness.updated', entityType: 'witness',
          entityId: '$id', details: const {'field': 'exam_status'});
      }
      return changed;
    });
  }

  Future<void> replaceWitnessesForCase(int caseId, List<WitnessItem> list) async {
    final db = await database;
    await db.transaction((txn) async {
      await _ensureCaseActive(txn, caseId);
      await txn.delete(tableWitnesses, where: 'case_id = ?', whereArgs: [caseId]);
      for (final w in list) {
        await txn.insert(tableWitnesses, w.toMap()..remove('id'));
      }
      await AuditTrailService.append(txn, eventType: 'witnesses.replaced', entityType: 'witness_group',
        entityId: '$caseId', details: {'count': list.length});
    });
  }

  Future<int> addWitness(WitnessItem item) async {
    final db = await database;
    return db.transaction((txn) async {
      await _ensureCaseActive(txn, item.caseId);
      final id = await txn.insert(tableWitnesses, item.toMap()..remove('id'));
      await AuditTrailService.append(txn, eventType: 'witness.created', entityType: 'witness',
        entityId: '$id', details: {'case_id': item.caseId});
      return id;
    });
  }

  Future<int> updateWitnessStatus(int id, String status) async {
    final db = await database;
    return db.transaction((txn) async {
      final rows = await txn.query(tableWitnesses, columns: ['case_id'], where: 'id = ?', whereArgs: [id], limit: 1);
      if (rows.isEmpty) return 0;
      await _ensureCaseActive(txn, rows.first['case_id'] as int);
      final changed = await txn.update(tableWitnesses, {'summon_status': status}, where: 'id = ?', whereArgs: [id]);
      if (changed > 0) {
        await AuditTrailService.append(txn, eventType: 'witness.updated', entityType: 'witness',
          entityId: '$id', details: const {'field': 'summon_status'});
      }
      return changed;
    });
  }

  Future<int> deleteWitness(int id) async {
    final db = await database;
    return db.transaction((txn) async {
      final rows = await txn.query(tableWitnesses, columns: ['case_id'], where: 'id = ?', whereArgs: [id], limit: 1);
      if (rows.isEmpty) return 0;
      await _ensureCaseActive(txn, rows.first['case_id'] as int);
      final deleted = await txn.delete(tableWitnesses, where: 'id = ?', whereArgs: [id]);
      if (deleted > 0) {
        await AuditTrailService.append(txn, eventType: 'witness.deleted', entityType: 'witness', entityId: '$id');
      }
      return deleted;
    });
  }

  Future<List<WitnessItem>> getWitnesses(int caseId) async {
    final db = await database;
    final rows = await db.query(tableWitnesses, where: 'case_id = ?', whereArgs: [caseId], orderBy: 'id ASC');
    return rows.map(WitnessItem.fromMap).toList();
  }

  // Attachment CRUD
  Future<int> addAttachment(AttachmentItem item) async {
    final db = await database;
    return db.transaction((txn) async {
      await _ensureCaseActive(txn, item.caseId);
      final id = await txn.insert(tableAttachments, item.toMap()..remove('id'));
      await AuditTrailService.append(txn, eventType: 'attachment.created', entityType: 'attachment',
        entityId: '$id', details: {'case_id': item.caseId});
      return id;
    });
  }

  Future<int> deleteAttachment(int id) async {
    final db = await database;
    final deleted = await db.transaction((txn) async {
      final rows = await txn.query(
        tableAttachments,
        columns: ['case_id', 'file_path', 'storage_kind'],
        where: 'id = ?',
        whereArgs: [id],
        limit: 1,
      );
      if (rows.isEmpty) return 0;
      await _ensureCaseActive(txn, rows.first['case_id'] as int);
      await _queueAttachmentFileDeletions(txn, rows);
      final deleted = await txn.delete(tableAttachments, where: 'id = ?', whereArgs: [id]);
      if (deleted > 0) {
        await AuditTrailService.append(txn, eventType: 'attachment.deleted', entityType: 'attachment', entityId: '$id');
      }
      return deleted;
    });
    await processPendingAttachmentFileDeletions();
    return deleted;
  }

  Future<int> renameAttachment(int id, String fileName, String filePath) async {
    final db = await database;
    return db.transaction((txn) async {
      final rows = await txn.query(tableAttachments, columns: ['case_id'], where: 'id = ?', whereArgs: [id], limit: 1);
      if (rows.isEmpty) return 0;
      await _ensureCaseActive(txn, rows.first['case_id'] as int);
      final changed = await txn.update(
        tableAttachments, {'file_name': fileName, 'file_path': filePath},
        where: 'id = ?', whereArgs: [id],
      );
      if (changed > 0) {
        await AuditTrailService.append(txn, eventType: 'attachment.renamed',
          entityType: 'attachment', entityId: '$id');
      }
      return changed;
    });
  }

  Future<List<AttachmentItem>> getAttachments(int caseId) async {
    final db = await database;
    final rows = await db.query(tableAttachments, where: 'case_id = ?', whereArgs: [caseId], orderBy: 'id DESC');
    return rows.map(AttachmentItem.fromMap).toList();
  }

  Future<List<CaseModel>> _getLifecycleCases({required String where, String? query, bool ascending = true}) async {
    final db = await database;
    final clauses = <String>[where];
    final args = <Object?>[];
    if (query != null && query.trim().isNotEmpty) {
      final like = '%${query.trim()}%';
      clauses.add('(mukadma_no LIKE ? OR crime_no LIKE ? OR sections LIKE ? OR parties LIKE ? OR prosecution_officer LIKE ? OR remarks LIKE ? OR EXISTS (SELECT 1 FROM $tableAccused a WHERE a.case_id = $tableCases.id AND a.name LIKE ?) OR EXISTS (SELECT 1 FROM $tableWitnesses w WHERE w.case_id = $tableCases.id AND w.name LIKE ?))');
      args.addAll([like, like, like, like, like, like, like, like]);
    }
    final rows = await db.query(tableCases, where: clauses.join(' AND '),
      whereArgs: args.isEmpty ? null : args, orderBy: 'next_date ${ascending ? 'ASC' : 'DESC'}, id DESC');
    return rows.map(CaseModel.fromMap).toList();
  }

  Future<List<CaseModel>> getArchivedCases({String? query, bool ascending = true}) =>
      _getLifecycleCases(where: 'archived_at_utc IS NOT NULL AND deleted_at_utc IS NULL',
        query: query, ascending: ascending);

  Future<List<CaseModel>> getDeletedCases({String? query, bool ascending = true}) =>
      _getLifecycleCases(where: 'deleted_at_utc IS NOT NULL', query: query, ascending: ascending);

  Future<int> getArchivedCaseCount() async {
    final db = await database;
    return Sqflite.firstIntValue(await db.rawQuery(
      'SELECT COUNT(*) FROM $tableCases WHERE archived_at_utc IS NOT NULL AND deleted_at_utc IS NULL')) ?? 0;
  }

  Future<int> getDeletedCaseCount() async {
    final db = await database;
    return Sqflite.firstIntValue(await db.rawQuery(
      'SELECT COUNT(*) FROM $tableCases WHERE deleted_at_utc IS NOT NULL')) ?? 0;
  }

  Future<List<CaseModel>> getFilteredCases({
    String? query, String? dateFrom, String? dateTo, bool overdueOnly = false,
    String? courtName, String? caseStage, String? fileCategory,
    String? custodyStatus, String? disposalStatus, String? summonStatus,
    int? year, bool ascending = true,
  }) async {
    final db = await database;
    final where = <String>['archived_at_utc IS NULL', 'deleted_at_utc IS NULL'];
    final args = <Object?>[];

    if (overdueOnly) {
      where.add("date(next_date) = next_date AND next_date < ? AND disposal_status = 'लंबित' AND COALESCE(NULLIF(TRIM(pairvi_done_date), ''), '') < next_date");
      args.add(AppConstants.todayYmd());
    } else {
      // Date-bounded register lists use the same valid ISO-date rule as the dashboard.
      if ((dateFrom != null && dateFrom.isNotEmpty) ||
          (dateTo != null && dateTo.isNotEmpty)) {
        where.add('date(next_date) = next_date');
      }
      if (dateFrom != null && dateFrom.isNotEmpty) { where.add('next_date >= ?'); args.add(dateFrom); }
      if (dateTo != null && dateTo.isNotEmpty) { where.add('next_date <= ?'); args.add(dateTo); }
    }
    if (courtName != null && courtName.isNotEmpty) { where.add('court_name = ?'); args.add(courtName); }
    if (caseStage != null && caseStage.isNotEmpty) { where.add('case_stage = ?'); args.add(caseStage); }
    if (fileCategory != null && fileCategory.isNotEmpty) { where.add('file_category = ?'); args.add(fileCategory); }
    if (custodyStatus != null && custodyStatus.isNotEmpty) { where.add('custody_status = ?'); args.add(custodyStatus); }
    if (disposalStatus != null && disposalStatus.isNotEmpty) { where.add('disposal_status = ?'); args.add(disposalStatus); }
    if (summonStatus != null && summonStatus.isNotEmpty) {
      where.add("COALESCE(NULLIF(TRIM(summon_status), ''), 'अनिर्दिष्ट') = ?");
      args.add(summonStatus);
    }
    if (year != null) { where.add('year = ?'); args.add(year); }
    if (query != null && query.trim().isNotEmpty) {
      final like = '%${query.trim()}%';
      where.add('(mukadma_no LIKE ? OR crime_no LIKE ? OR sections LIKE ? OR parties LIKE ? OR prosecution_officer LIKE ? OR remarks LIKE ? OR EXISTS (SELECT 1 FROM $tableAccused a WHERE a.case_id = $tableCases.id AND a.name LIKE ?) OR EXISTS (SELECT 1 FROM $tableWitnesses w WHERE w.case_id = $tableCases.id AND w.name LIKE ?))');
      args.addAll([like, like, like, like, like, like, like, like]);
    }

    final rows = await db.query(
      tableCases,
      where: where.isEmpty ? null : where.join(' AND '),
      whereArgs: args.isEmpty ? null : args,
      orderBy: 'next_date ${ascending ? 'ASC' : 'DESC'}, id DESC',
    );
    return rows.map(CaseModel.fromMap).toList();
  }

  Future<int> addPairviTask({
    required String title,
    required String priority,
    required String dueDate,
    String? reminderAtUtc,
  }) async {
    final cleanTitle = title.trim();
    if (cleanTitle.isEmpty || cleanTitle.length > 120) {
      throw ArgumentError('कार्य का नाम 1 से 120 अक्षरों के बीच होना चाहिए।');
    }
    if (!const {'high', 'normal', 'low'}.contains(priority)) {
      throw ArgumentError('कार्य की प्राथमिकता अमान्य है।');
    }
    if (!_isValidYmd(dueDate)) {
      throw ArgumentError('कार्य की नियत तारीख़ अमान्य है।');
    }
    if (reminderAtUtc != null &&
        (DateTime.tryParse(reminderAtUtc) == null ||
            !DateTime.parse(reminderAtUtc).isUtc)) {
      throw ArgumentError('रिमाइंडर का समय UTC प्रारूप में होना चाहिए।');
    }

    final db = await database;
    final now = DateTime.now().toUtc().toIso8601String();
    return db.transaction((txn) async {
      final id = await txn.insert(tablePairviTasks, {
        'title': cleanTitle,
        'priority': priority,
        'due_date': dueDate,
        'is_done': 0,
        'reminder_at_utc': reminderAtUtc,
        'created_at_utc': now,
        'updated_at_utc': now,
      });
      await AuditTrailService.append(
        txn,
        eventType: 'task.created',
        entityType: 'task',
        entityId: '$id',
        details: {'priority': priority, 'reminder_enabled': reminderAtUtc != null},
      );
      return id;
    });
  }

  Future<int> updatePairviTask({
    required int id,
    required String title,
    required String priority,
    required String dueDate,
    String? reminderAtUtc,
  }) async {
    final cleanTitle = title.trim();
    if (id <= 0 || cleanTitle.isEmpty || cleanTitle.length > 120) {
      throw ArgumentError('कार्य विवरण अमान्य है।');
    }
    if (!const {'high', 'normal', 'low'}.contains(priority)) {
      throw ArgumentError('कार्य की प्राथमिकता अमान्य है।');
    }
    if (!_isValidYmd(dueDate)) {
      throw ArgumentError('कार्य की नियत तारीख़ अमान्य है।');
    }
    if (reminderAtUtc != null &&
        (DateTime.tryParse(reminderAtUtc) == null ||
            !DateTime.parse(reminderAtUtc).isUtc)) {
      throw ArgumentError('रिमाइंडर का समय UTC प्रारूप में होना चाहिए।');
    }

    final db = await database;
    return db.transaction((txn) async {
      final changed = await txn.update(
        tablePairviTasks,
        {
          'title': cleanTitle,
          'priority': priority,
          'due_date': dueDate,
          'reminder_at_utc': reminderAtUtc,
          'updated_at_utc': DateTime.now().toUtc().toIso8601String(),
        },
        where: 'id = ?',
        whereArgs: [id],
      );
      if (changed > 0) {
        await AuditTrailService.append(
          txn,
          eventType: 'task.updated',
          entityType: 'task',
          entityId: '$id',
          details: {'priority': priority, 'reminder_enabled': reminderAtUtc != null},
        );
      }
      return changed;
    });
  }

  Future<int> setPairviTaskDone(int id, bool isDone) async {
    final db = await database;
    return db.transaction((txn) async {
      final changed = await txn.update(
        tablePairviTasks,
        {
          'is_done': isDone ? 1 : 0,
          'updated_at_utc': DateTime.now().toUtc().toIso8601String(),
        },
        where: 'id = ?',
        whereArgs: [id],
      );
      if (changed > 0) {
        await AuditTrailService.append(
          txn,
          eventType: isDone ? 'task.completed' : 'task.reopened',
          entityType: 'task',
          entityId: '$id',
        );
      }
      return changed;
    });
  }

  Future<int> deletePairviTask(int id) async {
    final db = await database;
    return db.transaction((txn) async {
      final deleted = await txn.delete(
        tablePairviTasks,
        where: 'id = ?',
        whereArgs: [id],
      );
      if (deleted > 0) {
        await AuditTrailService.append(
          txn,
          eventType: 'task.deleted',
          entityType: 'task',
          entityId: '$id',
        );
      }
      return deleted;
    });
  }

  Future<List<PairviTask>> getPairviTasks({
    int limit = 40,
    int offset = 0,
  }) async {
    final db = await database;
    final safeLimit = limit.clamp(1, 500).toInt();
    final safeOffset = offset < 0 ? 0 : offset;
    final rows = await db.query(
      tablePairviTasks,
      orderBy: "is_done ASC, CASE priority WHEN 'high' THEN 0 WHEN 'normal' THEN 1 ELSE 2 END, due_date ASC, id DESC",
      limit: safeLimit,
      offset: safeOffset,
    );
    return rows.map(PairviTask.fromMap).toList();
  }

  bool _isValidYmd(String value) {
    if (!RegExp(r'^\d{4}-\d{2}-\d{2}$').hasMatch(value)) return false;
    final parsed = DateTime.tryParse(value);
    return parsed != null && AppConstants.toYmd(parsed) == value;
  }

  Future<DashboardSummary> getDashboardSummary() async {
    final db = await database;
    final today = AppConstants.todayYmd();
    final weekEnd = AppConstants.addDaysYmd(7);

    // Keep all dashboard headline counts in one aggregate query so the
    // displayed totals use the same database snapshot and predicates.
    final aggregate = await db.rawQuery('''
      SELECT
        COUNT(*) AS total_count,
        SUM(CASE
          WHEN disposal_status = 'लंबित'
            AND date(next_date) = next_date
            AND next_date < ?
            AND COALESCE(NULLIF(TRIM(pairvi_done_date), ''), '') < next_date
          THEN 1 ELSE 0 END) AS overdue_count,
        SUM(CASE
          WHEN disposal_status NOT IN ('लंबित', 'सज़ा (Conviction)', 'दोषमुक्ति (Acquittal)', 'अन्य निस्तारण')
            OR disposal_status IS NULL OR TRIM(disposal_status) = ''
          THEN 1 ELSE 0 END) AS unknown_status_count,
        SUM(CASE
          WHEN next_date IS NULL OR TRIM(next_date) = ''
            OR date(next_date) IS NULL OR date(next_date) != next_date
          THEN 1 ELSE 0 END) AS unknown_date_count,
        SUM(CASE
          WHEN disposal_status = 'लंबित' AND date(next_date) = next_date AND next_date = ?
          THEN 1 ELSE 0 END) AS today_count,
        SUM(CASE
          WHEN disposal_status = 'लंबित' AND date(next_date) = next_date AND next_date > ? AND next_date <= ?
          THEN 1 ELSE 0 END) AS next7_count
      FROM $tableCases
      WHERE archived_at_utc IS NULL AND deleted_at_utc IS NULL
    ''', [today, today, today, weekEnd]);
    final counts = aggregate.single;

    final todayRows = await db.query(
      tableCases,
      where: "archived_at_utc IS NULL AND deleted_at_utc IS NULL AND date(next_date) = next_date AND next_date = ? AND disposal_status = 'लंबित'",
      whereArgs: [today],
      orderBy: 'court_name ASC, id DESC',
    );
    final upcomingRows = await db.query(
      tableCases,
      where: "archived_at_utc IS NULL AND deleted_at_utc IS NULL AND date(next_date) = next_date AND next_date > ? AND next_date <= ? AND disposal_status = 'लंबित'",
      whereArgs: [today, weekEnd],
      orderBy: 'next_date ASC, court_name ASC, id DESC',
    );

    int count(String key) => (counts[key] as num?)?.toInt() ?? 0;
    return DashboardSummary(
      totalCount: count('total_count'),
      todayCount: count('today_count'),
      next7DaysCount: count('next7_count'),
      overdueCount: count('overdue_count'),
      unknownStatusCount: count('unknown_status_count'),
      unknownDateCount: count('unknown_date_count'),
      todayCases: todayRows.map(CaseModel.fromMap).toList(),
      upcomingCases: upcomingRows.map(CaseModel.fromMap).toList(),
    );
  }

  Future<List<StatItem>> getGroupedCounts(String column) async {
    const allowed = {
      'court_name', 'year', 'case_stage', 'file_category',
      'disposal_status', 'custody_status', 'summon_status',
      'prosecution_officer', 'suchna_tag',
    };
    if (!allowed.contains(column)) return [];
    try {
      final db = await database;
      final labelExpr = column == 'year'
          ? 'CAST(year AS TEXT)'
          : "COALESCE(NULLIF(TRIM($column), ''), 'अनिर्दिष्ट')";
      final orderBy = column == 'year' ? 'year DESC' : 'total DESC';
      final rows = await db.rawQuery(
        'SELECT $labelExpr AS label, COUNT(*) AS total FROM $tableCases WHERE archived_at_utc IS NULL AND deleted_at_utc IS NULL GROUP BY $labelExpr ORDER BY $orderBy',
      );
      return rows
          .map((r) => StatItem(label: '${r['label'] ?? 'अनिर्दिष्ट'}', count: (r['total'] as int?) ?? 0))
          .toList();
    } catch (_) {
      return [];
    }
  }

  Future<List<int>> getDistinctYears() async {
    final db = await database;
    final rows = await db.rawQuery('SELECT DISTINCT year FROM $tableCases WHERE archived_at_utc IS NULL AND deleted_at_utc IS NULL ORDER BY year DESC');
    return rows.map((r) => (r['year'] as int?) ?? 0).where((y) => y > 0).toList();
  }

  Future<void> insertSampleCases() async {
    final today = AppConstants.todayYmd();
    final samples = [
      CaseModel(
        mukadmaNo: '142/2025', crimeNo: '218/2024', year: 2024,
        sections: '103(1), 3(5) BNS', parties: 'राज्य बनाम राजेश कुमार आदि',
        courtName: 'ASJ', caseStage: 'साक्ष्य', nextDate: today,
        prosecutionOfficer: 'श्री अनिल मिश्रा (DGC)', fileCategory: 'Operation Conviction',
        custodyStatus: 'जेल में', remarks: 'गवाह PW-2 को समन तामील कराया गया।',
      ),
      CaseModel(
        mukadmaNo: '89/2025', crimeNo: '104/2025', year: 2025,
        sections: '65(1) BNS व 5/6 POCSO Act', parties: 'राज्य बनाम सोनू उर्फ़ दीपक',
        courtName: 'POCSO', caseStage: 'बहस', nextDate: today,
        prosecutionOfficer: 'श्रीमती कविता शर्मा (ADGC)', fileCategory: 'Operation Conviction',
        custodyStatus: 'जेल में', remarks: 'अंतिम बहस हेतु नियत।',
      ),
      CaseModel(
        mukadmaNo: '225/2024', crimeNo: '176/2024', year: 2024,
        sections: '376, 506 IPC', parties: 'राज्य बनाम अजय पाल',
        courtName: 'FTC', caseStage: 'निर्णय', nextDate: AppConstants.addDaysYmd(5),
        prosecutionOfficer: 'श्री प्रदीप दुबे (ADGC)', fileCategory: 'Operation Conviction',
        custodyStatus: 'जेल में', disposalStatus: 'सज़ा (Conviction)',
        disposalNote: '10 वर्ष कठोर कारावास व ₹50,000 अर्थदंड',
        remarks: 'दोषसिद्ध।',
      ),
    ];
    for (final s in samples) {
      await insertCase(s);
    }
  }
}
