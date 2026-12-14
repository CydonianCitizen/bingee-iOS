from pathlib import Path
import json,hashlib
d=Path("ios-bootstrap-v2")
rows=json.loads((d/"MANIFEST.json").read_text())["files"]
assert len(rows)==77
for row in rows:
 b=(d/row['path']).read_bytes()
 assert len(b)==row['sizeBytes'] and hashlib.sha256(b).hexdigest()==row['sha256']
 print(row['sha256'],row['path'])
