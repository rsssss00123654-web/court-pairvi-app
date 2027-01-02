#!/usr/bin/env python3
"""Run shipped GD SQL against SQLite: migration, snapshots and finalization.

Android SQLCipher/vault bindings remain a device acceptance check. Fixtures
below are synthetic and include no document samples or personal information.
"""
from pathlib import Path
import json
import re
import sqlite3

ROOT = Path(__file__).resolve().parents[2]
gd = (ROOT / 'app/lib/database/gd_repository.dart').read_text(encoding='utf-8')
dak = (ROOT / 'app/lib/database/dak_repository.dart').read_text(encoding='utf-8')
helper = (ROOT / 'app/lib/database/database_helper.dart').read_text(encoding='utf-8')
backup = (ROOT / 'app/lib/utils/full_backup.dart').read_text(encoding='utf-8')


def sql(source, name):
    return re.search(rf"static const {name} = '''(.*?)''';", source, re.S).group(1)


reports_sql = sql(gd, 'createReportsSql')
items_sql = sql(gd, 'createItemsSql')
conflicts_sql = sql(gd, 'enteredSourceConflictsSql')
mark_sql = sql(gd, 'markEnteredSql')
void_sql = sql(gd, 'voidEnteredSql')
watermarks_sql = sql(helper, 'restoreAuditedRecordIdWatermarksSql')
information_definition = re.search(
    r'static const informationColumnDefinition\s*=\s*"([^"]+)";', dak
).group(1)
assert int(re.search(r'_dbVersion\s*=\s*(\d+)', helper).group(1)) >= 20
assert helper.count('await GdRepository.createSchema(db);') == 2
assert "DakRepository.informationColumnDefinition" in helper
assert 'validateGdBackupRows(rowsByTable)' in backup
assert backup.index('validateGdBackupRows(rowsByTable)') < backup.index('final staged = await helper.stageVaultBytes(')


def database(version=19):
    db = sqlite3.connect(':memory:')
    db.execute('PRAGMA foreign_keys=OFF')  # production's inherited setting
    for table in ('cases', 'witnesses', 'case_attachments', 'pairvi_tasks',
                  'hearing_history', 'case_drafts'):
        db.execute(f'CREATE TABLE {table}(id INTEGER PRIMARY KEY AUTOINCREMENT)')
    db.execute('''CREATE TABLE audit_events(id INTEGER PRIMARY KEY,
        event_type TEXT, entity_type TEXT, entity_id TEXT)''')
    dak_sql = sql(dak, 'createRecordsSql')
    if version == 19:
        dak_sql = re.sub(r'\s*information_text TEXT[^\n]+\n', '\n', dak_sql)
    db.execute(dak_sql)
    db.execute(sql(dak, 'createAttachmentsSql'))
    db.execute(sql(dak, 'createSequencesSql'))
    db.execute(f'PRAGMA user_version={version}')
    db.commit()
    return db


day = '2026-12-12'
time = '2026-12-12T10:00:00.000Z'
later = '2026-12-12T10:01:00.000Z'
body = '  परीक्षण सूचना।\n\nदूसरा अनुच्छेद।  '


def add_dak(db, serial=1):
    return db.execute('''INSERT INTO dak_records(serial_number,received_date,
      category,status,fields_json,created_at_utc,updated_at_utc)
      VALUES(?,?,'other','received','{}',?,?)''',
      (f'DAK/2026/{serial:06d}', day, time, time)).lastrowid


db = database()
add_dak(db)
db.commit()
try:
    db.execute('BEGIN')
    db.execute('ALTER TABLE dak_records ADD COLUMN information_text ' + information_definition)
    db.execute(reports_sql)
    db.execute('CREATE TABLE invalid syntax')
    db.execute('PRAGMA user_version=20')
except sqlite3.DatabaseError:
    db.rollback()
assert db.execute('PRAGMA user_version').fetchone()[0] == 19
assert 'information_text' not in [row[1] for row in db.execute('PRAGMA table_info(dak_records)')]
assert not db.execute("SELECT name FROM sqlite_master WHERE name='gd_reports'").fetchall()
assert db.execute('SELECT serial_number FROM dak_records').fetchone()[0] == 'DAK/2026/000001'


def migrate(db):
    with db:
        if 'information_text' not in [row[1] for row in db.execute('PRAGMA table_info(dak_records)')]:
            db.execute('ALTER TABLE dak_records ADD COLUMN information_text ' + information_definition)
        db.execute(reports_sql)
        db.execute(items_sql)
        db.execute('PRAGMA user_version=20')


migrate(db)
migrate(db)  # retry preserves data/schema
assert db.execute('PRAGMA user_version').fetchone()[0] == 20
assert db.execute('SELECT information_text FROM dak_records').fetchone()[0] == ''
db.execute('UPDATE dak_records SET information_text=? WHERE id=1', (body,))
assert db.execute('SELECT information_text FROM dak_records').fetchone()[0] == body
db.commit()
try:
    with db:
        db.execute('UPDATE dak_records SET information_text=?', ('x' * 20001,))
except sqlite3.IntegrityError:
    pass
else:
    raise AssertionError('oversized canonical information accepted')


def add_report(db, source_id=1, source_serial='DAK/2026/000001'):
    identifier = db.execute('''INSERT INTO gd_reports(report_date,range_from,
      range_to,status,body_text,revision,created_at_utc,updated_at_utc)
      VALUES(?,?,?,'draft',?,1,?,?)''', (day, day, day, body, time, time)).lastrowid
    db.execute('''INSERT INTO gd_report_items(report_id,dak_id,source_dak_id,
      source_serial,category,information_text,received_date,source_updated_at_utc,position)
      VALUES(?,?,?,?,'other',?,?,?,0)''',
      (identifier, source_id, source_id, source_serial, body, day, time))
    return identifier


class DuplicateSources(Exception):
    pass


def mark(db, identifier, acknowledgements=(), expected_time=time, revision=1):
    with db:
        conflicts = [row[0] for row in db.execute(conflicts_sql, (identifier, identifier))]
        if sorted(acknowledgements) != conflicts:
            raise DuplicateSources(conflicts)
        changed = db.execute(mark_sql,
            ('', None, later, json.dumps(conflicts), later, identifier, revision, expected_time)).rowcount
        if changed != 1:
            raise RuntimeError('stale report or already finalized')
        db.execute('INSERT INTO audit_events(event_type,entity_type,entity_id) VALUES(?,?,?)',
                   ('gd.entered', 'gd_report', str(identifier)))


first = add_report(db)
second = add_report(db)
db.commit()
assert list(db.execute(conflicts_sql, (second, second))) == []
mark(db, first)
for acknowledgements in ((), (999,), (first, first)):
    try:
        mark(db, second, acknowledgements)
    except DuplicateSources as error:
        assert error.args[0] == [first]
    else:
        raise AssertionError('unacknowledged or stale duplicate confirmation accepted')
assert db.execute('SELECT status FROM gd_reports WHERE id=?', (second,)).fetchone()[0] == 'draft'
mark(db, second, (first,))
assert db.execute('SELECT gd_number,entered_at_utc,body_text FROM gd_reports WHERE id=?', (second,)).fetchone() == ('', None, body)
try:
    mark(db, second, (first,), later, 2)
except RuntimeError:
    pass
else:
    raise AssertionError('same report finalized twice')

# Updating the source does not rewrite draft or entered source snapshots/body.
db.execute('UPDATE dak_records SET information_text=?,category=?,updated_at_utc=? WHERE id=1',
           ('नई सूचना', 'vehicleRelease', later))
assert {row[0] for row in db.execute('SELECT information_text FROM gd_report_items')} == {body}
assert {row[0] for row in db.execute('SELECT body_text FROM gd_reports')} == {body}
# Explicit unlink is required with FK actions off; original identity survives.
delete_source = dak.split('Future<void> deleteRecord(', 1)[1]
assert re.search(r'txn\.update\(\s*GdRepository.tableItems', delete_source).start() < delete_source.index('txn.delete(tableRecords')
with db:
    db.execute('UPDATE gd_report_items SET dak_id=NULL WHERE dak_id=1')
    db.execute('DELETE FROM dak_records WHERE id=1')
assert db.execute('SELECT dak_id,source_dak_id,source_serial,information_text FROM gd_report_items LIMIT 1').fetchone() == (None, 1, 'DAK/2026/000001', body)
assert [row[0] for row in db.execute(conflicts_sql, (second, second))] == [first]

# Voiding is a local status change with a required reason; historical text and
# entry metadata remain. A voided report no longer blocks pending candidates.
try:
    with db:
        db.execute(void_sql, ('', later, later, first, 2, later))
except sqlite3.IntegrityError:
    pass
else:
    raise AssertionError('void without reason accepted')
with db:
    assert db.execute(void_sql, ('गलत चिह्न सुधारा', later, later, first, 2, later)).rowcount == 1
assert db.execute('SELECT status,body_text FROM gd_reports WHERE id=?', (first,)).fetchone() == ('voided', body)
assert list(db.execute(conflicts_sql, (second, second))) == []
assert db.execute(void_sql, ('दोबारा', later, later, first, 2, later)).rowcount == 0
db.commit()

# A failed draft/items transaction leaves no partial report or item order.
before = db.execute('SELECT count(*) FROM gd_reports').fetchone()[0]
try:
    with db:
        identifier = add_report(db)
        db.execute('''INSERT INTO gd_report_items(report_id,source_dak_id,source_serial,
          category,information_text,received_date,source_updated_at_utc,position)
          VALUES(?,1,'DAK/2026/000001','other',?,?,?,0)''', (identifier, body, day, time))
except sqlite3.IntegrityError:
    pass
assert db.execute('SELECT count(*) FROM gd_reports').fetchone()[0] == before

# Restore retained history, including sources deleted before backup, and keep
# deleted GD draft IDs out of future report identities using the shipped query.
deleted = add_report(db)
db.execute('UPDATE gd_report_items SET dak_id=NULL WHERE report_id=?', (deleted,))
db.execute('INSERT INTO audit_events(event_type,entity_type,entity_id) VALUES(?,?,?)',
           ('gd.draft_deleted', 'gd_report', str(deleted)))
db.execute('DELETE FROM gd_report_items WHERE report_id=?', (deleted,))
db.execute('DELETE FROM gd_reports WHERE id=?', (deleted,))
db.commit()
snapshots = {}
for table in ('gd_reports', 'gd_report_items', 'audit_events'):
    cursor = db.execute(f'SELECT * FROM {table}')
    snapshots[table] = ([column[0] for column in cursor.description], cursor.fetchall())
restored = database(20)
migrate(restored)
with restored:
    for table, (columns, rows) in snapshots.items():
        restored.executemany(f'INSERT INTO {table}({",".join(columns)}) VALUES({",".join("?" for _ in columns)})', rows)
    for table, watermark in restored.execute(watermarks_sql).fetchall():
        if watermark <= 0:
            continue
        if not restored.execute('UPDATE sqlite_sequence SET seq=? WHERE name=?', (watermark, table)).rowcount:
            restored.execute('INSERT INTO sqlite_sequence(name,seq) VALUES(?,?)', (table, watermark))
assert restored.execute('PRAGMA foreign_key_check').fetchall() == []
assert restored.execute('SELECT body_text FROM gd_reports WHERE id=?', (second,)).fetchone()[0] == body
assert add_report(restored) > deleted
# Existing optimistic revision/time predicates reject stale entry attempts.
new_id = restored.execute('SELECT max(id) FROM gd_reports').fetchone()[0]
restored.execute('UPDATE gd_reports SET revision=2,updated_at_utc=? WHERE id=?', (later, new_id))
restored.commit()
assert restored.execute(mark_sql, ('', None, later, '[]', later, new_id, 1, time)).rowcount == 0
db.close()
restored.close()
print('GD migration, exact snapshots, duplicate finalization, void, rollback and restore ID checks passed.')

# Exercise the actual reconciliation SQL, independently of dashboard counts.
# One live DAK counts once even when multiple reports have been entered.
predicate = re.search(r'static const enteredGdExists = """(.*?)""";', dak, re.S).group(1)
reconciliation = re.search(r'static const reconciliationSql = """(.*?)""";', dak, re.S).group(1)
reconciliation = reconciliation.replace('$enteredGdExists', predicate)
assert 'txn.rawQuery(reconciliationSql, [day])' in dak
with database(20) as daily:
    migrate(daily)
    add_dak(daily)
    first = add_report(daily)
    second = add_report(daily)
    daily.commit()

    def counts():
        return daily.execute(reconciliation, (day,)).fetchone()

    assert counts() == (1, 0), 'Draft reports must not count as entered'
    mark(daily, first)
    assert counts() == (1, 1)
    mark(daily, second, (first,))
    assert counts() == (1, 1), 'A DAK in two entered reports must count once'
    assert daily.execute(reconciliation, ('2026-12-11',)).fetchone()[0] == 0
    assert daily.execute(f'SELECT id FROM dak_records WHERE {predicate}').fetchall() == [(1,)]

    # Void one report, then both. Only currently entered reports count.
    assert daily.execute(void_sql, ('test correction', later, later, first, 2, later)).rowcount == 1
    assert counts() == (1, 1)
    assert daily.execute(void_sql, ('test correction', later, later, second, 2, later)).rowcount == 1
    assert counts() == (1, 0)
    assert daily.execute(f'SELECT id FROM dak_records WHERE NOT ({predicate})').fetchall() == [(1,)]

    # Historical snapshots must not be mistaken for a current linked record.
    third = add_report(daily)
    mark(daily, third)
    daily.execute('UPDATE gd_report_items SET dak_id=NULL WHERE report_id=?', (third,))
    assert counts() == (1, 0), 'Unlinked historical snapshots do not count as live DAK'
daily.close()
print('DAK/GD reconciliation date, duplicate, void and live-link checks passed.')
