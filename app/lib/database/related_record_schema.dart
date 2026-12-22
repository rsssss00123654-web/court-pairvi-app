part of 'database_helper.dart';

abstract final class _RelatedRecordSchema {
  // Fresh and recovery paths share column definitions; only missing-table
  // recovery grants defaults to the historically required text columns.
  static Future<void> create(DatabaseExecutor db, {required bool recovery}) async {
    final ifMissing = recovery ? 'IF NOT EXISTS ' : '';
    final requiredDefault = recovery ? " DEFAULT ''" : '';
    await db.execute('''
      CREATE TABLE $ifMissing${DatabaseHelper.tableHistory} (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        case_id INTEGER NOT NULL,
        hearing_date TEXT NOT NULL$requiredDefault,
        stage TEXT NOT NULL$requiredDefault,
        order_note TEXT NOT NULL$requiredDefault,
        next_date TEXT DEFAULT ''
      )
    ''');
    await db.execute('''
      CREATE TABLE $ifMissing${DatabaseHelper.tableWitnesses} (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        case_id INTEGER NOT NULL,
        name TEXT NOT NULL$requiredDefault,
        role TEXT NOT NULL$requiredDefault,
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
      CREATE TABLE $ifMissing${DatabaseHelper.tableAccused} (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        case_id INTEGER NOT NULL,
        name TEXT NOT NULL$requiredDefault,
        custody_status TEXT DEFAULT 'ज़मानत पर',
        relationship TEXT NOT NULL DEFAULT '',
        relative_name TEXT NOT NULL DEFAULT '',
        residence TEXT NOT NULL DEFAULT '',
        person_police_station TEXT NOT NULL DEFAULT '',
        person_district TEXT NOT NULL DEFAULT ''
      )
    ''');
    await db.execute('''
      CREATE TABLE $ifMissing${DatabaseHelper.tableAttachments} (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        case_id INTEGER NOT NULL,
        file_name TEXT NOT NULL$requiredDefault,
        file_path TEXT NOT NULL$requiredDefault,
        file_type TEXT DEFAULT 'image',
        storage_kind TEXT NOT NULL DEFAULT 'legacy',
        vault_id TEXT DEFAULT ''
      )
    ''');
  }

}
