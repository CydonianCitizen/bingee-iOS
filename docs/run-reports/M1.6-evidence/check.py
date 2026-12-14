from pathlib import Path as P
import hashlib,json
def check(p,items):
 bad=[]
 for s,f in items:
  a=p/f
  if not a.is_file() or hashlib.sha256(a.read_bytes()).hexdigest()!=s:bad.append(f)
 print(p,len(items),bad)
p=P('ios-bootstrap-v2')
check(p,[(x['sha256'],x['path']) for x in json.load(open(p/'MANIFEST.json'))['files']])
for f in [*P('conformance-runs').rglob('*SHA256SUMS'),*P('/private/tmp/b16').glob('m1*/*/SHA256SUMS'),p/'backup/reference/SHA256SUMS',*P('conformance-runs/M1').glob('*.sha256')]:
 print(f)
 check(P('.') if 'SOURCE' in f.name else f.parent,[l.split(None,1) for l in f.read_text().splitlines() if l.strip() and not l.startswith('#')])
