#!/usr/bin/env python3
"""Independent exact public-tail, physical packet preservation and original
resident-color origin validation for a real cooked waterfront waiting room.
"""
import base64,json,struct,sys,zlib,unittest
from pathlib import Path
import numpy as np
from city.traffic.visit_tail import origin_limit
from city.traffic.compact_walks import stamp
from city.traffic.resident_colors import _seeds

def packed(nodes,edges,places):
    raw=struct.pack('<4sIII',b'PWN1',len(nodes),len(edges),len(places))
    return raw+b''.join(struct.pack('<ff',*q)for q in nodes)+b''.join(struct.pack('<IIiB',*q)for q in edges)+b''.join(struct.pack('<IB',*q)for q in places)
def parts(raw):
    magic,n,e,p=struct.unpack_from('<4sIII',raw);assert magic==b'PWN1' and len(raw)==16+8*n+13*e+5*p
    j=16
    return tuple(tuple(struct.iter_unpack(fmt,raw[at:at+size]))for fmt,at,size in (('<ff',j,8*n),('<IIiB',j+8*n,13*e),('<IB',j+8*n+13*e,5*p)))
def wrap(raw,first=None,end=None):
    comp=zlib.compressobj(9,zlib.DEFLATED,-15)
    data={'packed':base64.b64encode(comp.compress(raw)+comp.flush()).decode(),'randomIdentity':'spatial-mm-v1'}
    if first is not None:data['visitOnly']=dict(version=1,first=first,end=end,sourceStamp=stamp(raw))
    return data

class TestVisitorTail(unittest.TestCase):
    def setUp(self):
        self.nodes=[(0,0),(4,0),(8,0),(4,4),(4,8)]
        self.edges=[(0,1,-1,0),(1,2,-1,0),(1,3,-1,3),(3,4,-1,3)]
        self.places=[(4,3)]
    def test_existing_addresses_and_colors(self):
        old=wrap(packed(self.nodes[:3],self.edges[:2],[]))
        raw=packed(self.nodes,self.edges,self.places)
        new=wrap(raw,3,5)
        self.assertEqual(origin_limit(raw,new['visitOnly'],5),3)
        a,b=_seeds(old,(-20,-20)),_seeds(new,(-20,-20))
        self.assertTrue(np.array_equal(a[0],b[0]) and np.array_equal(a[1],b[1]))
        self.assertEqual(a[2],b[2])
    def test_physical_origin_contract(self):
        for edges,places in ((self.edges+[(4,2,-1,0)],self.places),(self.edges[:-2]+[(3,4,-1,3)],self.places),
                             (self.edges,[(4,2)]),(self.edges,[(4,4)]),(self.edges,[(3,3)]),(self.edges,[(4,3),(4,3)])):
            raw=packed(self.nodes,edges,places)
            with self.assertRaises(ValueError):origin_limit(raw,wrap(raw,3,5)['visitOnly'],5)
        raw=packed(self.nodes,self.edges,self.places)
        for side in (dict(version=1,first=3,end=5,sourceStamp=stamp(raw)+1),dict(version=1,first=2,end=5,sourceStamp=stamp(raw))):
            with self.assertRaises(ValueError):origin_limit(raw,side,5)
    def test_bus_pad_remains_private(self):
        raw=packed(self.nodes+[(1,0)],self.edges+[(0,5,-1,0)],self.places)
        new=wrap(raw,3,5)
        self.assertEqual(origin_limit(raw,new['visitOnly'],5),3)
        bad=packed(self.nodes+[(1,0)],self.edges+[(4,5,-1,0)],self.places)
        with self.assertRaises(ValueError):origin_limit(bad,wrap(bad,3,5)['visitOnly'],5)

def world(path):
    raw=path.read_bytes();m,n,k=struct.unpack_from('<4sII',raw);assert m==b'VIL8';j=12
    for _ in range(n):
        c,=struct.unpack_from('<H',raw,j);j+=9+c*29
    roads=raw[12:j];rows=[]
    for _ in range(k):
        kind,=struct.unpack_from('<I',raw,j);size=32 if kind==12 else 25;rows.append(raw[j:j+size]);j+=size
    return roads,rows,raw[j:]
def terrain(path):
    raw=path.read_bytes();m,x,z,n=struct.unpack_from('<4siiI',raw);assert m==b'VTP4' and x==z
    cols=-x*2//100;sizes=struct.unpack_from(f'<{cols*cols}I',raw,16);j=16+4*len(sizes)
    relief=raw[j:j+n];j+=n;records=[];tiles=[]
    for size in sizes:
        d=raw[j:j+size];tiles.append(d);j+=size;d=zlib.decompress(d,-15)
        step,rings,axes,marks,_,_,ramps=struct.unpack_from('<B6H',d);k=13
        rr=d[k:k+20*ramps];k+=20*ramps+(100//step)**2
        for _ in range(rings):_,c=struct.unpack_from('<BH',d,k);k+=3+4*c
        ax=d[k:k+33*axes];k+=33*axes;mm=d[k:k+25*marks];records.append((rr,ax,mm))
    assert j==len(raw)
    return (x,z,cols,relief,records),tiles
def raw_packet(p):return zlib.decompress(base64.b64decode(p['packed']),-15)
def flags(p,e):
    side=p.get('compactWalks')
    if not side:return [0]*e
    data=base64.b64decode(side['bits']);return [(data[i//4]>>(2*(i%4)))&3 for i in range(e)]
def public(p):
    n,e,places=parts(raw_packet(p));pads=p.get('busQueuePads',[]);cut=len(n)-len(pads)
    return n[:cut],e[:len(e)-len(pads)],places,pads,n
def main(base,after):
    a,b=(json.loads((root/'routes.json').read_text())for root in (base,after))
    assert {k:v for k,v in a.items()if k!='pedestrians'}=={k:v for k,v in b.items()if k!='pedestrians'}
    pa,pb=a['pedestrians'],b['pedestrians'];old,new=public(pa),public(pb)
    assert old[0]==new[0][:len(old[0])] and old[1]==new[1][:len(old[1])] and old[2]==new[2][:len(old[2])]
    assert pb['visitOnly']['first']==len(old[0]) and origin_limit(raw_packet(pb),pb['visitOnly'],len(new[0]))==len(old[0])
    assert len(new[0])-len(old[0])==len(new[1])-len(old[1]) and len(new[2])-len(old[2])==4
    assert pa['reservedWalks']==pb['reservedWalks']
    assert pa['dwell']['anchors']==pb['dwell']['anchors'][:len(pa['dwell']['anchors'])]
    assert flags(pa,len(old[1])+len(old[3]))[:len(old[1])]==flags(pb,len(new[1])+len(new[3]))[:len(old[1])]
    assert [(s,old[4][pad])for s,pad in old[3]]==[(s,new[4][pad])for s,pad in new[3]]
    assert pa.get('clothColors')==pb.get('clothColors')
    for field in ('approachRooms','groundApproachRooms'):
        assert (field in pa)==(field in pb)
        if field=='groundApproachRooms' and field not in pa:continue
        assert pa[field]['sourceStamp']==stamp(raw_packet(pa)) and pb[field]['sourceStamp']==stamp(raw_packet(pb))
        assert pa[field]['rows']==pb[field]['rows'],'Published ordinary dry recovery rooms unchanged by waterfront visit tail'
    old_benches=pa.get('benchSeating',{}).get('anchors',[])
    new_benches=pb.get('benchSeating',{}).get('anchors',[])
    assert len(old_benches)==10,'Expected the ten published original Harbor bench attachments'
    assert new_benches[:len(old_benches)]==old_benches,'Every published original bench row is unchanged and in original order'
    extra_benches=new_benches[len(old_benches):]
    new_park_leaves={node for node,kind in new[2][len(old[2]):] if kind==3}
    assert len(extra_benches)==2 and len({row[0] for row in extra_benches})==2
    assert all(row[0] in new_park_leaves and row[1]>=0 for row in extra_benches),extra_benches
    print('Exact original bench attachment rows',len(old_benches),'and two new physical sheltered bench rows',extra_benches)
    a0,a1=_seeds(pa,(-1000,-1000)),_seeds(pb,(-1000,-1000))
    assert np.array_equal(a0[0],a1[0]) and np.array_equal(a0[1],a1[1]) and a0[2]==a1[2]
    for name in ('activity.json','traffic.bin','elevated-rail.json','buildings.bin','buildings.plan'):
        assert (base/name).read_bytes()==(after/name).read_bytes(),name
    wa,wb=world(base/'world.bin'),world(after/'world.bin')
    assert wa[0]==wb[0] and wa[2]==wb[2] and wa[1]==wb[1][:len(wa[1])] and len(wb[1])-len(wa[1])==17
    t0,t1=terrain(base/'terrain.plan'),terrain(after/'terrain.plan')
    assert t0[0]==t1[0], 'Original relief, street runs, marking and ramps unchanged'
    x,z,cols,_,_=t0[0];changed=[(x+100*(i%cols),z+100*(i//cols))for i,(u,v)in enumerate(zip(t0[1],t1[1]))if u!=v]
    assert changed and set(changed)<={(800,900),(900,900)},changed
    l0,l1=(json.loads((root/'layout.json').read_text())for root in (base,after));terminal=l1.pop('terminalWaiting');assert l0==l1 and len(terminal)==1
    assert len(terminal[0]['visits'])==4 and len(terminal[0]['links'])==len(new[0])-len(old[0])
    print(f'PASS: exact {len(a0[0])} original logical people and wardrobe, old public nodes/edges and all old car/trip/traffic/fixture/utility/structure records; {len(new[0])-len(old[0])} actual visit-only nodes, 4 real destinations, 17 appended waterfront fixtures, only physical ground tiles {changed}.')
if __name__=='__main__':
    if len(sys.argv)==3:main(Path(sys.argv[1]),Path(sys.argv[2]))
    else:unittest.main()
