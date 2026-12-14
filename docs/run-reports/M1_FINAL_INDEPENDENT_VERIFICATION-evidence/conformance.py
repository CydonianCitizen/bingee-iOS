from pathlib import Path
import json,hashlib,sys
t=Path(__file__).parent
for c in sys.argv[1:]:
 d=t/('out-'+c)
 for p in ['minimal','full']:
  for r,f in zip('ABCD',[f'conf-a-{p}-ios-reexport',f'ios-origin-{p}-v3',f'conf-c-android-origin-{p}-after-ios',f'conf-d-{p}-after-swift']):
   b=(d/f'CONF-{r}'/(f+'.json')).read_bytes()
   print(c,r,p,len(b),hashlib.sha256(b).hexdigest())
 for r in 'EF':
  for f in (d/f'CONF-{r}').glob('conf-*.json'):
   rows=json.loads(f.read_text())
   print(c,f.name,len(rows),list(rows[0]))
 for f in (d/'CONF-A').glob('*verification.json'):
  rec=json.loads(f.read_text())
  print(f.name,rec.get('keychainStatus'),rec.get('keychainTestNamespaceVerified'))
