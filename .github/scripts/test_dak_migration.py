#!/usr/bin/env python3
"""Execute the shipped DAK schema in SQLite, including failure rollback.

This checks SQL/storage invariants, not Android SQLCipher/vault bindings; those
remain part of the device acceptance matrix.
"""
from pathlib import Path
import re
import sqlite3

ROOT = Path(__file__).resolve().parents[2]
source = (ROOT / 'app/lib/database/dak_repository.dart').read_text(encoding='utf-8')
helper = (ROOT / 'app/lib/database/database_helper.dart').read_text(encoding='utf-8')
sql = [re.search(rf"static const {name} = '''(.*?)''';", source, re.S).group(1)
       for name in ('createRecordsSql', 'createAttachmentsSql', 'createSequencesSql')]
assert helper.count('await DakRepository.createSchema(db);') == 2
assert int(re.search(r'_dbVersion\s*=\s*(\d+)', helper).group(1)) >= 19


def legacy_database(*, foreign_keys=True):
    db = sqlite3.connect(':memory:')
    db.execute('PRAGMA foreign_keys=' + ('ON' if foreign_keys else 'OFF'))
    db.executescript('''
      CREATE TABLE cases(id INTEGER PRIMARY KEY, content TEXT, archived_at_utc TEXT, deleted_at_utc TEXT);
      INSERT INTO cases(id,content) VALUES(1, 'existing case unchanged');
      CREATE TABLE case_attachments(id INTEGER PRIMARY KEY, case_id INTEGER, file_path TEXT);
      INSERT INTO case_attachments VALUES(1,1,'legacy-existing-file');
      CREATE TABLE attachment_write_journal(vault_id TEXT PRIMARY KEY, status TEXT NOT NULL);
      PRAGMA user_version=18;
    ''')
    return db


# A failure halfway through migration must not advance the version or leave a
# partial schema. sqlite3 context managers do not begin DDL transactions alone.
db = legacy_database()
try:
    db.execute('BEGIN')
    db.execute(sql[0])
    db.execute('CREATE TABLE deliberate_failure (bad syntax here) INVALID')
    db.execute('PRAGMA user_version=19')
except sqlite3.DatabaseError:
    db.rollback()
assert db.execute('PRAGMA user_version').fetchone()[0] == 18
assert db.execute("SELECT name FROM sqlite_master WHERE name='dak_records'").fetchall() == []
assert db.execute('SELECT content FROM cases').fetchone()[0] == 'existing case unchanged'

db.execute('BEGIN')
for statement in sql:
    db.execute(statement)
db.execute('PRAGMA user_version=19')
db.commit()
for statement in sql:
    db.execute(statement)  # retry is idempotent
assert db.execute('PRAGMA user_version').fetchone()[0] == 19
assert db.execute('SELECT file_path FROM case_attachments').fetchone()[0] == 'legacy-existing-file'

insert_record = '''INSERT INTO dak_records(serial_number,received_date,category,status,
fields_json,due_date,case_id,created_at_utc,updated_at_utc) VALUES(?,?,?,?,?,?,?,?,?)'''
values = ('DAK/2026/000001','2026-12-12','surrenderApplication','received',
          '{"applicant_name":"test"}','2026-12-20',1,'2026-12-12T10:00:00Z','2026-12-12T10:00:00Z')
db.execute(insert_record, values)
db.execute('INSERT INTO dak_sequences VALUES(2026,2)')
db.commit()


def rejected(statement, args=()):
    try:
        with db:
            db.execute(statement, args)
    except sqlite3.IntegrityError:
        return
    raise AssertionError('invalid DAK row was accepted')


rejected(insert_record, values)  # duplicate serial
invalid = list(values)
invalid[0] = 'DAK/2026/000002'
invalid[2] = 'inventedCategory'
rejected(insert_record, invalid)
invalid[2] = 'other'
invalid[3] = 'inventedStatus'
rejected(insert_record, invalid)
rejected('INSERT INTO dak_sequences VALUES(2027,0)')

attachment_sql = '''INSERT INTO dak_attachments(dak_id,file_name,file_path,file_type,vault_id)
VALUES(?,?,?,?,?)'''
rejected(attachment_sql, (999,'order.pdf','private/vault/a','pdf','a' * 32))
db.execute('INSERT INTO attachment_write_journal VALUES(?,?)', ('a' * 32, 'ready'))
db.commit()
# SQL transaction is the ownership boundary: failed attachment + journal commit
# retains the staged file intent and never creates a partly saved document.
try:
    with db:
        db.execute(attachment_sql, (1,'order.pdf','private/vault/a','pdf','a' * 32))
        db.execute('DELETE FROM attachment_write_journal WHERE vault_id=?', ('a' * 32,))
        db.execute(attachment_sql, (1,'duplicate.pdf','private/vault/a','pdf','a' * 32))
except sqlite3.IntegrityError:
    pass
assert db.execute('SELECT count(*) FROM dak_attachments').fetchone()[0] == 0
assert db.execute('SELECT count(*) FROM attachment_write_journal').fetchone()[0] == 1
with db:
    db.execute(attachment_sql, (1,'order.pdf','private/vault/a','pdf','a' * 32))
    db.execute('DELETE FROM attachment_write_journal WHERE vault_id=?', ('a' * 32,))
assert db.execute('SELECT count(*) FROM attachment_write_journal').fetchone()[0] == 0
# Deleting a case detaches correspondence; its independent document survives.
with db:
    db.execute('DELETE FROM cases WHERE id=1')
assert db.execute('SELECT case_id FROM dak_records').fetchone()[0] is None
assert db.execute('SELECT count(*) FROM dak_attachments').fetchone()[0] == 1
with db:
    db.execute('DELETE FROM dak_records WHERE id=1')
assert db.execute('SELECT count(*) FROM dak_attachments').fetchone()[0] == 0
# The sequence remains even after deleting the last record (and is backed up).
assert db.execute('SELECT next_value FROM dak_sequences WHERE id=2026').fetchone()[0] == 2
assert db.execute('PRAGMA foreign_key_check').fetchall() == []
db.close()

# Production inherits the register's existing foreign_keys=OFF setting. Its
# repositories therefore validate ownership and explicitly detach/delete rows;
# do not confuse the schema's declared FK behavior above with that runtime.
db = legacy_database(foreign_keys=False)
assert db.execute('PRAGMA foreign_keys').fetchone()[0] == 0
for statement in sql:
    db.execute(statement)
db.execute(insert_record, values)
db.execute(attachment_sql, (1,'order.pdf','private/vault/a','pdf','a' * 32))
db.commit()
assert 'id = ? AND archived_at_utc IS NULL AND deleted_at_utc IS NULL' in source
assert "if (cases.isEmpty)" in source
assert db.execute('SELECT id FROM cases WHERE id = ? AND archived_at_utc IS NULL AND deleted_at_utc IS NULL', (999,)).fetchall() == []
# A case purge retains the independent DAK document and removes its link before
# deleting the case, even with foreign-key actions disabled.
purge = helper.split('Future<int> purgeCase(', 1)[1].split('Future<void> deleteAllCases(', 1)[0]
assert purge.index('txn.update(DakRepository.tableRecords') < purge.index('txn.delete(tableCases')
with db:
    db.execute('UPDATE dak_records SET case_id=NULL WHERE case_id=?', (1,))
    db.execute('DELETE FROM cases WHERE id=?', (1,))
assert db.execute('SELECT case_id FROM dak_records').fetchone()[0] is None
assert db.execute('SELECT count(*) FROM dak_attachments').fetchone()[0] == 1
# DAK deletion explicitly removes children and enqueues ciphertext deletion
# within one transaction. A failure rolls all three operations back.
db.execute('CREATE TABLE attachment_file_journal(id INTEGER PRIMARY KEY, file_path TEXT, storage_kind TEXT)')
db.commit()
try:
    with db:
        db.execute("INSERT INTO attachment_file_journal(file_path,storage_kind) SELECT file_path,storage_kind FROM dak_attachments WHERE dak_id=?", (1,))
        db.execute('DELETE FROM dak_attachments WHERE dak_id=?', (1,))
        db.execute('DELETE FROM dak_records WHERE id=?', (1,))
        raise RuntimeError('simulated audit/storage failure')
except RuntimeError:
    pass
assert db.execute('SELECT count(*) FROM dak_records').fetchone()[0] == 1
assert db.execute('SELECT count(*) FROM dak_attachments').fetchone()[0] == 1
assert db.execute('SELECT count(*) FROM attachment_file_journal').fetchone()[0] == 0
with db:
    db.execute("INSERT INTO attachment_file_journal(file_path,storage_kind) SELECT file_path,storage_kind FROM dak_attachments WHERE dak_id=?", (1,))
    db.execute('DELETE FROM dak_attachments WHERE dak_id=?', (1,))
    db.execute('DELETE FROM dak_records WHERE id=?', (1,))
assert db.execute('SELECT count(*) FROM dak_attachments').fetchone()[0] == 0
assert db.execute('SELECT file_path FROM attachment_file_journal').fetchone()[0] == 'private/vault/a'
db.close()
print('DAK migration, rollback, ownership, sequence and FK-on/off lifecycle checks passed.')
