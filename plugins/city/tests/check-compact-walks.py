"""The fallback must prove the whole passing strip, not merely its endpoints."""
import sys,json,base64,zlib,struct
from pathlib import Path
import numpy as np
import shapely as geo
from city.traffic.compact_walks import certify,stamp
from city.traffic.pedestrians import pack_network

def smoke():
    axis={'nodes':[[0,0],[0,8],[0,12]],'edges':[[0,1,-1,0],[1,2,0,0]],'places':[]}
    walk=geo.box(-1,-1,1,13);road=geo.box(-8,-2,-1,14)
    flags=certify(axis,walk,road,[]);assert flags.tolist()==[3,0]
    # The sidewalk edge leaves .40m of continuous margin. A pole in the
    # interior on the left removes only that passing side, despite clear ends.
    signs=[geo.Point(-.60,4).buffer(.04)]
    one=certify(axis,walk,road,signs);assert one.tolist()==[2,0],one
    thinner=geo.box(-.95,-1,.95,13);assert not np.any(certify(axis,thinner,road,[]))
    narrow=pack_network(axis);packed=pack_network({**axis,'compactWalks':one})
    assert narrow['packed']==packed['packed'] and 'compactWalks' not in narrow
    check(packed)
    print('PASS: identical original PWN1 bytes, true two-way/one-way/narrow clearance, curb, blocked interior and zebra exclusion.')

def check(graph):
    data=zlib.decompress(base64.b64decode(graph['packed'],validate=True),-15)
    magic,n,e,pl=struct.unpack_from('<4sIII',data);assert magic==b'PWN1'
    meta=graph['compactWalks'];assert meta['version']==1 and meta['edgeCount']==e and meta['sourceStamp']==stamp(data)
    binary=np.frombuffer(base64.b64decode(meta['bits'],validate=True),'u1')
    assert len(binary)==(e+3)//4 and (not(e%4) or not(binary[-1]>>(2*(e%4))))
    mask=np.stack([(binary>>(2*k))&3 for k in range(4)],1).reshape(-1)[:e]
    links=np.frombuffer(data,dtype=[('a','<u4'),('b','<u4'),('signal','<i4'),('flags','u1')],count=e,offset=16+8*n)
    assert np.all(links['flags']<=3) and np.all((mask&links['flags'])==0) and np.all(mask[links['signal']>=0]==0)
    private={p for _,p in graph.get('busQueuePads',[])}
    for link,m in zip(links,mask):
        if int(link['a']) in private or int(link['b']) in private:assert not m
    print(f'{e} original edges; {np.count_nonzero(mask)} optional surveyed ordinary strips; {len(binary)} bytes; no mask on crossings or private stops.')
if __name__=='__main__':
    smoke()
    if len(sys.argv)>1:check(json.loads(Path(sys.argv[1]).read_text())['pedestrians'])
