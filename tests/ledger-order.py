"""Exercise the checkpoint SQL without a macOS SDK."""
import sqlite3
from pathlib import Path
source = (Path(__file__).resolve().parents[1] / 'Ledger.swift').read_text().split('    func writeSteps(', 1)[1].split('    func read()', 1)[0]
patch = source.split('let sql="""')[1].split('"""')[0]
touch = source.split('sqlite3_prepare_v2(db,"')[1].split('"')[0]
for status, expected in [('received', 1), ('running', 3)]:
    db = sqlite3.connect(':memory:')
    db.executescript("CREATE TABLE job(id,updated); INSERT INTO job VALUES('a',1); CREATE TABLE step(job_id,step_id,ord,payload);")
    db.execute("INSERT INTO step VALUES('a','s',0,json_object('status',?))", (status,))
    if source.index(touch) < source.index(patch):
        db.execute(touch, (3, 'a'))
    change = db.execute(patch, ('{}', 'a', 's', 0, 1))
    if change.rowcount and source.index(touch) > source.index(patch):
        db.execute(touch, (3, 'a'))
    assert db.execute('SELECT updated FROM job').fetchone()[0] == expected
    db.close()

# A streamed write bumps the sorting column without rewriting the metadata blob.
import json
import re
full_source = (Path(__file__).resolve().parents[1] / 'Ledger.swift').read_text()
query = re.search(r'"(SELECT [^"]+ FROM job ORDER BY updated DESC)"', full_source).group(1)
with sqlite3.connect(':memory:') as db:
    db.execute('CREATE TABLE job(id,updated,payload)')
    db.execute("INSERT INTO job VALUES('a',1,?)", (json.dumps({'updated':1}),))
    db.execute(touch, (3,'a'))
    row = db.execute(query).fetchone()
    assert json.loads(row[1])['updated'] == 1
    assert len(row) == 3 and row[2] == 3
