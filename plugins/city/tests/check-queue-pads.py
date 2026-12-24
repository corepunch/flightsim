"""Actual signed waiting places may coexist; only the original owns its primary leaf."""
import copy,sys
from pathlib import Path
import numpy as np,shapely as geo
from city.traffic.bus_queue_pads import fit_queue_pads
def test():
    # Kerbside (x=2.8) by a real footway through-line (x=0); two
    # directions and a real pole. Third stored spot remains a through node.
    base={'nodes':[[0.,-4.],[0.,-2.],[0.,0.],[0.,2.],[0.,4.],[2.65,0.]],'edges':[[0,1,-1,3],[1,2,-1,3],[2,3,-1,3],[3,4,-1,3],[2,5,-1,3]],'places':[[5,4]],'dwell':[[5,4,2.65,1.4]]}
    routes=[dict(stops=[[2.65,1.4]])];w=geo.box(-.8,-7,4.4,7);r=geo.box(4.4,-9,12,9);pole=geo.Point(2.65,1.4).buffer(.18);low=[-1.6,-2.]
    g=copy.deepcopy(base);pads=fit_queue_pads(g,routes,w,r,[pole],low);assert pads==[[5,6]],pads
    np.testing.assert_equal(g['nodes'][:6],base['nodes']);assert g['edges'][:5]==base['edges'] and g['places']==base['places'] and g['dwell']==base['dwell'];u,v,signal,flags=g['edges'][-1];assert (v,signal,flags)==(6,-1,0) and u!=2
    P=geo.Point(g['nodes'][v]);line=geo.LineString([g['nodes'][u],P.coords[0]])
    assert P.distance(geo.LineString([(0,-5),(0,5)]))>=1.34 and line.distance(geo.Point(2.65,0))>.73 and not line.intersects(r) and line.distance(pole)>.38 
    # Exiting does not add a queue position or an ordinary attraction. Its
    # footprint and connector must also clear the person on the waiting pad.
    before=copy.deepcopy(g);exits=fit_queue_pads(g,routes,w,r,[pole],low,exit_only=True,reserved=pads)
    assert exits==[[5,7]],exits
    assert g['nodes'][:len(before['nodes'])]==before['nodes'] and g['edges'][:len(before['edges'])]==before['edges']
    assert g['places']==before['places'] and g['dwell']==before['dwell'] and pads==[[5,6]]
    u,v,signal,flags=g['edges'][-1];assert (v,signal,flags)==(7,-1,0) and u not in (2,5,6)
    point=geo.Point(g['nodes'][v]);line=geo.LineString([g['nodes'][u],g['nodes'][v]])
    assert point.distance(P)>=1.10 and line.distance(P)>=.73 and line.distance(pole)>=.38
    g=copy.deepcopy(base);assert fit_queue_pads(g,routes,w,r,[geo.box(.1,-8,5,8)],low)==[] and g==base
    g=copy.deepcopy(base);assert fit_queue_pads(g,[dict(stops=[[3.10,1.4]])],w,r,[],low)==[] and g==base
    print('Independent certified footprint, clear direct approach, untouched ordinary graph prefix, occupied or unserved negative controls PASS')
if __name__=='__main__':test()

if __name__=='__main__' and len(sys.argv)>1:
    import base64,struct,zlib,json
    D=json.loads(Path(sys.argv[1]).read_text());g=D['pedestrians'];raw=zlib.decompress(base64.b64decode(g['packed']),-15)
    magic,n,e,pl=struct.unpack_from('<4sIII',raw);xy=np.frombuffer(raw,'<f4',count=2*n,offset=16).reshape((-1,2))
    E=np.frombuffer(raw,dtype=[('a','<u4'),('b','<u4'),('signal','<i4'),('flags','u1')],count=e,offset=16+8*n)
    M=np.frombuffer(raw,dtype=[('node','<u4'),('kind','u1')],count=pl,offset=16+8*n+13*e)
    Q=g.get('busQueuePads',[]);assert 0<len(Q)<=len({tuple(s) for b in D['busServices'] for s in b['stops']});exits=g.get('busExitPads',[]);k=n-len(Q)-len(exits)
    assert 0<len(exits)<=len({tuple(s) for b in D['busServices'] for s in b['stops']})
    assert [row[1] for row in Q+exits]==list(range(k,n))
    assert all(len({row[0] for row in group})==len(group) for group in (Q,exits))
    assert not np.any(M['node']>=k)
    for stop,pad in Q+exits:
        assert stop<k and any(s[0]==stop and s[1]==4 for s in g['dwell']['anchors'])
        en=E[(E['a']==pad)|(E['b']==pad)];assert len(en)==1 and en['signal'][0]<0 and en['flags'][0]==0
        print(f'Certified separate stop {stop} signed pavement {pad} at {xy[pad].tolist()}, physical separation {np.linalg.norm(xy[pad]-xy[stop]):.3f}m')
    by_wait=dict(Q)
    for stop,exit in exits:
        if stop in by_wait:assert np.linalg.norm(xy[by_wait[stop]]-xy[exit])>=1.10
    print(f'{len(Q)} waiting places, {len(exits)} exit-only landings; all {len(M)} original public destinations predate both.')
