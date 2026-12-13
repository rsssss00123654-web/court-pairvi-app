#!/usr/bin/env python3
"""Exercise shipped intake SQL on disk, including failed commits and reopen.

This verifies SQLite migration/transaction contracts. Android SQLCipher and
vault/plugin behaviour require the separate device acceptance scenarios.
"""
from pathlib import Path
import json
import re
import sqlite3
import tempfile
import unittest

ROOT = Path(__file__).resolve().parents[2]
INTAKE = (ROOT / 'app/lib/database/dak_intake_repository.dart').read_text()
DAK = (ROOT / 'app/lib/database/dak_repository.dart').read_text()
HELPER = (ROOT / 'app/lib/database/database_helper.dart').read_text()


def statement(source, name):
    return re.search(rf"static const {name} = '''(.*?)''';", source, re.S).group(1)


SCHEMA = [statement(INTAKE, name) for name in
          ('createBatchesSql', 'createSourcesSql', 'createDraftsSql')]
MARK = statement(INTAKE, 'markSavedSql')
SOURCE_COLUMN = re.search(
    r'static const sourceTextColumnDefinition\s*=\s*"([^"]+)";', DAK
).group(1)
NOW = '2026-12-13T10:00:00.000Z'


class IntakeStorageTest(unittest.TestCase):
    def setUp(self):
        self.directory = tempfile.TemporaryDirectory()
        self.path = Path(self.directory.name) / 'register.db'
        self.db = sqlite3.connect(self.path)
        self.db.execute('CREATE TABLE cases(id INTEGER PRIMARY KEY, label TEXT)')
        self.db.execute("INSERT INTO cases VALUES(7, 'existing case')")
        old = re.sub(r'\s*source_text TEXT[^\n]+\n', '\n',
                     statement(DAK, 'createRecordsSql'))
        self.db.execute(old)
        self.db.execute("""INSERT INTO dak_records
          (id,serial_number,received_date,category,status,created_at_utc,updated_at_utc)
          VALUES(1,'DAK/2026/000001','2026-12-13','other','received',?,?)""", (NOW, NOW))
        self.db.execute('PRAGMA user_version=20')
        self.db.commit()

    def tearDown(self):
        self.db.close()
        self.directory.cleanup()

    def migrate(self):
        with self.db:
            self.db.execute('ALTER TABLE dak_records ADD COLUMN source_text ' + SOURCE_COLUMN)
            for sql in SCHEMA:
                self.db.execute(sql)
            self.db.execute('PRAGMA user_version=21')

    def seed_drafts(self):
        self.db.execute('INSERT INTO dak_intake_batches(input_text,created_at_utc,updated_at_utc) VALUES(?,?,?)',
                        ('three synthetic letters', NOW, NOW))
        for i in range(1, 4):
            self.db.execute('''INSERT INTO dak_intake_drafts
              (batch_id,candidate_json,record_json,fingerprint,reviewed,updated_at_utc)
              VALUES(1,?,?,?,?,?)''',
                            (json.dumps({'originalText': f'letter {i}'}), '{}', f'letter-{i}', 1, NOW))
        self.db.commit()

    def test_upgrade_preserves_existing_cases_and_dak(self):
        self.migrate()
        for sql in SCHEMA:
            self.db.execute(sql)  # retryable CREATE statements
        self.assertEqual(self.db.execute('PRAGMA user_version').fetchone()[0], 21)
        self.assertEqual(self.db.execute('SELECT label FROM cases WHERE id=7').fetchone()[0], 'existing case')
        self.assertEqual(self.db.execute('SELECT source_text FROM dak_records WHERE id=1').fetchone()[0], '')
        self.assertEqual(HELPER.count('await DakIntakeRepository.createSchema(db);'), 2)

    def test_failed_migration_rolls_back_additive_schema(self):
        self.db.execute('BEGIN')
        self.db.execute('ALTER TABLE dak_records ADD COLUMN source_text ' + SOURCE_COLUMN)
        self.db.execute(SCHEMA[0])
        self.db.rollback()
        self.assertEqual(self.db.execute('PRAGMA user_version').fetchone()[0], 20)
        self.assertNotIn('source_text', [row[1] for row in self.db.execute('PRAGMA table_info(dak_records)')])
        self.assertEqual(self.db.execute("SELECT name FROM sqlite_master WHERE name='dak_intake_batches'").fetchall(), [])

    def test_save_marker_is_atomic_with_insert_and_survives_reopen(self):
        self.migrate()
        self.seed_drafts()
        insert = '''INSERT INTO dak_records
          (serial_number,received_date,category,status,source_text,created_at_utc,updated_at_utc)
          VALUES(?, '2026-12-13','other','received',?,?,?)'''
        with self.assertRaises(RuntimeError):
            with self.db:
                new_id = self.db.execute(insert, ('DAK/2026/000002', 'original letter', NOW, NOW)).lastrowid
                self.assertEqual(self.db.execute(MARK, (new_id, NOW, 1, NOW)).rowcount, 1)
                raise RuntimeError('injected failure before transaction commit')
        self.assertEqual(self.db.execute('SELECT COUNT(*) FROM dak_records').fetchone()[0], 1)
        self.assertIsNone(self.db.execute('SELECT saved_dak_id FROM dak_intake_drafts WHERE id=1').fetchone()[0])
        with self.db:
            new_id = self.db.execute(insert, ('DAK/2026/000002', 'original letter', NOW, NOW)).lastrowid
            self.assertEqual(self.db.execute(MARK, (new_id, NOW, 1, NOW)).rowcount, 1)
        self.db.close()
        self.db = sqlite3.connect(self.path)
        self.assertEqual(self.db.execute('SELECT saved_dak_id FROM dak_intake_drafts WHERE id=1').fetchone()[0], new_id)
        self.assertEqual(self.db.execute('SELECT COUNT(*) FROM dak_intake_drafts WHERE saved_dak_id IS NULL').fetchone()[0], 2)
        self.assertEqual(self.db.execute(MARK, (999, NOW, 1, NOW)).rowcount, 0)
        self.assertEqual(self.db.execute('SELECT source_text FROM dak_records WHERE id=?', (new_id,)).fetchone()[0], 'original letter')

    def test_stale_and_unreviewed_drafts_cannot_be_marked_saved(self):
        self.migrate()
        self.seed_drafts()
        self.assertEqual(self.db.execute(MARK, (2, NOW, 1, 'stale-version')).rowcount, 0)
        self.db.execute('UPDATE dak_intake_drafts SET reviewed=0 WHERE id=1')
        self.assertEqual(self.db.execute(MARK, (2, NOW, 1, NOW)).rowcount, 0)

    def test_source_and_retry_fingerprints_are_unique_per_batch(self):
        self.migrate()
        self.seed_drafts()
        with self.assertRaises(sqlite3.IntegrityError):
            self.db.execute('''INSERT INTO dak_intake_drafts
              (batch_id,candidate_json,record_json,fingerprint,updated_at_utc)
              VALUES(1,'{}','{}','letter-1',?)''', (NOW,))
        with self.assertRaises(sqlite3.IntegrityError):
            self.db.execute("UPDATE dak_intake_drafts SET reviewed=3 WHERE id=1")
        with self.assertRaises(sqlite3.IntegrityError):
            self.db.execute('UPDATE dak_records SET source_text=? WHERE id=1', ('x' * 200001,))


if __name__ == '__main__':
    unittest.main()
