"""Small independent graph fixture: real sidewalk bends, a gated zebra, places and compact bytes."""
import base64
import struct
import sys
import zlib
from pathlib import Path
from types import SimpleNamespace
import numpy as np
import shapely as geo

sys.path.insert(0,str(Path(__file__).resolve().parents[1]/'tools'))
from city.buildings.access import Entry
from city.traffic.pedestrians import pedestrian_network, pack_network
from city.traffic.routes import walks

def check():
    sidewalk=geo.union_all([geo.box(-100,-5,-5,5),geo.box(5,-5,100,5)])
    road=geo.box(-5,-100,5,100);zebra=geo.box(-5,-2,5,2)
    footways=[([(-99,0),(-7,0)],'sidewalk'),([(7,0),(99,0)],'sidewalk'),
              ([(27,3.8),(91,3.8)],'sidewalk'),([(-10,0),(10,0)],'crossing')]
    doors=[geo.Point(-50,4.5),geo.Point(50,4.5)]
    public=geo.box(28,4.2,90,25)
    survey=SimpleNamespace(
        ways=[(None,geo.LineString(p),dict(highway='footway',footway=k)) for p,k in footways],
        doors=geo.STRtree(doors),door_tags=[dict(address_use='villa'),dict(address_use='retail')],
        addresses=[Entry(p,np.array([0,1]),geo.Polygon(),0) for p in doors],
        public_parks=(public,),cover=[(public,'grass'),(geo.box(-92,-12,-12,-.8),'grass')],
        decorations=[dict(model='cafeSet',point=[65,-3.6]),dict(model='parkFountain',point=[72,3.8])],
        controls=[('stop',geo.Point(85,1.1),dict(highway='bus_stop'))])
    post=geo.Point(-30,0).buffer(.35)
    props=[geo.Point(65,-3.6).buffer(.8),geo.Point(72,3.8).buffer(.6)]
    square=SimpleNamespace(walk=sidewalk,road=road,crossings=[(zebra,{})],survey=survey)
    slots=walks(square,[post,*props])
    signal=[i for i,w in enumerate(slots) if geo.LineString(w[:len(w)//2+1]).intersection(road).length>3]
    assert len(signal)==1
    net=pedestrian_network(square,slots,[post,*props],[dict(walks=signal)])
    points=net['nodes'];edges=net['edges'];places=net['places']
    assert {kind for _,kind in places}>={0,1,3,4}
    assert all(points[n][0]>20 for n,k in places if k==3), 'private lawn is not a park'
    assert sum(walk==signal[0] for _,_,walk,_ in edges)==1
    parent=list(range(len(points)))
    def root(i):
        while parent[i]!=i:parent[i]=parent[parent[i]];i=parent[i]
        return i
    for a,b,w,lanes in edges:
        p,q=geo.Point(points[a]),geo.Point(points[b]);line=geo.LineString([p,q])
        if w<0:
            assert sidewalk.buffer(-.37).covers(line)
            assert line.distance(post)>=.37
            assert all(line.distance(prop)>=.37 for prop in props)
            assert not line.intersects(road),'unsignalled road shortcut'
        parent[root(a)]=root(b)
    assert len({root(i) for i in range(len(points))})==1, 'a pole must not split an otherwise walkable street'
    assert any(lanes==3 for *_,lanes in edges)
    anchors=net['dwell'];assert {kind for _,kind,*_ in anchors}>={1,3,4}
    anchor_nodes={n for n,_,*_ in anchors}
    through=[geo.LineString([points[a],points[b]]) for a,b,w,_ in edges
             if a not in anchor_nodes and b not in anchor_nodes and w<0]
    for n,kind,x,z in anchors:
        point=geo.Point(points[n]); assert (n,kind) in places
        assert sum(a==n or b==n for a,b,*_ in edges)==1
        assert all(point.distance(line)>=1.33 for line in through), 'stationary visit conflicts with through strip'
        assert .20<point.distance(geo.Point(x,z))<=15
        assert all(point.distance(prop)>=.37 for prop in props)
    pack=pack_network(net)
    assert pack['dwell']==dict(version=1,anchors=anchors)
    raw=zlib.decompress(base64.b64decode(pack['packed']),-15)
    magic,n,e,p=struct.unpack_from('<4sIII',raw)
    assert (magic,n,e,p)==(b'PWN1',len(points),len(edges),len(places))
    assert len(raw)==16+n*8+e*13+p*5
    print('PASS: pedestrian obstacle bypass, one gated zebra, designated public places and packed graph.')

if __name__=='__main__':check()
