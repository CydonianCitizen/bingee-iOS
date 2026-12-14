from pathlib import Path
import sqlite3, tempfile, re, shutil
root=Path("docs/run-reports")
a=(root/"M1.6-evidence/sql.py").read_text()
b=(root/"M1_REMEDIATION_R2-evidence/probe.py").read_text()
a=a[:a.index("for sql in ['update media set runtime_minutes")]
a=a.replace("db=sqlite3.connect", "orig=sqlite3.connect(Path(__file__).with_name('current.sqlite'));copy=sqlite3.connect(path);orig.backup(copy);copy.close();orig.close()\ndb=sqlite3.connect")
a=a[:a.index('db.executescript(pathlib')]+a[a.index('db.executescript("""'):]
a=a.replace('insert into media(kind,title','BEGIN;\ninsert into media(kind,title').replace('0);\n""")','0);\nCOMMIT;\n""")')
exec(a)
print(q('select * from grdb_migrations').fetchall())
for sql,idx in re.findall(r'\("((?:DELETE|SELECT).*?)", "(release_events_\w+)"\)',Path('BingeeTests/Persistence/ReleaseEventIndexR3Tests.swift').read_text()):
 lines=[r[-1] for r in q("explain query plan "+sql) if 'release_events' in r[-1]]
 print(sql,lines)
 assert lines and all('SEARCH' in s for s in lines) and any(idx in s for s in lines)
exec(b[b.index("reader.close()"):])
db.close()
