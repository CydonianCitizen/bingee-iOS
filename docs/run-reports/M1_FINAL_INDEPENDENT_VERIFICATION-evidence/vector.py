import hashlib,json
from pathlib import Path
base=Path('ios-bootstrap-v2/backup/reference/android-reference-minimal-v3.json').read_bytes()
left,right=base.split(b'"media":[]')
d=hashlib.sha256()
pre=left+b'"media":['
d.update(pre)
n=m=len(pre)
for i in range(1,6251):
 ref={'source':'TMDB','externalId':str(i)}
 row=dict(primaryRef=ref,externalRefs=[ref],title='x'*8192,mediaType='MOVIE',isFavorite=True,genres=[])
 raw=lambda r: (b',' if i>1 else b'')+json.dumps(r,separators=(',',':')).encode()
 b=raw(row)
 d.update(b)
 n+=len(b)
 row.update(dict.fromkeys(['originalTitle','overview','posterUrl','releaseDate','favoriteAddedAt','runtimeMinutes']))
 m+=len(raw(row))
post=b']'+right
d.update(post)
print(d.hexdigest(),n+len(post),m+len(post))
assert d.hexdigest()=='0b041fa09e64c30f6f05d6cfbf44c85c7bcecde3f33039831ccf1a510402a370'
assert m+len(post)==52992138
