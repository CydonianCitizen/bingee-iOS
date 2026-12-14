from pathlib import Path
import hashlib,subprocess
r=Path('docs/run-reports')
def load(p):
 lines=p.read_text().splitlines()
 d={k:h for h,k in (l.split('  ',1) for l in lines)}
 assert len(d)==len(lines)
 return d
def sha(x):return hashlib.sha256(x).hexdigest()
def git(rev):
 return {p:sha(subprocess.check_output(['git','show',rev+':'+p])) for p in subprocess.check_output(['git','ls-tree','-r','--name-only',rev,'Bingee','BingeeTests','BingeeWidgets','BingeeUITests','Bingee.xcodeproj','Config']).decode().splitlines()}
def diff(a,b):
 return sorted(k for k in set(a)|set(b) if a.get(k)!=b.get(k))
old=git('9b65d0d')
head=git('HEAD')
last=None
for i in range(5):
 d=r/f'M1_REMEDIATION_R{i}-evidence'
 for f in sorted(d.glob('*SUMS')):
  if f.name=='SHA256SUMS':continue
  m=load(f)
  print(f,len(m),'different from 9b65d0d',len(diff(old,m)), 'different from HEAD',len(diff(head,m)))
  if last:print('delta',diff(last,m))
  last=m
print('current',diff(last,{k:sha(Path(k).read_bytes()) for k in last}))
