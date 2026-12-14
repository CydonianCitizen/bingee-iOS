import sqlite3,pathlib,tempfile
print(sqlite3.sqlite_version)
p=tempfile.TemporaryDirectory()
path=p.name+'/db'
db=sqlite3.connect(path,isolation_level=None)
q=db.execute
q('pragma foreign_keys=on')
q('pragma journal_mode=wal')
db.executescript(pathlib.Path("Bingee/Data/Persistence/PortableSchema.swift").read_text().split('"""')[1])
db.executescript("""
insert into media(kind,title,runtime_minutes) values('SERIES',x'6500cc81',45),('MOVIE',x'c3a9',null);
insert into media_aliases values('TMDB','SERIES',9223372036854775807,1),('TMDB','MOVIE',9223372036854775807,2);
insert into retained_media values(1,3,'POSITIVE_SERIES_RUNTIME');
insert into library_membership values(1,-1,999999999);
insert into favorites values(1,null,null);
insert into ratings values(1,10,-1,999999999,0,0);
insert into seasons(media_id,external_id,position) values(1,1,0);
insert into episodes(season_id,external_id,position,title) values(1,1,1,x'');
insert into episode_viewing values(1,0,1);
insert into release_events(media_id,season_id,episode_id,event_type,event_day) values(1,1,1,'EPISODE_AIRING',0);
""")
for sql in ["update favorites set added_ns=1","update ratings set updated_s=-2","update media set kind='MOVIE' where id=1","update seasons set declared_count=0,is_known_empty=1","update release_events set season_id=null","update episodes set position=1.5","update media_aliases set media_id=2 where kind='SERIES'","insert into media_genres values(1,0,x'61',null,2)"]:
 try:q(sql)
 except sqlite3.IntegrityError as e: print('rejected',sql,e)
 else:raise AssertionError(sql)
q("delete from library_membership")
for t in ['favorites','ratings','episode_viewing','retained_media','media']:print(t,q('select * from '+t).fetchall())
before=list(db.iterdump())
reader=sqlite3.connect(path)
reader.execute('begin')
assert reader.execute('select count(*) from media').fetchone()==(2,)
q('begin immediate')
q('delete from media')
q("update portable_preferences set language='ITALIAN'")
q("insert into episodes(season_id,external_id,position,title) values(7,3,1,x'')")
assert reader.execute('select count(*) from media').fetchone()==(2,)
try:q('commit')
except sqlite3.IntegrityError:q('rollback')
assert list(db.iterdump())==before
print('rollback identical')
for t in ['episodes','seasons','media']:
 print(t,[r[-1] for r in q('explain query plan delete from '+t+' where id=1') if 'release_events' in r[-1]])
for sql in ['update media set runtime_minutes=null','delete from media_aliases','update media set title=x\'ff\'']:
 q(sql)
 print('accepted',sql,q('pragma foreign_key_check').fetchall())
