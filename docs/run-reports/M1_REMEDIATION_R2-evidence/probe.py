from pathlib import Path
src=Path('docs/run-reports/M1.6-evidence/sql.py').read_text()
ddl=Path('Bingee/Data/Persistence/PortableSchema.swift').read_text().split('"""')[3]
src=src[:src.index("for sql in ['update media set runtime_minutes")]
src=src.replace('insert into media(kind,title',ddl+'\nBEGIN;\ninsert into media(kind,title').replace('0);\n""")','0);\nCOMMIT;\n""")')
exec(src)
reader.close()
db.executescript("""
BEGIN;
insert into media(kind,title) values('SERIES',x'43');
insert into media_aliases values('TMDB','SERIES',7,3);
insert into retained_media values(3,2,'METADATA_ONLY');
COMMIT;
""")
baseline=list(db.iterdump())
for sql in [
 "update media set runtime_minutes=null",
 "update media set runtime_minutes=55 where id=1",
 "update media set runtime_minutes=55 where id=3",
 "delete from media_aliases",
 "update media_aliases set media_id=3 where media_id=1",
 "update media_aliases set kind='MOVIE' where media_id=1",
 "insert into media(kind,title) values('MOVIE',x'41')",
 "insert into media(kind,title,runtime_minutes) values('SERIES',x'41',45);insert into media_aliases values('TMDB','SERIES',8,4)",
 "insert into retained_media values(1,1,'METADATA_ONLY')",
 "delete from retained_media where media_id=1",
 "delete from retained_media where media_id=3",
 "update retained_media set reason='METADATA_ONLY' where media_id=1",
 "update retained_media set media_id=2 where media_id=3",
 "update episodes set season_id=2",
 "update seasons set media_id=3",
 "update release_events set media_id=3",
 "update seasons set position=-1",
 "update episodes set position=0",
 "update seasons set declared_count=null,is_known_empty=1",
 "delete from media_requirements",
 "insert or replace into media_requirements values(1,9223372036854775807,null)"
]:
 try: db.executescript('BEGIN;'+sql+';COMMIT;')
 except sqlite3.IntegrityError as e:
  if db.in_transaction: q('rollback')
  print('rejected',sql,e)
 else: raise AssertionError(sql)
 assert list(db.iterdump())==baseline
db.executescript("""begin;
delete from media_aliases where media_id=3;
insert into media_aliases values('TMDB','SERIES',7,3);
commit;""")
assert list(db.iterdump())==baseline
assert q('select media_id,alias_id,runtime_reason from media_requirements order by media_id').fetchall()==[(1,2**63-1,'POSITIVE_SERIES_RUNTIME'),(2,2**63-1,None),(3,7,None)]
q('delete from media')
for table in ['media','media_requirements','media_aliases','retained_media','seasons','episodes','release_events','episode_viewing','favorites','ratings']:
 assert q('select * from '+table).fetchall()==[]
assert q('pragma foreign_key_check').fetchall()==[] and q('pragma integrity_check').fetchall()==[('ok',)]
print('compound alias replacement, identity, cascade and integrity passed')
