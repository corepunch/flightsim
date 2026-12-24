"""Small QA-only reference for exact route slot and resident address comparison."""
import base64,gzip,hashlib,json,struct,sys,zlib
from pathlib import Path
def digest(row):return hashlib.sha256(json.dumps(row,sort_keys=True,separators=(',',':')).encode()).hexdigest()
def read(root):
    p=root/'games/harbor-district/data/maps/smena'
    r=json.loads((p/'routes.json').read_bytes());a=json.loads((p/'activity.json').read_bytes())
    graph=r['pedestrians'];raw=zlib.decompress(base64.b64decode(graph['packed']),-15)
    magic,n,e,pl=struct.unpack_from('<4sIII',raw);assert magic==b'PWN1'
    public=n-len(graph.get('busQueuePads',[]))
    return dict(publicNodeCount=public,
        publicNodes=base64.b64encode(zlib.compress(raw[16:16+public*8],9)).decode(),
        walkHashes=[digest(w) for w in r['walks']],
        flowHashes=[digest(f) for f in r['flows']],
        journeyHashes=[digest(j) for j in r['vehicleTrips']['journeys']],
        signedWalks=sorted({w for s in r['signals'] for w in s['walks']}),
        parking=list(zip(a['parked'],a['parkedModels'])))
a,b,p=map(Path,sys.argv[1:])
with gzip.open(p,'wt') as f:json.dump(dict(old=read(a),new=read(b)),f,separators=(',',':'))
