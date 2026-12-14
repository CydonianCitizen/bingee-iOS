import ast,sqlite3
from pathlib import Path
src=Path('docs/run-reports/verify-m1-persistence.py').read_text()
fn=next(x for x in ast.parse(src).body if getattr(x,'name','')=='verify')
db=sqlite3.connect(':memory:')
origin=sqlite3.connect(Path(__file__).with_name('current.sqlite'))
origin.backup(db)
origin.close()
db.execute("PRAGMA foreign_keys=ON")
seed=ast.literal_eval(fn.body[1].value.args[0])
db.executescript("BEGIN;"+seed+"INSERT INTO media_aliases VALUES ('TMDB','SERIES',3,3); COMMIT;")
assert db.execute('pragma foreign_key_check').fetchall()==[]
invalid=ast.literal_eval(fn.body[2].value)
before=list(db.iterdump())
for sql in invalid:
 try:db.executescript("BEGIN;"+sql+";COMMIT;")
 except sqlite3.IntegrityError:
  db.rollback()
  assert list(db.iterdump())==before
 else:raise AssertionError(sql)
print('unchanged after',len(invalid),'rejections')
db.execute("DELETE FROM library_membership WHERE media_id=2")
db.commit()
for table,count in [('favorites',1),('ratings',1),('series_completion',1),('episode_viewing',1),('retained_media',2),('abandoned_series',0)]:
 assert db.execute('SELECT count(*) FROM '+table).fetchone()==(count,)
 print(table,count)
db.close()
