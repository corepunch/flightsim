"""Small independent graph fixture: real sidewalk bends, a gated zebra, places and compact bytes."""
import base64
import copy
import struct
import sys
import zlib
from pathlib import Path
from types import SimpleNamespace
import numpy as np
import shapely as geo

sys.path.insert(0,str(Path(__file__).resolve().parents[1]/'tools'))
from city.buildings.access import Entry, choose_entry, routed_entry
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

def check_narrow_access():
    # 2.0m actual sidewalk. Curb-shoulder tree is .30m off its center;
    # after .38m inset the furthest legal lateral center is .62m.
    # A legacy .65m single bend therefore cannot solve this real gap.
    main=geo.box(0,-1,80,1)
    door=geo.Point(13.75,8)
    axis=geo.LineString([(13.75,8),(13.75,1)])
    approach=axis.buffer(.9,cap_style='flat',join_style='mitre')
    sidewalk=main.union(approach)
    tree=geo.Point(30,-.30).buffer(.35)
    road=geo.box(0,-8,80,-1)
    building=geo.box(10,8,17,14)
    obstacles=[tree,building]
    # The existing raw centerline patrol is clipped for a standing turn.
    # It cannot jump the tree; PWN may construct a separate valid link.
    survey=SimpleNamespace(ways=[('narrow',geo.LineString([(0,0),(80,0)]),dict(highway='footway',footway='sidewalk'))],
        doors=geo.STRtree([door]),door_tags=[dict(address_use='villa')],
        addresses=[Entry(door,np.array([0,1]),approach,7,axis)],
        public_parks=(),controls=[])
    square=SimpleNamespace(survey=survey,walk=sidewalk,road=road,crossings=[])
    raw=walks(square,obstacles);frozen=copy.deepcopy(raw)
    assert len(raw)>=2
    graph=pedestrian_network(square,raw,obstacles,[])
    assert raw==frozen,'living graph must not change existing patrol IDs or geometry'
    points=graph['nodes'];edges=graph['edges'];places=graph['places']
    assert len(places)==1 and places[0][1]==0
    target=points[places[0][0]]
    assert geo.Point(target).distance(door)<2.7
    assert graph['dwell']==[(places[0][0],0,*door.coords[0])], 'safe bent entrance should retain its actual door gaze'
    assert sum(a==places[0][0] or b==places[0][0] for a,b,*_ in edges)==1
    parent=list(range(len(points)))
    def root(i):
        while parent[i]!=i:parent[i]=parent[parent[i]];i=parent[i]
        return i
    safe=sidewalk.buffer(-.38,quad_segs=2)
    bypass=False
    for a,b,w,flags in edges:
        assert w<0
        p,q=np.array(points[a]),np.array(points[b]);line=geo.LineString([p,q])
        assert safe.covers(line),('outside verified walk',p,q)
        assert not road.intersects(line)
        assert all(line.distance(o)>=.379 for o in obstacles),('obstacle clearance',p,q)
        parent[root(a)]=root(b)
        if line.distance(tree)<1.2 and max(p[1],q[1])>.43:bypass=True
        v=q-p;length=np.linalg.norm(v)
        for sign,bit in ((1,1),(-1,2)):
            if not flags&bit:continue
            offset=sign*.68*np.array([-v[1],v[0]])/length
            strip=geo.Polygon([p,q,q+offset,p+offset])
            assert safe.covers(strip) and all(strip.distance(o)>=.379 for o in obstacles),('incorrect passing flag',p,q,flags)
    assert len({root(i) for i in range(len(points))})==1 and bypass
    # A diagonal straight across the corner from the door shoulder to a
    # nearby raw sidewalk sample is not legal; the recorded approach is.
    illegal=geo.LineString([(13.75,6.7),(15,0)])
    assert not safe.covers(illegal)
    print('PASS: narrow .38 clearance, geometry-derived two-corner bypass, typed door on real entrance paving, unchanged raw patrols and passing flags.')

def check_entry_generation():
    shape=geo.box(0,0,4,4);walk=geo.box(10,-2,12,6);obstacles=geo.Polygon();road=geo.Polygon()
    a=choose_entry(shape,walk,obstacles,road)
    assert a and a.centerline and a.path.equals_exact(a.centerline.buffer(.9,cap_style='flat',join_style='mitre').difference(shape),1e-8)
    obstacle=geo.box(5,-.5,8,4.5)
    b=routed_entry(shape,walk,obstacle,road)
    assert b and b.centerline and len(b.centerline.coords)>=3
    assert b.path.equals_exact(b.centerline.buffer(.9,cap_style='flat',join_style='mitre').difference(shape),1e-8)
    assert b.path.intersection(obstacle).area<=.005
    print('PASS: exact source centerline retained for straight and routed bent entrances.')

def check_typed_visit_without_wait():
    # A two-metre through sidewalk can reach this real adjoining home, but
    # cannot contain a safe shoulder 1.34 m from its through centerline.
    # Preserve the typed home destination without inventing a dwell anchor.
    sidewalk=geo.box(0,-1,80,1);road=geo.box(0,-8,80,-1);door=geo.Point(25,1.05)
    survey=SimpleNamespace(ways=[('narrow',geo.LineString([(0,0),(80,0)]),dict(highway='footway',footway='sidewalk'))],
        doors=geo.STRtree([door]),door_tags=[dict(address_use='villa')],
        addresses=[Entry(door,np.array([0,1]),geo.Polygon(),0)],public_parks=(),controls=[])
    square=SimpleNamespace(walk=sidewalk,road=road,crossings=[],survey=survey)
    raw=walks(square,[]);graph=pedestrian_network(square,raw,[],[])
    assert len(graph['places'])==1 and graph['places'][0][1]==0
    assert not graph['dwell'], 'typed visit on a narrow through path may not dwell'
    assert pack_network(graph)['dwell']==dict(version=1,anchors=[])
    print('PASS: narrow typed visit retains zero dwell without fabricating a shoulder.')

def check_headland_leisure():
    # Facilities on sand 9–12m from the promenade are not directly walkable.
    # The broad promenade can contain real off-through shoulders, whereas
    # the identical narrow access path cannot support any stationary guests.
    for width in (4,2):
        sidewalk=geo.box(0,-width/2,80,width/2);road=geo.box(0,-8,80,-width/2)
        door=geo.Point(10,width/2+.05)
        survey=SimpleNamespace(ways=[('promenade',geo.LineString([(0,0),(80,0)]),dict(highway='footway',footway='sidewalk'))],
            doors=geo.STRtree([door]),door_tags=[dict(address_use='villa')],
            addresses=[Entry(door,np.array([0,1]),geo.Polygon(),0)],public_parks=(),controls=[])
        square=SimpleNamespace(walk=sidewalk,road=road,crossings=[],survey=survey)
        patrol=walks(square,[]);base=pedestrian_network(square,patrol,[],[])
        foci=((25.,9.),(55.,12.));survey.headland_leisure=(('Headland',foci),)
        net=pedestrian_network(square,patrol,[],[])
        assert net['nodes'][:len(base['nodes'])]==base['nodes'], 'Existing footway points changed'
        assert {tuple(row) for row in base['edges']}<={tuple(row) for row in net['edges']}
        assert set(base['places'])<=set(net['places'])
        extra=[row for row in net['dwell'] if row[1]==3]
        if width==2:
            assert net==base, 'A narrow promenade must not invent a wait or sand path'
            continue
        assert len(extra)==2 and {tuple(row[2:]) for row in extra}==set(foci)
        points=net['nodes'];edges=net['edges'];safe=sidewalk.buffer(-.38,quad_segs=2)
        through=[geo.LineString([points[a],points[b]]) for a,b,w,_ in base['edges'] if w<0]
        for n,k,x,z in extra:
            at=geo.Point(points[n]);assert (n,k) in net['places']
            assert safe.covers(at) and not road.intersects(at)
            assert .25<at.distance(geo.Point(x,z))<=15
            assert all(at.distance(line)>=1.33 for line in through)
            links=[(a,b,w) for a,b,w,_ in edges if a==n or b==n]
            assert len(links)==1 and links[0][2]<0
            a,b,_=links[0];assert safe.covers(geo.LineString([points[a],points[b]]))
    print('PASS: headland recreation beyond 5m uses only genuine broad promenade wait leaf; narrow path unchanged.')

if __name__=='__main__':check();check_narrow_access();check_entry_generation();check_typed_visit_without_wait();check_headland_leisure()
