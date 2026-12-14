from pathlib import Path
import json,re,hashlib,shutil
t=Path(__file__).parent
e=Path('docs/run-reports/M1_REMEDIATION_R5-evidence')
for log in sorted(t.glob('*.log')):
 if log.stem in ('probe',): continue
 lines=log.read_text(errors='replace').splitlines()
 print(log.name,hashlib.sha256(log.read_bytes()).hexdigest())
 for l in lines:
  if re.search('warning:|: error:|vnode unlinked|invalidated open|^\\*\\* ',l,re.I):print(l[:400])
  if 'operationalPerformance' in l and 'passed after' in l or 'originalIA01' in l and 'passed after' in l:print(l)
 for diag in ['vnode unlinked','invalidated open','warning:','recorded an issue','XPCSession','-1009','no debugger version','Launch screens will soon be required','Failed to send CA Event','Ignoring failure to get hierarchy']:
  print(diag,sum(diag.lower() in l.lower() for l in lines),end=' |')
 print()
 for module in ('Bingee','BingeeWidgets','BingeeTests'):
  for l in lines:
   if '-module-name '+module+' ' in l and ' -O' in l:
    print(module,re.findall(' -O\\w* ',l),re.findall('-target [^ ]+',l)[:1]); break
 f=log.with_suffix('.json')
 if f.exists():
  shutil.copy(f,e)
  r=json.loads(f.read_text())
  print(r['result'],r['devicesAndConfigurations'][0]['passedTests'],r['devicesAndConfigurations'][0]['failedTests'],r['devicesAndConfigurations'][0]['skippedTests'])
  if log.stem.startswith('trace'):
   start=next((i for i,l in enumerate(lines) if 'Test Suite' in l or 'Test run started' in l),0)
   lines=lines[:2]+lines[start:]
  (e/log.name).write_text('\n'.join(l.rstrip() for l in lines)+'\n')
for c in ['Debug','Release']:
 if not (t/(c+'.compare')).exists():continue
 shutil.copy(t/(c+'.compare'),e)
 for r in 'ABCDEF':
  for f in (t/('out-'+c)/('CONF-'+r)).glob('*.json'):
   orig=e.parent/'M1_FINAL_INDEPENDENT_VERIFICATION-evidence'/c/f.parent.name/f.name
   if orig.exists() and f.name!='ios-runtime.json':
    dest=e/c/f.parent.name
    dest.mkdir(exist_ok=True,parents=True)
    shutil.copy(f,dest)
    print(c,r,f.name,hashlib.sha256(f.read_bytes()).hexdigest(),f.read_bytes()==orig.read_bytes())
