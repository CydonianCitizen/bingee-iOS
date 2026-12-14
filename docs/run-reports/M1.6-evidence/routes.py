from pathlib import Path as P
import hashlib,json
s=P("conformance-runs/M1/ios-to-android")
a=next(P('/private/tmp/b16').glob('m1*corrected/android*'))
for x in ['minimal','full']:
 for group in [[P('ios-bootstrap-v2/backup/reference')/f'android-reference-{x}-v3.json',s/f'CONF-A/conf-a-{x}-ios-reexport.json',s/f'CONF-C/conf-c-android-origin-{x}-after-ios.json',a/f'CONF-C/conf-c-{x}-after-android.json',a/f'CONF-C/conf-c-{x}-repeat.json'],[s/f'CONF-B/ios-origin-{x}-v3.json',a/f'CONF-B/ios-origin-{x}-v3.json',a/f'CONF-B/conf-b-{x}-after-android.json',a/f'CONF-B/conf-b-{x}-repeat.json',a/f'CONF-D/conf-d-ios-origin-{x}-after-android.json',P('BingeeTests/Conformance/Fixtures/M15')/f'conf-d-ios-origin-{x}-after-android.json',a/f'CONF-D/conf-d-ios-origin-{x}-repeat.json']]:
  for f in group:
   data=f.read_bytes()
   print(f.name,len(data),hashlib.sha256(data).hexdigest())
  assert len({f.read_bytes() for f in group})==1
for f in a.glob('CONF-*/*room-assertions.json'):
 doc=json.loads(f.read_bytes())
 print(f.name,doc.get('technical'))
