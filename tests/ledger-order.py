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

migration = full_source.split('private func migrateEmbeddedSteps()',1)[1].split('deinit',1)[0]
scan, move = re.findall(r'let (?:sql|migrate)="""(.*?)"""', migration, re.S)
db = sqlite3.connect(':memory:')
db.executescript('CREATE TABLE job(id,updated,payload);CREATE TABLE step(job_id,step_id,ord,payload);')
assert not db.execute(scan).fetchall()
db.execute("INSERT INTO job VALUES('current',1,?)",(json.dumps({'steps':[]}),))
assert not db.execute(scan).fetchall()
steps = [{'id':'ABC','field':2},{'id':'DEF','field':1}]
db.execute("INSERT INTO job VALUES('old',1,?)",(json.dumps({'steps':steps,'future':7}),))
assert [row[0] for row in db.execute(scan)] == ['old']
db.executescript('BEGIN IMMEDIATE;'+move)
assert not db.execute(scan).fetchall()
assert [json.loads(row[0]) for row in db.execute('SELECT payload FROM step ORDER BY ord')] == steps
assert json.loads(db.execute("SELECT payload FROM job WHERE id='old'").fetchone()[0]) == {'steps':[],'future':7}
db.close()
assert migration.index('guard needsMigration else') < migration.index('let migrate=')

step_sql = re.search(r'"(SELECT step_id,payload FROM step WHERE job_id=\? ORDER BY ord ASC)"',full_source).group(1)
db = sqlite3.connect(':memory:')
db.executescript('CREATE TABLE step(job_id,step_id,ord,payload);CREATE INDEX idx_step_job ON step(job_id,ord);')
db.executemany('INSERT INTO step VALUES(?,?,?,?)', [('a','two',1,'2'),('b','third',0,'3'),('a','one',0,'1')])
cursor=db.cursor()
for key,order in [('a',['one','two']),('b',['third']),('none',[]),('a',['one','two'])]:
    assert [row[0] for row in cursor.execute(step_sql,(key,))] == order
db.close()

upsert_sql = re.search(r'"(INSERT OR REPLACE INTO step\(job_id,step_id,ord,payload\) VALUES[^"]+)"',full_source).group(1)
db = sqlite3.connect(':memory:')
db.execute('CREATE TABLE step(job_id,step_id,ord,payload,PRIMARY KEY(job_id,step_id))')
db.executemany(upsert_sql,[('a','one',0,b'first'),('a','two',1,b'sibling')])
db.execute(upsert_sql,('a','one',0,b'new'))
db.execute('SAVEPOINT write_job')
db.execute(upsert_sql,('a','two',1,b'wrong'))
db.execute('ROLLBACK TO SAVEPOINT write_job')
db.execute('RELEASE SAVEPOINT write_job')
assert db.execute(step_sql,('a',)).fetchall()==[('one',b'new'),('two',b'sibling')]
db.close()

# UUID.uuidString uses uppercase even when the embedded JSON used lowercase.
with sqlite3.connect(':memory:') as db:
    db.executescript('CREATE TABLE job(id,updated,payload); CREATE TABLE step(job_id,step_id,ord,payload,PRIMARY KEY(job_id,step_id));')
    key='abcdefff-1111-4444-aaaa-bbbbbbbbbbbb'
    original={'id':key,'future':17}
    db.execute('INSERT INTO job VALUES(?,?,?)',('legacy',1,json.dumps({'steps':[original]})))
    db.executescript('BEGIN IMMEDIATE;'+move)
    row=db.execute('SELECT step_id,payload FROM step').fetchone()
    assert row[0]==key.upper(),row[0]
    assert json.loads(row[1])==original

# A workspace save can carry metadata older than the last streamed checkpoint.
save_job = re.search(r'"(INSERT (?:OR REPLACE )?INTO job [^"]+)"', full_source).group(1)
with sqlite3.connect(':memory:') as db:
    db.execute('CREATE TABLE job(id TEXT PRIMARY KEY, updated REAL NOT NULL, payload BLOB NOT NULL)')
    db.executemany(save_job,[('a',1,b'original'),('b',2,b'other')])
    db.execute(touch,(3,'a'))
    db.execute(save_job,('a',1,b'renamed'))
    assert db.execute(query).fetchall()==[('a',b'renamed',3),('b',b'other',2)]
    db.execute(save_job,('a',4,b'next'))
    assert db.execute(query).fetchone()==('a',b'next',4)

# A failed terminal save only needs the original rows it might replace.
previous_sql=re.search(r'"(SELECT step_id,payload FROM step WHERE job_id=\? AND step_id=\?)"',full_source).group(1)
with sqlite3.connect(':memory:') as db:
    db.execute('CREATE TABLE step(job_id,step_id,ord,payload,PRIMARY KEY(job_id,step_id))')
    db.executemany(upsert_sql,(('job',str(i),i,b'body') for i in range(4000)))
    db.execute(upsert_sql,('other','99',0,b'unrelated'))
    for sid in ('99','0','3999'):
        assert db.execute(previous_sql,('job',sid)).fetchall()==[(sid,b'body')]
    assert db.execute(previous_sql,('job','missing')).fetchall()==[]
    plan=db.execute('EXPLAIN QUERY PLAN '+previous_sql,('job','99')).fetchall()
    assert any('SEARCH' in row[-1] and 'step_id=?' in row[-1] for row in plan),plan
