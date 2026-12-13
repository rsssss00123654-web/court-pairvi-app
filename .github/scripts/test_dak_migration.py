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
backup = (ROOT / 'app/lib/utils/full_backup.dart').read_text(encoding='utf-8')
sql = [re.search(rf"static const {name} = '''(.*?)''';", source, re.S).group(1)
       for name in ('createRecordsSql', 'createAttachmentsSql', 'createSequencesSql')]
watermark_sql = re.search(
    r"static const restoreAuditedRecordIdWatermarksSql = '''(.*?)''';", helper, re.S
).group(1)
assert helper.count('await DakRepository.createSchema(db);') == 2
assert int(re.search(r'_dbVersion\s*=\s*(\d+)', helper).group(1)) >= 19
assert backup.index('await DatabaseHelper.restoreAuditedRecordIdWatermarks(txn);') > backup.index('await txn.insert(table, row);')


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


def restore_database():
    restored = sqlite3.connect(':memory:')
    restored.execute('PRAGMA foreign_keys=OFF')
    # These tables need only their production AUTOINCREMENT identity shape to
    # test backup/restore allocation; the DAK tables use the complete shipped SQL.
    for table in ('cases', 'witnesses', 'case_attachments', 'pairvi_tasks',
                  'hearing_history', 'case_drafts', 'gd_reports'):
        restored.execute(f'CREATE TABLE {table}(id INTEGER PRIMARY KEY AUTOINCREMENT)')
    for statement in sql:
        restored.execute(statement)
    restored.execute('''CREATE TABLE audit_events(
        id INTEGER PRIMARY KEY, event_type TEXT, entity_type TEXT, entity_id TEXT)''')
    restored.commit()
    return restored


def restore_id_watermarks(restored):
    # Execute the production watermark query and the same transactional
    # update-or-insert used by DatabaseHelper.restoreAuditedRecordIdWatermarks.
    for table, watermark in restored.execute(watermark_sql).fetchall():
        if not watermark:
            continue
        changed = restored.execute(
            'UPDATE sqlite_sequence SET seq=? WHERE name=?', (watermark, table)
        ).rowcount
        if not changed:
            restored.execute(
                'INSERT INTO sqlite_sequence(name,seq) VALUES(?,?)',
                (table, watermark),
            )


def add_identity_row(database, table, serial_number):
    if table == 'dak_records':
        dak_values = (f'DAK/2026/{serial_number:06d}', *values[1:6], None, *values[7:])
        return database.execute(insert_record, dak_values).lastrowid
    return database.execute(f'INSERT INTO {table} DEFAULT VALUES').lastrowid


def add_audit(database, event_type, entity_type, entity_id):
    database.execute(
        'INSERT INTO audit_events(event_type,entity_type,entity_id) VALUES(?,?,?)',
        (event_type, entity_type, entity_id),
    )


identities = {
    'cases': ('case', 'case.created', 'case.purged'),
    'witnesses': ('witness', 'witness.created', 'witness.purged'),
    'case_attachments': ('attachment', 'attachment.created', 'attachment.deleted'),
    'pairvi_tasks': ('task', 'task.created', 'task.deleted'),
    'hearing_history': ('hearing', 'hearing.created', None),
    'case_drafts': ('case_draft', 'case_draft.created', 'case_draft.activated'),
    'dak_records': ('dak', 'dak.created', 'dak.deleted'),
}

# Back up, restore and create again after deleting each table's highest ID,
# then repeat with every row deleted. Different maxima prove that case, DAK
# and child record histories cannot inflate or inherit each other's IDs.
for delete_all in (False, True):
    original = restore_database()
    highest_ids = {}
    for highest, (table, (entity, created, deleted)) in enumerate(identities.items(), start=3):
        highest_ids[table] = highest
        for number in range(1, highest + 1):
            identifier = add_identity_row(original, table, number)
            assert identifier == number
            add_audit(original, created, entity, str(identifier))
        deleted_ids = range(1, highest + 1) if delete_all else (highest,)
        for identifier in deleted_ids:
            original.execute(f'DELETE FROM {table} WHERE id=?', (identifier,))
            if deleted:
                add_audit(original, deleted, entity, str(identifier))
        # Even signed history must use canonical numeric IDs for this mapping.
        for malformed in ('99x', '-1', '0', '099', '4.0', '9223372036854775808', None):
            add_audit(original, created, entity, malformed)
    original.execute('INSERT INTO dak_sequences VALUES(2026,?)',
                     (highest_ids['dak_records'] + 1,))
    for decoy in [('dak.created', 'case', '9000'), ('case.created', 'dak', '8000'),
                  ('attachment.staged_discarded', 'attachment', '7000'),
                  ('task.unrecognized', 'task', '6000'), ('case.created', 'witness', '5000')]:
        add_audit(original, *decoy)
    original.commit()
    snapshots = {}
    for table in (*identities, 'dak_sequences', 'audit_events'):
        cursor = original.execute(f'SELECT * FROM {table}')
        snapshots[table] = ([column[0] for column in cursor.description], cursor.fetchall())

    restored = restore_database()

    def restore_snapshot(*, fail_after_watermark=False):
        with restored:
            for table, (columns, rows) in snapshots.items():
                placeholders = ','.join('?' for _ in columns)
                restored.executemany(
                    f'INSERT INTO {table}({",".join(columns)}) VALUES({placeholders})', rows
                )
            restore_id_watermarks(restored)
            if fail_after_watermark:
                raise RuntimeError('simulated post-restore integrity failure')

    try:
        restore_snapshot(fail_after_watermark=True)
    except RuntimeError:
        pass
    for table in identities:
        assert restored.execute(f'SELECT count(*) FROM {table}').fetchone()[0] == 0
    assert restored.execute('SELECT count(*) FROM audit_events').fetchone()[0] == 0
    assert restored.execute('SELECT * FROM sqlite_sequence').fetchall() == []
    restore_snapshot()
    for table, (entity, _, _) in identities.items():
        highest = highest_ids[table]
        assert restored.execute('SELECT seq FROM sqlite_sequence WHERE name=?', (table,)).fetchone()[0] == highest
        with restored:
            new_id = add_identity_row(restored, table, highest + 1)
        assert new_id == highest + 1
        assert restored.execute(
            'SELECT count(*) FROM audit_events WHERE entity_type=? AND entity_id=?', (entity, str(new_id))
        ).fetchone()[0] == 0  # no previous record's audit appears for the new ID
        restored.execute('UPDATE sqlite_sequence SET seq=? WHERE name=?', (highest + 10, table))
    restore_id_watermarks(restored)
    restore_id_watermarks(restored)  # retries cannot lower higher existing marks
    for table, highest in highest_ids.items():
        assert restored.execute('SELECT seq FROM sqlite_sequence WHERE name=?', (table,)).fetchone()[0] == highest + 10
    original.close()
    restored.close()

# Group/checklist events own parent IDs, never child IDs. Vault staging events
# cannot reserve case-attachment IDs, even if their entity ID resembles one.
db = restore_database()
add_audit(db, 'witnesses.replaced', 'witness_group', '12')
add_audit(db, 'accused.replaced', 'accused_group', '15')
add_audit(db, 'case_checklist.item_added', 'case', '17')
add_audit(db, 'dak.attachment_deleted', 'dak', '22')
add_audit(db, 'attachment.staged_renamed', 'attachment', '99')
restore_id_watermarks(db)
assert dict(db.execute('SELECT name,seq FROM sqlite_sequence')) == {'cases': 17, 'dak_records': 22}
db.close()

# Legacy backups without matching history retain only known current IDs; they
# do not invent deleted IDs or manufacture an audit chain.
db = restore_database()
restore_id_watermarks(db)
assert db.execute('SELECT * FROM sqlite_sequence').fetchall() == []
for table in identities:
    add_identity_row(db, table, 1)
restore_id_watermarks(db)
assert set(db.execute('SELECT seq FROM sqlite_sequence')) == {(1,)}
assert db.execute('SELECT count(*) FROM audit_events').fetchone()[0] == 0
db.close()
print('DAK migration, ownership, FK-on/off lifecycle and audited restore ID rollback checks passed.')

# Dashboard shortcuts and exported lists must agree on active correspondence.
db = legacy_database()
db.execute(sql[0])
for index, status in enumerate(('received', 'pending', 'actionCompleted', 'disposed', 'received')):
    row = list(values)
    row[0] = f'DAK/2026/{index+1:06d}'
    row[3] = status
    row[5] = '2026-12-21' if index == 4 else '2026-12-20'
    db.execute(insert_record, row)
# Extract the named dashboard statement, not the first SELECT COUNT
# (the separate GD reconciliation statement also counts DAK records).
summary = re.search(r"static const summarySql = '''(.*?)''';", source, re.S).group(1)
assert 'db.rawQuery(summarySql, [day, day])' in source
active = re.search(r"""if \(openOnly\) where.add\("([^"]+)"\)""", source).group(1)
counts = db.execute(summary, ('2026-12-12', '2026-12-20')).fetchone()
assert counts == (5, 5, 3, 2, 1)
assert db.execute(f'SELECT COUNT(*) FROM dak_records WHERE {active}').fetchone()[0] == counts[2]
due = db.execute(f'SELECT status FROM dak_records WHERE {active} AND due_date = ?',
                 ('2026-12-20',)).fetchall()
assert len(due) == counts[3] and set(due) == {('received',), ('pending',)}
db.close()
print('DAK dashboard and active due-date filters agree.')
