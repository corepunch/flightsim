"""Compare exact native-cooked graph, body/road packets and the new local permissions."""
import struct,hashlib,base64,zlib,json,sys
from pathlib import Path
old,new=map(Path,sys.argv[1:])
a=json.loads((old/'routes.json').read_text());b=json.loads((new/'routes.json').read_text())
d=b['pedestrians'].pop('landingDiscs')
assert a==b,'a local recovery disk must not alter any original route, address, gate or planned trip'
raw=zlib.decompress(base64.b64decode(b['pedestrians']['packed']),-15)
magic,n,e,p=struct.unpack_from('<4sIII',raw);assert magic==b'PWN1'
stamp=2166136261
for byte in raw:stamp=((stamp^byte)*16777619)&0xffffffff
assert d['sourceStamp']==stamp and d['version']==1
xy=list(struct.iter_unpack('<ff',raw[16:16+8*n]))
signed={int(w) for row in b['signals'] for w in row['walks']}
allowed={i for a,b,w,f in struct.iter_unpack('<IIiB',raw[16+8*n:16+8*n+13*e]) if w in signed and f&3==3 for i in (a,b)}
assert d['rows'] and all(i in allowed and 1.34<=r<=2.35 for i,r in d['rows']) and len({i for i,r in d['rows']})==len(d['rows'])
print('EXACT PWN1',hashlib.sha256(raw).hexdigest(),'unchanged',n,e,'physical landing disks',len(d['rows']))
print('ACTUAL NEAR CORRIDORS',[(i,xy[i],r) for i,r in d['rows'] if 815<xy[i][0]<845 and(min(abs(xy[i][1]+11.1),abs(xy[i][1]+140.9))<1.5)])
for name in ['world.bin','traffic.bin','terrain.plan','buildings.bin','activity.json']:
    a=(old/name).read_bytes();b=(new/name).read_bytes();assert a==b,name
    print(name,hashlib.sha256(a).hexdigest(),'unchanged')
