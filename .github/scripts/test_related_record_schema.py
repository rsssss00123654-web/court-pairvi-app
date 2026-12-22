"""Fresh and recovered related records share identical fields and constraints."""
import re
import sqlite3
from pathlib import Path

root = Path(__file__).resolve().parents[2]
source = (root / 'app/lib/database/related_record_schema.dart').read_text()
helper = (root / 'app/lib/database/database_helper.dart').read_text()
tables = dict(re.findall(r"static const String (table\w+) = '([^']+)';", helper))
statements = re.findall(r"CREATE TABLE \$ifMissing\$\{DatabaseHelper\.(table\w+)\} \((.*?)\n      \)", source, re.S)
assert len(statements) == 4
assert '_RelatedRecordSchema.create(db, recovery: false)' in helper
assert '_RelatedRecordSchema.create(db, recovery: true)' in helper
with sqlite3.connect(':memory:') as fresh, sqlite3.connect(':memory:') as recovered:
    for name, specification in statements:
        table = tables[name]
        fresh.execute(f"CREATE TABLE {table} (" + specification.replace('$requiredDefault', '') + ')')
        recovery_sql = f"CREATE TABLE IF NOT EXISTS {table} (" + specification.replace('$requiredDefault', " DEFAULT ''") + ')'
        recovered.execute(recovery_sql)
        recovered.execute(recovery_sql)  # idempotent
        a = fresh.execute(f'PRAGMA table_info({table})').fetchall()
        b = recovered.execute(f'PRAGMA table_info({table})').fetchall()
        assert [row[:4] + row[5:] for row in a] == [row[:4] + row[5:] for row in b]
        required = {row[1] for row in a if row[4] != next(x[4] for x in b if x[1] == row[1])}
        expected = {'hearing_history': {'hearing_date','stage','order_note'},
                    'witnesses': {'name','role'}, 'accused': {'name'},
                    'case_attachments': {'file_name','file_path'}}
        assert required == expected[table], (table, required)
print('Related record schema parity passed.')

# Validate real case search SQL nesting with all supported digit alphabets.
core = (root / 'app/lib/utils/smart_parser_core.dart').read_text()
alphabets = re.search(r'digitAlphabets\s*=\s*\[(.*?)\]', core, re.S).group(1)
alphabets = re.findall(r"'([^']+)'", alphabets)
assert len(alphabets) == 4 and all(len(x) == 10 for x in alphabets)
expr = "lower(" + " || char(31) || ".join(["COALESCE(?, '')"] * 9) + ")"
for character in [' ', '\u200b', '\u200c', '\u200d']:
    expr = f"replace({expr}, '{character}', '')"
for code in [9, 10, 13]:
    expr = f"replace({expr}, char({code}), '')"
for alphabet in alphabets:
    for digit, character in enumerate(alphabet):
        expr = f"replace({expr}, '{character}', '{digit}')"
with sqlite3.connect(':memory:') as db:
    assert db.execute('SELECT instr(' + expr + ', ?)',
                      ['१٢۳４'] + [''] * 8 + ['1234']).fetchone() == (1,)
print('Mixed-script SQLite search passed.')
