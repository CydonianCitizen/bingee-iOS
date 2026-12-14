from pathlib import Path
import runpy,tarfile,hashlib
t=Path(__file__).parent
manifest={name:h for h,name in (r.split('  ',1) for r in (t/'source').read_text().splitlines())}
with tarfile.open(t/'handoff.tar.gz') as data:
 assert len(manifest)==len(data.getnames()) and set(manifest)==set(data.getnames())
 for path,h in manifest.items():assert hashlib.sha256(data.extractfile(path).read()).hexdigest()==h
 print(len(manifest),'tar entries verified')
verify=runpy.run_path('conformance-runs/M1/final-verification/verify-m15.py')
for n in ('android-to-ios','android-to-ios-corrected','ios-to-android'):
 d=verify['read_package']('m1-conformance-'+n+'.zip',n)
 if n.startswith('android'):print([k for k in d if 'fail' in k.lower() or 'patch' in k.lower()][:10])
