from pathlib import Path
import json,re,sys,hashlib
t=Path(__file__).parent
for f in sorted(t.glob('*.log')):
 log=f.read_text(errors='replace')
 s=f.with_suffix('.json')
 warnings=[l for l in log.splitlines() if 'warning:' in l]
 diagnostics=re.findall('vnode unlinked|invalidated open',log,re.I)
 print(f.stem,'warnings',len(warnings),'diagnostics',len(diagnostics),end=' ')
 if s.exists():
  row=json.loads(s.read_text())
  print(*(row.get(k) for k in ('result','totalTestCount','passedTests','failedTests','skippedTests','expectedFailures')))
  for line in log.splitlines():
   if 'passed after' in line and ('originalIA01' in line or 'operationalPerformance' in line or 'Test run with' in line):print(line)
 else: print([l.strip() for l in log.splitlines() if ' SUCCEEDED **' in l or ' FAILED **' in l])
for c in ('Debug','Release'):
 out=t/('out-'+c)
 for f in sorted(out.glob('CONF-[ABCD]/*.json')):
  if 'sqlite' in f.name:continue
  data=f.read_bytes()
  print(c,f.name,len(data),hashlib.sha256(data).hexdigest())
