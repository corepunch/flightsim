"""Exact before/after packet receipt for independently fitted parking."""
import json,hashlib,sys,collections
from pathlib import Path
a,b=map(Path,sys.argv[1:])
def load(root,p):return json.loads((root/p).read_text())
old,new=load(a,'activity.json'),load(b,'activity.json')
added=new.pop('fittedParking')
assert old==new and len(old['parked'])==len(old['parkedModels'])==999
before,after=load(a,'layout.json'),load(b,'layout.json')
home=after.pop('homeParkingFit');curb=after.pop('curbParkingFit');witness=after.pop('fittedParking')
assert before==after,'old city layout changed beyond independent parking appendix'
assert len(added)==len(witness)==113 and len({q['address']for q in added})==len(added)
count=collections.Counter(q['kind'] for q in added);assert count=={'home':81,'curb':32}
assert all(q['kind']!='home' or len(q['roadEdge'])==len(q['staging'])==2 for q in witness)
assert sorted(q['address']for q in added)==sorted(q['address']for q in witness)
print('ORIGINAL 999 public identities/models byte-equivalent, new actual fitted',dict(count), 'old layout identical')
print('ACTUAL district parking',dict(collections.Counter((q['kind'],q['district']) for q in witness)))
for name in ['world.bin','traffic.bin','terrain.plan','buildings.bin','routes.json','radar.jpg','landcover.png','elevated-rail.json']:
    x=(a/name).read_bytes();y=(b/name).read_bytes();assert x==y,name
    print(name,hashlib.sha256(x).hexdigest(),'identical')
