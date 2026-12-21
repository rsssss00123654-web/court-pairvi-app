import '../services/case_parser_learning.dart';
import 'dart:convert';
import 'dart:io';
import 'package:path/path.dart';
import 'package:path_provider/path_provider.dart';
import 'package:sqflite_sqlcipher/sqflite.dart';
import '../utils/secure_settings.dart';
import '../models/case_model.dart';
import '../services/case_spreadsheet_import.dart';
import '../services/case_import_merge.dart';
import '../services/case_import_draft.dart';
import '../models/ocr_source_audit.dart';
import '../models/case_register_tools.dart';
import '../models/witness_edit_plan.dart';
import '../models/witness_event.dart';
import '../models/witness_overview.dart';
import '../models/pending_summons_row.dart';
import '../models/case_checklist_item.dart';
import '../models/case_draft.dart';
import '../models/pairvi_task.dart';
import '../utils/constants.dart';
import '../utils/dak_search.dart';
import '../utils/case_identity.dart';
import '../utils/attachment_storage.dart';
import '../services/document_vault_storage.dart';
import '../services/attachment_vault_service.dart';
import '../services/audit_trail_service.dart';
import 'dak_repository.dart';
import 'gd_repository.dart';
import 'dak_intake_repository.dart';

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
  static const int _dbVersion = 21;
  static int get schemaVersion => _dbVersion;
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

  // Full backups contain the authenticated, append-only audit chain. Retain
  // audited record IDs after restore even when their rows were deleted, so a
  // new record cannot inherit another record's history. This whitelist maps
  // only events with a known canonical entity ID to their owning table.
  // Parent-owned checklist/group events must never advance child-table IDs;
  // attachment staging events use vault UUIDs and are deliberately excluded.
  static const restoreAuditedRecordIdWatermarksSql = '''
    WITH audit_ids AS (
      SELECT CASE
          WHEN entity_type IN ('case','witness_group','accused_group') THEN 'cases'
          WHEN entity_type = 'witness' THEN 'witnesses'
          WHEN entity_type = 'attachment' THEN 'case_attachments'
          WHEN entity_type = 'task' THEN 'pairvi_tasks'
          WHEN entity_type = 'hearing' THEN 'hearing_history'
          WHEN entity_type = 'case_draft' THEN 'case_drafts'
          WHEN entity_type = 'dak' THEN 'dak_records'
          WHEN entity_type = 'gd_report' THEN 'gd_reports'
        END AS table_name, CAST(entity_id AS INTEGER) AS value
      FROM audit_events
      WHERE CAST(entity_id AS INTEGER) > 0
        AND entity_id = CAST(CAST(entity_id AS INTEGER) AS TEXT)
        AND (
          (entity_type = 'case' AND event_type IN (
            'case.created','case.updated','case.imported','case.ocr_confirmed',
            'case.transferred','case.reopened','case.archived','case.unarchived',
            'case.deleted','case.restored','case.purged',
            'case.related_linked','case.related_unlinked',
            'case_checklist.initialized','case_checklist.item_added',
            'case_checklist.item_updated','case_checklist.item_deleted'))
          OR (entity_type = 'witness_group' AND event_type = 'witnesses.replaced')
          OR (entity_type = 'accused_group' AND event_type = 'accused.replaced')
          OR (entity_type = 'witness' AND event_type IN (
            'witness.created','witness.updated','witness.archived',
            'witness.restored','witness.purged',
            'witness.observation_recorded','witness.reminder_updated'))
          OR (entity_type = 'attachment' AND event_type IN (
            'attachment.created','attachment.renamed','attachment.deleted'))
          OR (entity_type = 'task' AND event_type IN (
            'task.created','task.updated','task.completed','task.reopened','task.deleted'))
          OR (entity_type = 'hearing' AND event_type = 'hearing.created')
          OR (entity_type = 'case_draft' AND event_type IN (
            'case_draft.created','case_draft.updated','case_draft.deleted','case_draft.activated'))
          OR (entity_type = 'dak' AND event_type IN (
            'dak.created','dak.updated','dak.deleted','dak.case_unlinked',
            'dak.attachment_renamed','dak.attachment_deleted'))
          OR (entity_type = 'gd_report' AND event_type IN (
            'gd.draft_created','gd.draft_updated','gd.draft_deleted',
            'gd.entered','gd.voided','gd.source_unlinked'))
        )
    ), known_ids AS (
      SELECT 'cases' AS table_name, COALESCE(MAX(id), 0) AS value FROM cases
      UNION ALL SELECT 'witnesses', COALESCE(MAX(id), 0) FROM witnesses
      UNION ALL SELECT 'case_attachments', COALESCE(MAX(id), 0) FROM case_attachments
      UNION ALL SELECT 'pairvi_tasks', COALESCE(MAX(id), 0) FROM pairvi_tasks
      UNION ALL SELECT 'hearing_history', COALESCE(MAX(id), 0) FROM hearing_history
      UNION ALL SELECT 'case_drafts', COALESCE(MAX(id), 0) FROM case_drafts
      UNION ALL SELECT 'dak_records', COALESCE(MAX(id), 0) FROM dak_records
      UNION ALL SELECT 'gd_reports', COALESCE(MAX(id), 0) FROM gd_reports
      UNION ALL SELECT name, seq FROM sqlite_sequence WHERE name IN (
        'cases','witnesses','case_attachments','pairvi_tasks',
        'hearing_history','case_drafts','dak_records','gd_reports')
      UNION ALL SELECT table_name, value FROM audit_ids
    )
    SELECT table_name, MAX(value) AS watermark FROM known_ids GROUP BY table_name
  ''';

  /// Run inside restore, after authenticated audit rows have been inserted.
  /// Current rows/existing sequences remain floors when old backups have no
  /// corresponding audit IDs; unaudited deleted IDs are never guessed.
  static Future<void> restoreAuditedRecordIdWatermarks(DatabaseExecutor txn) async {
    final rows = await txn.rawQuery(restoreAuditedRecordIdWatermarksSql);
    for (final row in rows) {
      final table = row['table_name'] as String;
      final watermark = row['watermark'] as int;
      if (watermark <= 0) continue;
      final changed = await txn.update(
        'sqlite_sequence',
        {'seq': watermark},
        where: 'name = ?',
        whereArgs: [table],
      );
      if (changed == 0) {
        await txn.insert('sqlite_sequence', {'name': table, 'seq': watermark});
      }
    }
  }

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
    final caseOperatorDetails = '{"case_id":$caseId,"operator_label":%';
    return db.query(
      AuditTrailService.tableName,
      where: "(entity_type = 'case' AND entity_id = ? "
          "AND event_type IN ('case.created', 'case.updated', 'case.imported', 'case.ocr_confirmed', "
          "'case_checklist.initialized', 'case_checklist.item_added', "
          "'case_checklist.item_updated', 'case_checklist.item_deleted', 'case.transferred', 'case.reopened', 'case.archived', 'case.unarchived', 'case.deleted', 'case.restored', 'case.purged', 'case.related_linked', 'case.related_unlinked')) "
          "OR (entity_type = 'accused_group' AND entity_id = ? "
          "AND event_type = 'accused.replaced') "
          "OR (entity_type = 'witness_group' AND entity_id = ? "
          "AND event_type = 'witnesses.replaced') "
          "OR (entity_type = 'witness' AND entity_id IN ("
          "SELECT CAST(id AS TEXT) FROM $tableWitnesses WHERE case_id = ?) "
          "AND event_type IN ('witness.created', 'witness.updated', 'witness.archived', "
          "'witness.restored', 'witness.observation_recorded', 'witness.reminder_updated')) "
          "OR (entity_type = 'witness' AND entity_id IN ("
          "SELECT entity_id FROM audit_events WHERE (details_json = ? OR details_json LIKE ?) "
          "AND event_type = 'witness.purged') "
          "AND event_type IN ('witness.created', 'witness.updated', 'witness.archived', "
          "'witness.restored', 'witness.purged', 'witness.observation_recorded', "
          "'witness.reminder_updated')) "
          "OR ((details_json = ? OR details_json LIKE ?) AND event_type = 'attachment.created')",
      whereArgs: [caseIdText, caseIdText, caseIdText, caseIdText, caseDetails, caseOperatorDetails, caseDetails, caseOperatorDetails],
      orderBy: 'id DESC',
      limit: safeLimit,
    );
  }

  /// Matches person imports from this case's authenticated audit events.
  Future<Set<String>> findOcrPersonDocuments(
    int caseId, Set<String> documents,
  ) async {
    if (documents.isEmpty) return {};
    final db = await database;
    final matches = documents.map((_) => 'instr(details_json, ?) > 0').join(' OR ');
    final rows = await db.query(
      AuditTrailService.tableName,
      columns: ['details_json'],
      where: "entity_type = 'case' AND entity_id = ? "
          "AND event_type = 'case.ocr_confirmed' AND ($matches)",
      whereArgs: ['$caseId', for (final document in documents) jsonEncode(document)],
    );
    final found = <String>{};
    for (final row in rows) {
      final payload = jsonDecode(row['details_json'] as String);
      if (payload is! Map || payload['fields'] is! List) continue;
      for (final field in (payload['fields'] as List).whereType<Map>()) {
        if (field['field'] != 'witness' && field['field'] != 'accused') continue;
        final document = field['document'];
        if (document is String && documents.contains(document)) found.add(document);
      }
    }
    return found;
  }

  Future<Database> _openEncrypted(String path, String password, {bool migration = false}) => openDatabase(
    path,
    password: password,
    version: _dbVersion,
    onCreate: _onCreate,
    onUpgrade: _onUpgrade,
    onConfigure: (db) async {
      await db.rawQuery('PRAGMA journal_mode=DELETE');
    },
    // Enable constraints after legacy migrations, outside their transaction.
    // Existing orphan rows are retained for explicit repair, never deleted.
    onOpen: (db) async {
      if (!migration) await db.execute('PRAGMA foreign_keys=ON');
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
      staging = await _openEncrypted(stagingPath, password, migration:true);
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
        exam_status TEXT DEFAULT 'अपरीक्षित',
        archived_at_utc TEXT,
        event_history_json TEXT NOT NULL DEFAULT '[]',
        testimony_date TEXT NOT NULL DEFAULT '',
        reminder_offsets TEXT NOT NULL DEFAULT '',
        relationship TEXT NOT NULL DEFAULT '',
        relative_name TEXT NOT NULL DEFAULT '',
        residence TEXT NOT NULL DEFAULT '',
        person_police_station TEXT NOT NULL DEFAULT '',
        person_district TEXT NOT NULL DEFAULT ''
      )
    ''');

    await db.execute('''
      CREATE TABLE $tableAccused (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        case_id INTEGER NOT NULL,
        name TEXT NOT NULL,
        custody_status TEXT DEFAULT 'ज़मानत पर',
        relationship TEXT NOT NULL DEFAULT '',
        relative_name TEXT NOT NULL DEFAULT '',
        residence TEXT NOT NULL DEFAULT '',
        person_police_station TEXT NOT NULL DEFAULT '',
        person_district TEXT NOT NULL DEFAULT ''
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
    await DakRepository.createSchema(db);
    await GdRepository.createSchema(db);
    await DakIntakeRepository.createSchema(db);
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
        exam_status TEXT DEFAULT 'अपरीक्षित',
        archived_at_utc TEXT,
        event_history_json TEXT NOT NULL DEFAULT '[]',
        testimony_date TEXT NOT NULL DEFAULT '',
        reminder_offsets TEXT NOT NULL DEFAULT '',
        relationship TEXT NOT NULL DEFAULT '',
        relative_name TEXT NOT NULL DEFAULT '',
        residence TEXT NOT NULL DEFAULT '',
        person_police_station TEXT NOT NULL DEFAULT '',
        person_district TEXT NOT NULL DEFAULT ''
      )
    ''');
    await db.execute('''
      CREATE TABLE IF NOT EXISTS $tableAccused (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        case_id INTEGER NOT NULL,
        name TEXT NOT NULL DEFAULT '',
        custody_status TEXT DEFAULT 'ज़मानत पर',
        relationship TEXT NOT NULL DEFAULT '',
        relative_name TEXT NOT NULL DEFAULT '',
        residence TEXT NOT NULL DEFAULT '',
        person_police_station TEXT NOT NULL DEFAULT '',
        person_district TEXT NOT NULL DEFAULT ''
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
    await DakRepository.createSchema(db);
    await _ensureColumn(db, DakRepository.tableRecords, 'information_text',
      DakRepository.informationColumnDefinition);
    await _ensureColumn(db, DakRepository.tableRecords, 'source_text',
      DakRepository.sourceTextColumnDefinition);
    await GdRepository.createSchema(db);
    await DakIntakeRepository.createSchema(db);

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
    await _ensureColumn(db, tableWitnesses, 'archived_at_utc', 'TEXT');
    await _ensureColumn(db, tableWitnesses, 'event_history_json', "TEXT NOT NULL DEFAULT '[]'");
    await _ensureColumn(db, tableWitnesses, 'testimony_date', "TEXT NOT NULL DEFAULT ''");
    await _ensureColumn(db, tableWitnesses, 'reminder_offsets', "TEXT NOT NULL DEFAULT ''");
    for (final table in [tableWitnesses, tableAccused]) {
      for (final column in const ['relationship', 'relative_name', 'residence', 'person_police_station', 'person_district']) {
        await _ensureColumn(db, table, column, "TEXT NOT NULL DEFAULT ''");
      }
    }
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
      predicates.add("${DakSearch.sqlNormalize('cnr_no')} = ?");
      args.add(cnr);
    }
    if (candidate['year'] != null && thana.isNotEmpty && crimeNo.isNotEmpty) {
      // The Dart comparison handles zero-padded and legacy combined FIRs.
      // Do not exclude those rows in the SQL prefilter.
      predicates.add("(year = ? AND ${DakSearch.sqlNormalize('thana')} = ?)");
      args.addAll([candidate['year'], thana]);
    }
    if (predicates.isEmpty) return const <CaseModel>[];

    final rows = await db.query(
      tableCases,
      columns: ['id', 'cnr_no', 'year', 'court_name', 'mukadma_no', 'thana', 'crime_no', 'remarks'],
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

  /// Resolve the exact parent of a witness, never by name or case number.
  Future<CaseModel?> getCaseById(int caseId) async {
    if (caseId <= 0) return null;
    final db = await database;
    final rows = await db.query(tableCases,
      where: 'id = ? AND deleted_at_utc IS NULL',
      whereArgs: [caseId], limit: 1);
    return rows.isEmpty ? null : CaseModel.fromMap(rows.single);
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
      if (currentCourt.trim().isNotEmpty && currentCourt.trim() != item.courtName.trim()) {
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
    CaseModel? expectedCase,
    required List<AccusedItem> accused,
    required List<WitnessItem> witnesses,
    Set<int>? expectedWitnessIds,
    required List<AttachmentItem> attachments,
    int? sourceDraftId,
    List<OcrFieldAudit> ocrAudit = const [],
    Map<String,Object> recognizedSources = const {},
    String? ocrCorrectionReason,
  }) async {
    final reason = ocrCorrectionReason?.trim();
    if (ocrAudit.any((entry) => entry.corrected) &&
        (reason == null || reason.isEmpty || reason.length > 500)) {
      throw ArgumentError('OCR सुधार का कारण 1 से 500 अक्षरों के बीच होना चाहिए।');
    }
    for (final attachment in attachments.where((item) => item.storageKind == 'vault')) {
      if (attachment.vaultId == null ||
          !await AttachmentVaultService.instance.isAvailableVaultFile(attachment.filePath)) {
        throw StateError('एक encrypted attachment सत्यापित नहीं हुआ; केस सुरक्षित नहीं किया गया।');
      }
    }
    final db = await database;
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
      Map<String, Object?> previousCase = const {};
      if (item.id != null) {
        final currentRows = await txn.query(
          tableCases,

          where: 'id = ?',
          whereArgs: [item.id],
          limit: 1,
        );
        if (currentRows.isEmpty) throw StateError('मुकदमा रिकॉर्ड नहीं मिला; बदलाव सुरक्षित नहीं हुए।');
        final current = currentRows.first;
        if (expectedCase != null &&
            !CaseRegisterTools.matchesBulkDeleteSnapshot(expectedCase, CaseModel.fromMap(current))) {
          throw StateError('मुकदमे में दूसरे बदलाव हो चुके हैं। फॉर्म दोबारा खोलें।');
        }
        previousCase = current;
        if (current['deleted_at_utc'] != null || current['archived_at_utc'] != null) {
          throw StateError('आर्काइव या रीसायकल बिन के मुकदमे में सीधे बदलाव नहीं किया जा सकता।');
        }
        final currentCourt = (current['court_name'] ?? '').toString();
        final currentDisposal = (current['disposal_status'] ?? '').toString();
        final currentDisposalNote = (current['disposal_note'] ?? '').toString();
        if (currentCourt.trim().isNotEmpty && currentCourt.trim() != item.courtName.trim()) {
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
      await _saveWitnessEdits(txn, caseId, witnesses,
          expectedIds: expectedWitnessIds);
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
          if (recognizedSources.isNotEmpty) 'recognized_sources': recognizedSources,
          'accused_count': accused.length,
          'witness_count': witnesses.length,
          'attachment_count': attachments.length,
        },
      );
      if (ocrAudit.isNotEmpty) {
        await AuditTrailService.append(
          txn,
          eventType: 'case.ocr_confirmed',
          entityType: 'case',
          entityId: '$caseId',
          details: {
            'fields': [
              for (final entry in ocrAudit)
                entry.toAudit(
                  correctionReason: reason,
                  previousValue: previousCase[OcrFieldAudit.caseColumns[entry.field]]?.toString(),
                ),
            ],
          },
        );
      }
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

  bool _isValidVaultId(String value) {
    if (value.length != 32) return false;
    for (final unit in value.codeUnits) {
      final isDigit = unit >= 48 && unit <= 57;
      final isLowerHex = unit >= 97 && unit <= 102;
      if (!isDigit && !isLowerHex) return false;
    }
    return true;
  }

  /// Retryable delete journal. Any malformed/unsafe item stops recovery.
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
      final liveDraftSources = await db.query(DakIntakeRepository.tableSources,
        columns: ['id'], where: 'file_path = ?', whereArgs: [path], limit: 1);
      if (liveDraftSources.isNotEmpty) {
        throw StateError('यह दस्तावेज़ अभी डाक ड्राफ्ट से जुड़ा है; फ़ाइल सुरक्षित रखी गई।');
      }
      final file = File(path);
      if (await file.exists()) {
        if (kind == 'vault') {
          await vault.deleteEncryptedFile(path);
        } else if (kind == 'legacy') {
          final removed = await AttachmentStorage.deleteManagedFile(
            documentsDirectoryPath: documents.path,
            filePath: path,
          );
          if (!removed && await file.exists()) {
            throw StateError('Legacy attachment path is outside managed private storage.');
          }
        } else {
          throw StateError('Unknown attachment deletion storage type.');
        }
      } else if (kind != 'vault' && kind != 'legacy') {
        throw StateError('Unknown attachment deletion storage type.');
      }
      final removed = await db.delete(
        tableAttachmentFileJournal,
        where: 'id = ?',
        whereArgs: [operationId],
      );
      if (removed != 1) throw StateError('Pending attachment deletion journal commit failed.');
    }
  }

  /// Write-ahead attachment staging: commit the intent before encrypted I/O.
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

    // Keep the pending row on any I/O or verification failure. Recovery can
    // then distinguish no write from a staged or already-promoted ciphertext.
    final stored = await vault.storeFile(sourcePath, vaultId: vaultId);
    if (stored.id != vaultId || stored.filePath != filePath ||
        !await vault.isAvailableVaultFile(filePath)) {
      throw StateError('एन्क्रिप्टेड अटैचमेंट सत्यापित नहीं हुआ; डेटा सुरक्षित रखा गया है।');
    }
    final changed = await db.update(
      tableAttachmentWriteJournal,
      {'status': 'ready'},
      where: 'vault_id = ? AND status = ?',
      whereArgs: [vaultId, 'pending'],
    );
    if (changed != 1) {
      throw StateError('अटैचमेंट recovery journal की स्थिति नहीं बदली।');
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

  /// Backup restore uses the same durable intent before encrypting each file.
  Future<AttachmentItem> stageVaultBytes({
    required List<int> bytes,
    required String fileName,
    required String fileType,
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
      await txn.insert(tableAttachmentWriteJournal, {
        'vault_id': vaultId,
        'case_id': null,
        'file_name': cleanName,
        'file_type': fileType,
        'staging_path': stagingPath,
        'file_path': filePath,
        'status': 'pending',
        'created_at_utc': DateTime.now().toUtc().toIso8601String(),
      }, conflictAlgorithm: ConflictAlgorithm.abort);
    });

    final safeExtension = extension(cleanName)
        .replaceAll(RegExp(r'[^A-Za-z0-9.]'), '');
    final stored = await vault.storeBytes(
      bytes,
      fileExtension: safeExtension,
      vaultId: vaultId,
    );
    if (stored.id != vaultId || stored.filePath != filePath ||
        !await vault.isAvailableVaultFile(filePath)) {
      throw StateError('बैकअप अटैचमेंट सत्यापित नहीं हुआ; डेटा सुरक्षित रखा गया है।');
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
      caseId: 0,
      fileName: cleanName,
      filePath: filePath,
      fileType: fileType,
      storageKind: 'vault',
      vaultId: vaultId,
    );
  }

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

  Future<void> renameStagedVaultAttachment(
    String vaultId,
    String fileName,
  ) async {
    if (!_isValidVaultId(vaultId)) {
      throw ArgumentError('अटैचमेंट पहचान अमान्य है।');
    }
    final cleanName = fileName.trim();
    if (cleanName.isEmpty || cleanName.length > 255 ||
        cleanName.contains('/') || cleanName.contains(r'\')) {
      throw ArgumentError('अटैचमेंट का फ़ाइल नाम अमान्य है।');
    }
    final db = await database;
    await db.transaction((txn) async {
      final changed = await txn.update(
        tableAttachmentWriteJournal,
        {'file_name': cleanName},
        where: 'vault_id = ? AND status = ?',
        whereArgs: [vaultId, 'ready'],
      );
      if (changed != 1) {
        throw StateError('अटैचमेंट rename journal अपडेट नहीं हुआ।');
      }
      await AuditTrailService.append(
        txn,
        eventType: 'attachment.staged_renamed',
        entityType: 'attachment',
        entityId: vaultId,
        details: const {'source': 'user_action'},
      );
    });
  }

  Future<void> discardPendingVaultAttachment(String vaultId) async {
    if (!_isValidVaultId(vaultId)) {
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

  /// Consumes the staging intent in the same transaction as attachment metadata.
  Future<void> commitStagedAttachmentJournal(
    DatabaseExecutor txn, {
    required String vaultId,
    required String filePath,
    required String fileName,
    required String fileType,
    required int caseId,
  }) async {
    if (!_isValidVaultId(vaultId)) {
      throw StateError('अटैचमेंट का recovery ID अमान्य है।');
    }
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
        (row['case_id'] != null && row['case_id'] != caseId)) {
      throw StateError('अटैचमेंट metadata और recovery journal मेल नहीं खाते।');
    }
    final removed = await txn.delete(
      tableAttachmentWriteJournal,
      where: 'vault_id = ? AND status = ?',
      whereArgs: [vaultId, 'ready'],
    );
    if (removed != 1) throw StateError('अटैचमेंट recovery journal commit नहीं हुआ।');
  }

  Future<void> _consumePendingVaultAttachment(
    DatabaseExecutor txn,
    AttachmentItem item,
    int caseId,
  ) async {
    if (item.storageKind != 'vault') return;
    final vaultId = item.vaultId;
    if (vaultId == null || !_isValidVaultId(vaultId)) {
      throw StateError('अटैचमेंट का सुरक्षित recovery journal नहीं मिला।');
    }
    await commitStagedAttachmentJournal(
      txn,
      vaultId: vaultId,
      filePath: item.filePath,
      fileName: item.fileName,
      fileType: item.fileType,
      caseId: caseId,
    );
  }

  /// Reconciles the encrypted-file and SQLCipher metadata sides after a restart.
  /// All states are idempotent and any mismatch fails closed without deletion.
  Future<void> reconcilePendingAttachmentFileOperations() async {
    final db = await database;
    final vault = AttachmentVaultService.instance;
    final pending = await db.query(
      tableAttachmentWriteJournal,
      orderBy: 'created_at_utc ASC, vault_id ASC',
    );

    for (final operation in pending) {
      final vaultId = (operation['vault_id'] ?? '').toString();
      if (!_isValidVaultId(vaultId)) {
        throw StateError('एक attachment recovery record अमान्य है; रजिस्टर सुरक्षित रूप से लॉक रखा गया।');
      }
      final expectedStage = await vault.stagingPathFor(vaultId);
      final expectedFile = await vault.finalPathFor(vaultId);
      if (operation['staging_path'] != expectedStage ||
          operation['file_path'] != expectedFile) {
        throw StateError('एक attachment recovery path सत्यापित नहीं हुआ; कोई फ़ाइल नहीं हटाई गई।');
      }

      final status = (operation['status'] ?? '').toString();
      final draftLinks = await db.query(DakIntakeRepository.tableSources,
        where: 'vault_id = ?', whereArgs: [vaultId]);
      if (draftLinks.isNotEmpty) {
        final caseLinks = await db.query(tableAttachments, columns: ['id'],
          where: 'vault_id = ?', whereArgs: [vaultId]);
        final savedDakLinks = await db.query(DakRepository.tableAttachments, columns: ['id'],
          where: 'vault_id = ?', whereArgs: [vaultId]);
        if (draftLinks.length != 1 || caseLinks.isNotEmpty || savedDakLinks.isNotEmpty ||
            status == 'discard_pending' || operation['case_id'] != null ||
            draftLinks.single['file_path'] != expectedFile ||
            draftLinks.single['file_name'] != operation['file_name'] ||
            draftLinks.single['file_type'] != operation['file_type'] ||
            !await vault.isAvailableVaultFile(expectedFile)) {
          throw StateError('डाक ड्राफ्ट स्रोत सत्यापित नहीं हुआ; दस्तावेज़ सुरक्षित रखा गया।');
        }
        await db.delete(tableAttachmentWriteJournal, where:'vault_id = ?',whereArgs:[vaultId]);
        continue;
      }
      final dakLinks = await db.query(DakRepository.tableAttachments,
        where: 'vault_id = ?', whereArgs: [vaultId]);
      if (dakLinks.isNotEmpty) {
        // A normal DAK commit consumes its journal atomically. If an old or
        // interrupted process left one, never discard a live document.
        final caseLinks = await db.query(tableAttachments, columns: ['id'],
          where: 'vault_id = ?', whereArgs: [vaultId]);
        if (dakLinks.length != 1 || caseLinks.isNotEmpty || status == 'discard_pending' ||
            operation['case_id'] != null ||
            dakLinks.single['file_path'] != expectedFile ||
            dakLinks.single['file_name'] != operation['file_name'] ||
            dakLinks.single['file_type'] != operation['file_type'] ||
            !await vault.isAvailableVaultFile(expectedFile)) {
          throw StateError('डाक अटैचमेंट recovery metadata मेल नहीं खाता; डेटा सुरक्षित रखा गया।');
        }
        await db.delete(tableAttachmentWriteJournal,
          where: 'vault_id = ?', whereArgs: [vaultId]);
        continue;
      }
      if (status == 'discard_pending') {
        await vault.deleteVaultArtifacts(vaultId);
        final removed = await db.delete(
          tableAttachmentWriteJournal,
          where: 'vault_id = ? AND status = ?',
          whereArgs: [vaultId, 'discard_pending'],
        );
        if (removed != 1) throw StateError('लंबित अटैचमेंट हटाने का journal पूरा नहीं हुआ।');
        continue;
      }
      if (status != 'pending' && status != 'ready') {
        throw StateError('एक attachment recovery स्थिति अमान्य है; कोई फ़ाइल नहीं बदली गई।');
      }

      final linkedRows = await db.query(
        tableAttachments,
        where: 'vault_id = ? AND storage_kind = ?',
        whereArgs: [vaultId, 'vault'],
      );
      if (linkedRows.length > 1) {
        throw StateError('एक vault attachment के duplicate records मिले; recovery रोक दी गई।');
      }
      if (linkedRows.isNotEmpty) {
        final row = linkedRows.single;
        if (row['file_path'] != expectedFile ||
            row['file_name'] != operation['file_name'] ||
            row['file_type'] != operation['file_type'] ||
            row['case_id'] != operation['case_id'] ||
            !await vault.isAvailableVaultFile(expectedFile)) {
          throw StateError('Attachment metadata journal से मेल नहीं खाता; recovery रोक दी गई।');
        }
        final removed = await db.delete(
          tableAttachmentWriteJournal,
          where: 'vault_id = ?',
          whereArgs: [vaultId],
        );
        if (removed != 1) throw StateError('Attachment journal पूरा नहीं हुआ।');
        continue;
      }

      if (status == 'pending') {
        final promoted = await vault.promoteStagedFile(vaultId);
        if (!promoted) {
          // No staged or final bytes exist; no attachment row was committed.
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
        if (status == 'pending') {
          final changed = await db.update(
            tableAttachmentWriteJournal,
            {'status': 'ready'},
            where: 'vault_id = ? AND status = ?',
            whereArgs: [vaultId, 'pending'],
          );
          if (changed != 1) throw StateError('Unassigned attachment journal update failed.');
        }
        continue;
      }

      final ownerCaseRows = await db.query(
        tableCases,
        columns: ['archived_at_utc', 'deleted_at_utc'],
        where: 'id = ?',
        whereArgs: [caseId],
        limit: 1,
      );
      final caseUnavailable = ownerCaseRows.isEmpty ||
          ownerCaseRows.single['archived_at_utc'] != null ||
          ownerCaseRows.single['deleted_at_utc'] != null;
      if (caseUnavailable) {
        await db.transaction((txn) async {
          final changed = await txn.update(
            tableAttachmentWriteJournal,
            {'case_id': null, 'status': 'ready'},
            where: 'vault_id = ? AND case_id = ?',
            whereArgs: [vaultId, caseId],
          );
          if (changed != 1) throw StateError('Orphan attachment journal update failed.');
          await AuditTrailService.append(
            txn,
            eventType: 'attachment.recovery_unassigned',
            entityType: 'attachment',
            entityId: vaultId,
            details: const {'reason': 'target_case_unavailable'},
          );
        });
        continue;
      }

      await db.transaction((txn) async {
        await _ensureCaseActive(txn, caseId);
        final linked = await txn.query(
          tableAttachments,
          columns: ['id', 'case_id', 'file_path'],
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
            entityId: id.toString(),
            details: {'case_id': caseId, 'recovered': true},
          );
        } else if (linked.single['case_id'] != caseId ||
            linked.single['file_path'] != expectedFile) {
          throw StateError('Recovered attachment किसी दूसरे record से जुड़ा है।');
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
      // Intake records are editable JSON snapshots, so SQLite cannot detach
      // their case link. Keep drafts/backups valid when a case is purged.
      final intakeDrafts = await txn.query(DakIntakeRepository.tableDrafts,
        columns: ['id', 'record_json', 'saved_dak_id']);
      for (final draft in intakeDrafts) {
        final data = Map<String, dynamic>.from(jsonDecode(draft['record_json'] as String) as Map);
        if (data['case_id'] != id) continue;
        data['case_id'] = null;
        await txn.update(DakIntakeRepository.tableDrafts, {
          'record_json': jsonEncode(data),
          if (draft['saved_dak_id'] == null) 'reviewed': 0,
          'updated_at_utc': DateTime.now().toUtc().toIso8601String(),
        }, where: 'id = ?', whereArgs: [draft['id']]);
      }
      final linkedDak = await txn.query(DakRepository.tableRecords,
        columns: ['id'], where: 'case_id = ?', whereArgs: [id]);
      await txn.update(DakRepository.tableRecords,
        {'case_id': null, 'updated_at_utc': DateTime.now().toUtc().toIso8601String()},
        where: 'case_id = ?', whereArgs: [id]);
      for (final dak in linkedDak) {
        await AuditTrailService.append(txn, eventType: 'dak.case_unlinked',
          entityType: 'dak', entityId: '${dak['id']}',
          details: const {'reason': 'case_purged'});
      }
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
      final unresolvedWrites = await txn.query(tableAttachmentWriteJournal, columns: ['vault_id']);
      if (unresolvedWrites.isNotEmpty) {
        throw StateError('Pending attachment recovery must finish before exporting a backup.');
      }
      if ((await txn.query(DakIntakeRepository.tableBatches, limit: 1)).isNotEmpty ||
          (await txn.query(DakRepository.tableRecords, limit: 1)).isNotEmpty ||
          (await txn.query(GdRepository.tableReports, limit: 1)).isNotEmpty) {
        throw StateError('डाक सहित डेटा के लिए पूर्ण सुरक्षित बैकअप बनाएँ।');
      }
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
    final rows = [
      ...await db.query(tableAttachments, columns: ['file_path']),
      ...await db.query(DakRepository.tableAttachments, columns: ['file_path']),
      ...await db.query(DakIntakeRepository.tableSources, columns: ['file_path']),
    ];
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
      if ((await txn.query(DakIntakeRepository.tableBatches, limit: 1)).isNotEmpty ||
          (await txn.query(DakRepository.tableRecords, limit: 1)).isNotEmpty ||
          (await txn.query(DakRepository.tableAttachments, limit: 1)).isNotEmpty ||
          (await txn.query(GdRepository.tableReports, limit: 1)).isNotEmpty ||
          (await txn.query(GdRepository.tableItems, limit: 1)).isNotEmpty) {
        throw StateError('डाक वाले रजिस्टर में पुराना overwrite restore उपलब्ध नहीं है; पूर्ण सुरक्षित बैकअप इस्तेमाल करें।');
      }
      if (data.keys.any((key) => key.startsWith('dak_intake_')) ||
          data['dak_records'] != null || data['dak_attachments'] != null ||
          data['gd_reports'] != null || data['gd_report_items'] != null) {
        throw const FormatException('डाक डेटा के लिए पूर्ण सुरक्षित बैकअप restore इस्तेमाल करें।');
      }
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

  // Spreadsheet imports contain case rows only; never delete related records.
  Future<int> importCases(List<CaseModel> items, {
    bool skipDuplicates = false,
    String source = 'csv',
  }) async {
    if (!const {'csv', 'xls', 'xlsx', 'xl'}.contains(source)) {
      throw ArgumentError('Unsupported import format');
    }
    final db = await database;
    return db.transaction((txn) async {
      int count = 0;
      for (final item in items) {
        if (skipDuplicates) {
          if ((await _findDuplicateCases(txn, item)).isNotEmpty) continue;
          // An incomplete case identity cannot match the standard guard.
          // Skip only an exact previously imported row, not another case
          // arising from the same FIR.
          if (item.mukadmaNo.isEmpty && item.cnrNo.isEmpty) {
            final existing = await txn.query(tableCases,
              where: 'deleted_at_utc IS NULL AND thana = ? AND crime_no = ? AND year = ? AND mukadma_no = ?',
              whereArgs: [item.thana, item.crimeNo, item.year, '']);
            final candidate = item.toMap()..remove('id');
            if (existing.any((row) => candidate.entries.every((entry) =>
                row[entry.key] == entry.value))) continue;
          }
        } else {
          await _rejectDuplicate(txn, item);
        }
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
          details: {'source': source},
        );
        count++;
      }
      return count;
    });
  }

  /// The same identity rules used in preview are rechecked inside the write
  /// transaction. Neither existing people nor any related records are deleted.
  Future<List<CaseModel>> spreadsheetImportExistingCases() async {
    final db = await database;
    final rows = await db.query(tableCases, where: 'deleted_at_utc IS NULL');
    return rows.map(CaseModel.fromMap).toList();
  }

  Future<CaseImportResult> importReviewedSpreadsheet(List<CaseImportRow> rows,
      {required String source}) async {
    if (!const {'csv','xls','xlsx','xl','docx'}.contains(source)) {
      throw ArgumentError('Unsupported import format');
    }
    final db = await database;
    final learning = <({List<String> sources, Map<String,String> saved})>[];
    final result = await db.transaction((txn) async {
      final existing = (await txn.query(tableCases, where: 'deleted_at_utc IS NULL'))
          .map(CaseModel.fromMap).toList();
      var inserted = 0, updated = 0, unchanged = 0, witnesses = 0, accused = 0, drafts = 0;
      final batchTables=<int,String>{};
      final personCache=<String,List<Map<String,Object?>>>{};
      final issues = <String>[];
      Future<void> preserveDraft(CaseImportRow row) async {
        final item=row.item;
          final payload=jsonEncode(CaseImportDraft.payload(row));
          if(payload.length>131072){
            issues.add('${row.location}: ड्राफ्ट बहुत बड़ा है; विवरण छोटे करें।');
            return;
          }
          final same=await txn.query(tableCaseDrafts,columns:['id'],where:'payload_json = ?',whereArgs:[payload],limit:1);
          if(same.isNotEmpty){unchanged++;return;}
          final now=DateTime.now().toUtc().toIso8601String();
          final id=await txn.insert(tableCaseDrafts,{
            'title':CaseImportDraft.title(item),'payload_json':payload,
            'created_at_utc':now,'updated_at_utc':now,
          },conflictAlgorithm:ConflictAlgorithm.abort);
          await AuditTrailService.append(txn,eventType:'case_draft.created',
            entityType:'case_draft',entityId:'$id',details:{'source':source});
          drafts++;
      }
      final activeIndexes=[for(var i=0;i<rows.length;i++) if(!rows[i].saveAsDraft)i];
      final batchConflicts=CaseImportMerge.batchHearingConflicts(
        activeIndexes.map((i)=>(item:rows[i].item,sourceTable:rows[i].sourceTable)));
      final blockedHearings={for(final e in batchConflicts.entries) activeIndexes[e.key]:e.value};
      for (var rowIndex=0;rowIndex<rows.length;rowIndex++) {
        final row=rows[rowIndex];
        final item = row.item;
        final dates=blockedHearings[rowIndex];
        if(dates!=null){
          issues.add('${row.location}: इसी आयात में अलग पेशी तारीखें (${dates.join(" / ")}) हैं; सक्रिय रिकॉर्ड नहीं बना।');
          if(row.retainUnresolved)await preserveDraft(row);
          continue;
        }
        final invalidFields=CaseImportMerge.validateFields(item.toMap());
        if(invalidFields.isNotEmpty){
          issues.add('${row.location}: अमान्य मान: ${invalidFields.join(", ")}');
          if(row.retainUnresolved)await preserveDraft(row);
          continue;
        }
        if(row.saveAsDraft||!CaseImportMerge.validSourceIdentity(item)){
          await preserveDraft(row);
          continue;
        }
        final candidates = CaseImportMerge.candidates(item, existing);
        final decision = CaseImportMerge.resolve(item, candidates,
          targetId: row.targetCaseId, approvedSeparate: row.approvedSeparate,
          sameTableNewCase: candidates.length == 1 && row.sourceTable.isNotEmpty &&
              batchTables[candidates.single.id] == row.sourceTable);
        if (decision.issue != null) {
          issues.add('${row.location}: ${decision.issue}');
          if (row.retainUnresolved) await preserveDraft(row);
          continue;
        }
        final old = decision.existing;
        if (old?.archivedAtUtc != null) {
          issues.add('${row.location}: आर्काइव मुकदमा सुरक्षित रखा गया।');
          if(row.retainUnresolved)await preserveDraft(row);
          continue;
        }
        final int caseId;
        var changed = false;
        if (old == null) {
          final values = item.toMap()..remove('id');
          caseId = await txn.insert(tableCases, values, conflictAlgorithm: ConflictAlgorithm.abort);
          existing.add(CaseModel.fromMap({...values, 'id': caseId}));
          batchTables[caseId]=row.sourceTable;
          await AuditTrailService.append(txn, eventType: 'case.imported',
            entityType: 'case', entityId: '$caseId', details: {'source': source, 'fields': row.sourceFields.toList()});
          inserted++;
        } else {
          caseId = old.id!;
          await _ensureCaseActive(txn, caseId);
          final fields = row.sourceFields;
          final patch = CaseImportMerge.casePatch(old, item, fields,
              approvedPrevious: row.approvedPrevious);
          final before=old.toMap(), incoming=item.toMap();
          final conflicts=fields.where((k)=>k!='remarks'&&CaseModel.csvHeaders.contains(k)&&
              !CaseImportMerge.blank(before[k])&&!CaseImportMerge.blank(incoming[k])&&
              incoming[k]!=before[k]&&!patch.containsKey(k)).toList();
          if(conflicts.isNotEmpty) {
            issues.add('${row.location}: पहले से भरे अलग मान सुरक्षित रखे गए: ${conflicts.join(", ")}');
            if(fields.contains('remarks')){
              final note=conflicts.map((k)=>'Import $k: ${incoming[k]}').join('\n');
              final combined=CaseImportMerge.appendRemarks((patch['remarks']??old.remarks).toString(),note);
              if(combined!=old.remarks)patch['remarks']=combined;
            }
          }
          // A manually selected incomplete match cannot overwrite identity.
          if (patch.isNotEmpty) {
            final merged = CaseModel.fromMap({...old.toMap(), ...patch});
            if (existing.any((c) => c.id != caseId && CaseImportMerge.exact(merged,c)) ||
                (await _findDuplicateCases(txn, merged)).isNotEmpty) {
              issues.add('${row.location}: पहचान बदलने से दूसरा मुकदमा मिल रहा है।');
            if(row.retainUnresolved)await preserveDraft(row);
              continue;
            }
            await txn.update(tableCases, patch, where: 'id = ?', whereArgs: [caseId]);
            existing[existing.indexWhere((c) => c.id == caseId)] = merged;
            await AuditTrailService.append(txn, eventType: 'case.updated',
              entityType: 'case', entityId: '$caseId',
              details: {'source': source, 'fields': patch.keys.toList()});
            changed = true;
          }
        }

        final duplicatePnos=CaseImportMerge.conflictingPersonPnos(row.people);
        var pnoConflictDraftSaved=false;
        for (final sourcePerson in row.people) {
          // A user-selected case-date conflict must not attach a witness to the wrong date.
          final current=existing.firstWhere((c)=>c.id==caseId);
          final person=sourcePerson.linkedToCaseDate&&sourcePerson.testimonyDate!=current.nextDate
              ? sourcePerson.withTestimonyDate('') : sourcePerson;
          if (person.name.trim().isEmpty || person.name.length > 120) continue;
          final table = person.witness ? tableWitnesses : tableAccused;
          final cacheKey='$table:$caseId';
          final all=personCache[cacheKey]??=List<Map<String,Object?>>.of(
            await txn.query(table,where:'case_id = ?',whereArgs:[caseId]));
          final possible=all.where((p)=>CaseImportMerge.possiblePerson(p,person)).toList();
          final pno=CaseImportMerge.personPno(person);
          if((pno!=null&&duplicatePnos.contains((witness:person.witness,pno:pno)))||
              possible.any((p)=>CaseImportMerge.pnoNameConflict(p,person))){
            issues.add('${row.location}: एक PNO के साथ अलग नाम मिले; व्यक्ति जोड़ा या बदला नहीं गया।');
            if(row.retainUnresolved&&!pnoConflictDraftSaved){
              await preserveDraft(row);
              pnoConflictDraftSaved=true;
            }
            continue;
          }
          final strong=possible.where((p)=>CaseImportMerge.strongPerson(p,person)).toList();
          final same=strong.isNotEmpty?strong:possible;
          if (same.length > 1 ||
              (same.length == 1 && (same.single['archived_at_utc'] != null ||
                CaseImportMerge.personConflicts(same.single, person)))) {
            issues.add('${row.location}: समान नाम वाले व्यक्ति की अलग से समीक्षा करें।');
            continue;
          }
          if (same.length == 1) {
            if(strong.isEmpty){
              if(!CaseImportMerge.samePersonSnapshot(same.single,person)){
                issues.add('${row.location}: समान नाम वाले व्यक्ति का स्पष्ट पहचान प्रमाण नहीं; मूल विवरण टिप्पणी में है।');
              }else if(CaseImportMerge.personPatch(same.single,person).isNotEmpty){
                issues.add('${row.location}: समान नाम के व्यक्ति की नई स्थिति/जानकारी की समीक्षा करें।');
              }
              continue;
            }
            final patch = CaseImportMerge.personPatch(same.single, person);
            if (patch.isNotEmpty) {
              await txn.update(table, patch, where: 'id = ?', whereArgs: [same.single['id']]);
              all[all.indexWhere((p)=>p['id']==same.single['id'])]={...same.single,...patch};
              changed = true;
              await AuditTrailService.append(txn,
                eventType: person.witness ? 'witness.updated' : 'accused.replaced',
                entityType: person.witness ? 'witness' : 'accused_group',
                entityId: person.witness ? '${same.single['id']}' : '$caseId',
                details: {'case_id': caseId, 'source': source, 'fields': patch.keys.toList()});
            }
            continue;
          }
          final values = person.witness
              ? WitnessItem(caseId: caseId, name: person.name, role: person.role,
                  phone: person.phone, examStatus: person.examStatus,
                  summonStatus: person.summonStatus, details: person.details).toMap()
              : AccusedItem(caseId: caseId, name: person.name,
                  custodyStatus: person.custodyStatus, details: person.details).toMap();
          values.remove('id');
          if (person.witness && WitnessEvent.validDate(person.testimonyDate)) {
            values['testimony_date'] = person.testimonyDate;
          }
          final id = await txn.insert(table, values, conflictAlgorithm: ConflictAlgorithm.abort);
          all.add({...values,'id':id});
          if (person.witness) {
            witnesses++;
          } else {
            accused++;
          }
          changed = true;
          await AuditTrailService.append(txn,
            eventType: person.witness ? 'witness.created' : 'accused.replaced',
            entityType: person.witness ? 'witness' : 'accused_group',
            entityId: person.witness ? '$id' : '$caseId',
            details: {'source': source, 'case_id': caseId, 'operation': 'append'});
        }
        if (row.sourceEvidence.isNotEmpty && learning.length < 200) {
          final finalCase = existing.firstWhere((c) => c.id == caseId);
          learning.add((sources: [row.sourceEvidence.entries.map((e) => '${e.key}: ${e.value}').join('\n')],
            saved: {
              'case_no': finalCase.mukadmaNo, 'crime_no': finalCase.crimeNo,
              'year': finalCase.year.toString(), 'cnr': finalCase.cnrNo,
              'sections': finalCase.sections, 'next_date': finalCase.nextDate,
              'chargesheet_date': finalCase.chargesheetDate,
              'cognizance_date': finalCase.cognizanceDate, 'charge_date': finalCase.chargeFrameDate,
            }));
        }
        if (old != null) {
          if (changed) {
            updated++;
          } else {
            unchanged++;
          }
        }
      }
      return CaseImportResult(inserted: inserted, updated: updated,
          unchanged: unchanged, witnesses: witnesses, accused: accused,
          issues: List.unmodifiable(issues), drafts: drafts);
    });
    // A successfully committed match is the only teacher. Collapse confirmed
    // generic rules into one bounded write, never persist source cell values.
    try {
      await CaseParserLearning.rememberBatch(learning).timeout(const Duration(seconds:3));
    } catch (_) {}
    return result;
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
      final rows = await txn.query(tableWitnesses, columns: ['case_id'], where: 'id = ? AND archived_at_utc IS NULL', whereArgs: [id], limit: 1);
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

  /// Update existing witnesses by explicit ID, never by name or phone.
  /// Omitted active rows are archived rather than destroyed.
  Future<void> _saveWitnessEdits(
    DatabaseExecutor txn,
    int caseId,
    List<WitnessItem> list, {
    Set<int>? expectedIds,
  }) async {
    final rows = await txn.query(tableWitnesses, columns: ['id'],
        where: 'case_id = ? AND archived_at_utc IS NULL', whereArgs: [caseId]);
    final active = rows.map((row) => row['id'] as int).toSet();
    final archived = witnessIdsToArchive(
      activeIds: active,
      submittedIds: list.map((w) => w.id),
      expectedIds: expectedIds,
    );
    for (final witness in list) {
      final values = witness.toMap()..remove('id')..remove('archived_at_utc');
      values['case_id'] = caseId;
      if (witness.id == null) {
        final id = await txn.insert(
          tableWitnesses,
          values,
          conflictAlgorithm: ConflictAlgorithm.abort,
        );
        await AuditTrailService.append(
          txn,
          eventType: 'witness.created',
          entityType: 'witness',
          entityId: '$id',
          details: {'case_id': caseId},
        );
      } else {
        final changed = await txn.update(tableWitnesses, values,
            where: 'id = ? AND case_id = ? AND archived_at_utc IS NULL',
            whereArgs: [witness.id, caseId]);
        if (changed != 1) throw StateError('Witness changed during save.');
      }
    }
    final now = DateTime.now().toUtc().toIso8601String();
    for (final id in archived) {
      final changed = await txn.update(
        tableWitnesses,
        {'archived_at_utc': now},
        where: 'id = ? AND case_id = ? AND archived_at_utc IS NULL',
        whereArgs: [id, caseId],
      );
      if (changed != 1) {
        throw StateError('Witness changed during archive.');
      }
      await AuditTrailService.append(
        txn,
        eventType: 'witness.archived',
        entityType: 'witness',
        entityId: '$id',
        details: {'case_id': caseId},
      );
    }
  }

  Future<void> replaceWitnessesForCase(int caseId, List<WitnessItem> list) async {
    final db = await database;
    await db.transaction((txn) async {
      await _ensureCaseActive(txn, caseId);
      await _saveWitnessEdits(txn, caseId, list);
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
      final rows = await txn.query(tableWitnesses, columns: ['case_id'], where: 'id = ? AND archived_at_utc IS NULL', whereArgs: [id], limit: 1);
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
      final rows = await txn.query(tableWitnesses, columns: ['case_id'], where: 'id = ? AND archived_at_utc IS NULL', whereArgs: [id], limit: 1);
      if (rows.isEmpty) return 0;
      await _ensureCaseActive(txn, rows.first['case_id'] as int);
      final deleted = await txn.update(tableWitnesses,
          {'archived_at_utc': DateTime.now().toUtc().toIso8601String()},
          where: 'id = ? AND archived_at_utc IS NULL', whereArgs: [id]);
      if (deleted > 0) {
        await AuditTrailService.append(txn, eventType: 'witness.archived', entityType: 'witness', entityId: '$id',
            details: {'case_id': rows.first['case_id'] as int});
      }
      return deleted;
    });
  }

  /// Restore the existing row, including its ID, observations and reminder settings.
  Future<int> restoreWitness(int caseId, int id) async {
    final db = await database;
    return db.transaction((txn) async {
      await _ensureCaseActive(txn, caseId);
      final changed = await txn.update(tableWitnesses, {'archived_at_utc': null},
          where: 'id = ? AND case_id = ? AND archived_at_utc IS NOT NULL',
          whereArgs: [id, caseId]);
      if (changed != 1) throw StateError('आर्काइव साक्षी उपलब्ध नहीं है।');
      await AuditTrailService.append(txn, eventType: 'witness.restored',
          entityType: 'witness', entityId: '$id', details: {'case_id': caseId});
      return changed;
    });
  }

  /// Explicit archived-only purge. The case, hearings, attachments and signed
  /// audit trail remain intact; existing external backups are not altered.
  Future<int> purgeWitness(int caseId, int id, {required String confirmationPhrase}) async {
    if (confirmationPhrase != 'PERMANENTLY DELETE') {
      throw ArgumentError('स्थायी हटाने की पुष्टि सही नहीं है।');
    }
    final db = await database;
    return db.transaction((txn) async {
      await _ensureCaseActive(txn, caseId);
      final changed = await txn.delete(tableWitnesses,
          where: 'id = ? AND case_id = ? AND archived_at_utc IS NOT NULL',
          whereArgs: [id, caseId]);
      if (changed != 1) throw StateError('आर्काइव साक्षी उपलब्ध नहीं है।');
      await AuditTrailService.append(txn, eventType: 'witness.purged',
          entityType: 'witness', entityId: '$id', details: {'case_id': caseId});
      return changed;
    });
  }

  Future<List<WitnessItem>> getWitnesses(int caseId, {bool includeArchived = false}) async {
    final db = await database;
    final rows = await db.query(tableWitnesses,
        where: includeArchived ? 'case_id = ?' : 'case_id = ? AND archived_at_utc IS NULL',
        whereArgs: [caseId], orderBy: 'id ASC');
    return rows.map(WitnessItem.fromMap).toList();
  }

  /// Read structured evidence separately from the legacy witness summary.
  Future<List<WitnessEvent>> getWitnessEvents(int witnessId) async {
    final db = await database;
    final rows = await db.query(tableWitnesses, columns: ['event_history_json'],
        where: 'id = ?', whereArgs: [witnessId], limit: 1);
    if (rows.isEmpty) throw StateError('साक्षी उपलब्ध नहीं है।');
    return WitnessEvent.decode(rows.single['event_history_json']);
  }

  Future<void> appendWitnessEvent(int witnessId, WitnessEvent event) async {
    event.validate();
    final db = await database;
    await db.transaction((txn) async {
      final rows = await txn.query(tableWitnesses,
          columns: ['case_id', 'event_history_json'],
          where: 'id = ? AND archived_at_utc IS NULL', whereArgs: [witnessId], limit: 1);
      if (rows.isEmpty) throw StateError('साक्षी सक्रिय नहीं है।');
      final caseId = rows.single['case_id'] as int;
      await _ensureCaseActive(txn, caseId);
      if (event.hearingId != null) {
        final hearings = await txn.query(tableHistory, columns: ['hearing_date'],
            where: 'id = ? AND case_id = ?', whereArgs: [event.hearingId, caseId], limit: 1);
        if (hearings.isEmpty || hearings.single['hearing_date'] != event.date) {
          throw StateError('सुनवाई और तारीख का लिंक अमान्य है।');
        }
      }
      if (event.documentId != null) {
        final docs = await txn.query(tableAttachments, columns: ['id'],
            where: 'id = ? AND case_id = ?', whereArgs: [event.documentId, caseId], limit: 1);
        if (docs.isEmpty) throw StateError('दस्तावेज़ का मुकदमा लिंक अमान्य है।');
      }
      final history = WitnessEvent.decode(rows.single['event_history_json']);
      final previous = WitnessEvent.latest(history, 'summons')?.status;
      if (event.kind == 'summons' &&
          !WitnessEvent.canTransitionSummons(previous, event.status)) {
        throw StateError(previous == null
            ? 'पहले समन जारी होने का रिकॉर्ड दर्ज करें।'
            : 'समन स्थिति का परिवर्तन अमान्य है।');
      }
      final changed = await txn.update(tableWitnesses,
          {'event_history_json': WitnessEvent.encode([...history, event])},
          where: 'id = ? AND case_id = ? AND archived_at_utc IS NULL',
          whereArgs: [witnessId, caseId]);
      if (changed != 1) throw StateError('साक्षी रिकॉर्ड बदल गया।');
      await AuditTrailService.append(txn, eventType: 'witness.observation_recorded',
          entityType: 'witness', entityId: '$witnessId',
          details: {'case_id': caseId, 'kind': event.kind});
    });
  }

  /// Exact hearing date; excludes disposed/archived/deleted cases and witnesses.
  Future<List<PendingSummonsRow>> getPendingSummons(String hearingDate) async {
    if (!WitnessEvent.validDate(hearingDate)) {
      throw const FormatException('अग्रिम तिथि अमान्य है।');
    }
    final db = await database;
    final rows = await db.rawQuery(
        'SELECT w.id AS witness_id, w.case_id, w.name AS witness_name, '
        'w.summon_status, w.exam_status, w.event_history_json, w.phone, '
        'c.thana, c.crime_no, c.sections, c.parties, c.court_name, '
        'c.file_category, c.next_date '
        'FROM $tableWitnesses w JOIN $tableCases c ON c.id = w.case_id '
        'WHERE c.next_date = ? AND ${CaseRegisterTools.hearingReviewSql("c.")} '
        'AND c.archived_at_utc IS NULL AND c.deleted_at_utc IS NULL '
        'AND w.archived_at_utc IS NULL '
        'ORDER BY c.thana, c.court_name, c.crime_no, c.id, w.id',
        [hearingDate]);
    final today = PendingSummonsRow.istDate(DateTime.now());
    return rows.map((row) => PendingSummonsRow.fromMap(row, today))
        .whereType<PendingSummonsRow>().toList(growable: false);
  }

  Future<List<WitnessOverview>> getWitnessOverview() async {
    final db = await database;
    final rows = await db.rawQuery(
        'SELECT w.*, c.mukadma_no, c.next_date, c.disposal_status, '
        'c.archived_at_utc AS case_archived, c.deleted_at_utc AS case_deleted '
        'FROM $tableWitnesses w JOIN $tableCases c ON c.id = w.case_id '
        'ORDER BY c.next_date, w.id');
    return rows.map(WitnessOverview.fromMap).toList();
  }

  Future<void> saveWitnessReminder(int id, String date, List<int> offsets) async {
    final normalized = WitnessOverview.parseOffsets(offsets.join(','));
    if ((date.isNotEmpty && !WitnessEvent.validDate(date)) ||
        (normalized.isNotEmpty && date.isEmpty)) {
      throw const FormatException('गवाही की वैध तारीख आवश्यक है।');
    }
    final db = await database;
    await db.transaction((txn) async {
      final rows = await txn.query(tableWitnesses,
          where: 'id = ? AND archived_at_utc IS NULL', whereArgs: [id], limit: 1);
      if (rows.isEmpty) throw StateError('साक्षी सक्रिय नहीं है।');
      final caseId = rows.single['case_id'] as int;
      await _ensureCaseActive(txn, caseId);
      await txn.update(tableWitnesses, {
        'testimony_date': date,
        'reminder_offsets': normalized.join(','),
      }, where: 'id = ?', whereArgs: [id]);
      await AuditTrailService.append(txn, eventType: 'witness.reminder_updated',
          entityType: 'witness', entityId: '$id', details: {'case_id': caseId});
    });
  }

  // Attachment CRUD
  Future<int> addAttachment(AttachmentItem item) async {
    final db = await database;
    if (item.storageKind == 'vault' &&
        (item.vaultId == null ||
            !await AttachmentVaultService.instance.isAvailableVaultFile(item.filePath))) {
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
      final linkedWitnesses = await txn.query(tableWitnesses,
          columns: ['event_history_json'], where: 'case_id = ?',
          whereArgs: [rows.first['case_id']]);
      for (final witness in linkedWitnesses) {
        if (WitnessEvent.decode(witness['event_history_json']).any((event) => event.documentId == id)) {
          throw StateError('यह दस्तावेज़ साक्षी इतिहास से जुड़ा है।');
        }
      }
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

  /// Counts attachment records still using the pre-vault private-file storage.
  /// This is a read-only inventory; it does not inspect or modify any file.
  Future<int> getLegacyAttachmentCount() async {
    final db = await database;
    final rows = await db.rawQuery(
      "SELECT COUNT(*) AS count FROM $tableAttachments "
      "WHERE COALESCE(storage_kind, 'legacy') = ?",
      ['legacy'],
    );
    return Sqflite.firstIntValue(rows) ?? 0;
  }

  Future<List<AttachmentItem>> getAttachments(int caseId) async {
    final db = await database;
    final rows = await db.query(tableAttachments, where: 'case_id = ?', whereArgs: [caseId], orderBy: 'id DESC');
    return rows.map(AttachmentItem.fromMap).toList();
  }

  Future<List<CaseModel>> _getLifecycleCases({required String where, String? query, bool ascending = true, int? limit, int offset = 0}) async {
    final db = await database;
    final clauses = <String>[where];
    final args = <Object?>[];
    if (query != null && query.trim().isNotEmpty) {
      final like = '%${query.trim()}%';
      clauses.add('(mukadma_no LIKE ? OR crime_no LIKE ? OR sections LIKE ? OR parties LIKE ? OR prosecution_officer LIKE ? OR remarks LIKE ? OR EXISTS (SELECT 1 FROM $tableAccused a WHERE a.case_id = $tableCases.id AND a.name LIKE ?) OR EXISTS (SELECT 1 FROM $tableWitnesses w WHERE w.case_id = $tableCases.id AND w.archived_at_utc IS NULL AND w.name LIKE ?))');
      args.addAll([like, like, like, like, like, like, like, like]);
    }
    final rows = await db.query(tableCases, where: clauses.join(' AND '),
      whereArgs: args.isEmpty ? null : args, orderBy: 'next_date ${ascending ? 'ASC' : 'DESC'}, id DESC',
      limit: limit, offset: limit == null ? null : offset);
    return rows.map(CaseModel.fromMap).toList();
  }

  Future<List<CaseModel>> getArchivedCases({String? query, bool ascending = true, int? limit, int offset = 0}) =>
      _getLifecycleCases(where: 'archived_at_utc IS NOT NULL AND deleted_at_utc IS NULL',
        query: query, ascending: ascending, limit: limit, offset: offset);

  Future<List<CaseModel>> getDeletedCases({String? query, bool ascending = true, int? limit, int offset = 0}) =>
      _getLifecycleCases(where: 'deleted_at_utc IS NOT NULL', query: query, ascending: ascending, limit: limit, offset: offset);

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
    bool hearingReviewOnly = false,
    int? limit, int offset = 0,
    String? thana,
    String? courtName, String? caseStage, String? fileCategory,
    String? custodyStatus, String? disposalStatus, String? summonStatus,
    int? year, bool ascending = true, bool smartSearch = false,
  }) async {
    final db = await database;
    final where = <String>['archived_at_utc IS NULL', 'deleted_at_utc IS NULL'];
    final args = <Object?>[];

    if (overdueOnly) {
      where.add("date(next_date) = next_date AND next_date < ? AND ${CaseRegisterTools.hearingReviewSql()} AND COALESCE(NULLIF(TRIM(pairvi_done_date), ''), '') < next_date");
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
    if (hearingReviewOnly && !overdueOnly) {
      where.add(CaseRegisterTools.hearingReviewSql());
    }
    if (thana != null && thana.trim().isNotEmpty) {
      where.add('TRIM(thana) = ?'); args.add(thana.trim());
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
    String priority = '';
    if (query != null && query.trim().isNotEmpty) {
      if (smartSearch) {
        final variants = DakSearch.variants(query);
        const columns = ['mukadma_no','crime_no','sections','parties',
          'prosecution_officer','remarks','cnr_no','thana','court_name'];
        final combined = columns.map((name) => "COALESCE($name, '')").join(' || char(31) || ');
        final scalar = DakSearch.sqlNormalize(combined);
        final accused = DakSearch.sqlNormalize("COALESCE(a.name, '')");
        final witness = DakSearch.sqlNormalize("COALESCE(w.name, '')");
        final match = '(instr($scalar, ?) > 0 OR EXISTS (SELECT 1 FROM $tableAccused a WHERE a.case_id = $tableCases.id AND instr($accused, ?) > 0) OR EXISTS (SELECT 1 FROM $tableWitnesses w WHERE w.case_id = $tableCases.id AND w.archived_at_utc IS NULL AND instr($witness, ?) > 0))';
        if (variants.isNotEmpty) {
          where.add('(${List.filled(variants.length, match).join(' OR ')})');
          for (final variant in variants) {
            args.addAll(List.filled(3, variant));
          }
          if (variants.length > 1) {
            priority = 'CASE WHEN $match THEN 0 ELSE 1 END, ';
            args.addAll(List.filled(3, variants.first));
          }
        }
      } else {
        final like = '%${query.trim()}%';
        where.add('(mukadma_no LIKE ? OR crime_no LIKE ? OR sections LIKE ? OR parties LIKE ? OR prosecution_officer LIKE ? OR remarks LIKE ? OR cnr_no LIKE ? OR thana LIKE ? OR court_name LIKE ? OR EXISTS (SELECT 1 FROM $tableAccused a WHERE a.case_id = $tableCases.id AND a.name LIKE ?) OR EXISTS (SELECT 1 FROM $tableWitnesses w WHERE w.case_id = $tableCases.id AND w.archived_at_utc IS NULL AND w.name LIKE ?))');
        args.addAll(List.filled(11, like));
      }
    }

    final rows = await db.query(
      tableCases,
      where: where.isEmpty ? null : where.join(' AND '),
      whereArgs: args.isEmpty ? null : args,
      orderBy: '${priority}next_date ${ascending ? 'ASC' : 'DESC'}, id DESC',
      limit: limit == null ? null : limit.clamp(1, 500).toInt(),
      offset: limit == null ? null : offset.clamp(0, 10000000).toInt(),
    );
    return rows.map(CaseModel.fromMap).toList();
  }

  /// Bulk metadata changes must match the previewed values in one transaction.
  Future<int> bulkEditCaseMetadata({
    required String field, required String value,
    required Map<int, String> expectedValues,
  }) async {
    final clean = value.trim();
    final valid = field == 'file_category'
        ? AppConstants.fileCategories.contains(clean)
        : field == 'suchna_tag' && (clean.isEmpty || AppConstants.suchnaTypes.contains(clean));
    if (!valid || expectedValues.isEmpty ||
        expectedValues.length > CaseRegisterTools.maxBulk ||
        expectedValues.keys.any((id) => id <= 0)) {
      throw ArgumentError('समूह बदलाव अमान्य है।');
    }
    final expected = Map<int, String>.of(expectedValues);
    final db = await database;
    return db.transaction((txn) async {
      var count = 0;
      for (final entry in expected.entries) {
        await _ensureCaseActive(txn, entry.key);
        final rows = await txn.query(tableCases, columns: [field],
            where: 'id = ?', whereArgs: [entry.key], limit: 1);
        if (rows.length != 1 || (rows.single[field] ?? '').toString() != entry.value) {
          throw StateError('मुकदमा बदल गया है। नया पूर्वावलोकन करें।');
        }
        if (entry.value == clean) continue;
        final changed = await txn.update(tableCases, {field: clean},
            where: 'id = ? AND archived_at_utc IS NULL AND deleted_at_utc IS NULL',
            whereArgs: [entry.key]);
        if (changed != 1) throw StateError('समूह बदलाव पूरा नहीं हुआ।');
        await AuditTrailService.append(txn, eventType: 'case.updated', entityType: 'case',
            entityId: '${entry.key}', details: {
              'source': 'bulk_edit', 'field': field, 'previous': entry.value, 'value': clean,
            });
        count++;
      }
      return count;
    });
  }

  /// All-or-nothing soft deletion; retain every case ID and child record.
  Future<int> bulkDeleteCases({
    required List<CaseModel> expectedCases,
    required String reason,
  }) async {
    final cleanReason = reason.trim();
    final expected = List<CaseModel>.unmodifiable(expectedCases);
    if (cleanReason.isEmpty || cleanReason.length > 1000 ||
        expected.isEmpty || expected.length > CaseRegisterTools.maxBulk ||
        expected.any((item) => !CaseRegisterTools.canBulkDelete(item)) ||
        expected.map((item) => item.id).toSet().length != expected.length) {
      throw ArgumentError('चयनित मुकदमे या हटाने का कारण अमान्य है।');
    }
    final db = await database;
    return db.transaction((txn) async {
      for (final item in expected) {
        final rows = await txn.query(tableCases,
          where: 'id = ?', whereArgs: [item.id], limit: 1);
        if (rows.length != 1 ||
            !CaseRegisterTools.matchesBulkDeleteSnapshot(
              item, CaseModel.fromMap(Map<String, dynamic>.from(rows.single)))) {
          throw StateError('चयनित मुकदमा बदल गया है। सूची ताज़ा करके फिर चुनें।');
        }
      }
      final removedAt = DateTime.now().toUtc().toIso8601String();
      for (final item in expected) {
        final changed = await txn.update(tableCases, {'deleted_at_utc': removedAt},
          where: 'id = ? AND archived_at_utc IS NULL AND deleted_at_utc IS NULL',
          whereArgs: [item.id]);
        if (changed != 1) throw StateError('समूह हटाना पूरा नहीं हुआ।');
        await AuditTrailService.append(txn, eventType: 'case.deleted', entityType: 'case',
          entityId: '${item.id}', details: {
            'reason': cleanReason, 'source': 'bulk_delete', 'batch_size': expected.length,
          });
      }
      return expected.length;
    });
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
          WHEN ${CaseRegisterTools.hearingReviewSql()}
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
          WHEN ${CaseRegisterTools.hearingReviewSql()} AND date(next_date) = next_date AND next_date = ?
          THEN 1 ELSE 0 END) AS today_count,
        SUM(CASE
          WHEN ${CaseRegisterTools.hearingReviewSql()} AND date(next_date) = next_date AND next_date > ? AND next_date <= ?
          THEN 1 ELSE 0 END) AS next7_count
      FROM $tableCases
      WHERE archived_at_utc IS NULL AND deleted_at_utc IS NULL
    ''', [today, today, today, weekEnd]);
    final counts = aggregate.single;

    final todayRows = await db.query(
      tableCases,
      where: "archived_at_utc IS NULL AND deleted_at_utc IS NULL AND date(next_date) = next_date AND next_date = ? AND ${CaseRegisterTools.hearingReviewSql()}",
      whereArgs: [today],
      orderBy: 'court_name ASC, id DESC',
    );
    final upcomingRows = await db.query(
      tableCases,
      where: "archived_at_utc IS NULL AND deleted_at_utc IS NULL AND date(next_date) = next_date AND next_date > ? AND next_date <= ? AND ${CaseRegisterTools.hearingReviewSql()}",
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
