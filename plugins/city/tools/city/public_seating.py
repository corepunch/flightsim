"""Fit optional leisure seat attachments from the exact final city packets.

A bench never becomes a new route or destination. Existing park dwell leaves,
walk/collision packets and routes remain byte-for-byte, except this appendix.
Only the generic HPR5 bench at unit scale currently has a verified body sweep.
"""
from collections import Counter
import base64,json,math,struct,zlib
from pathlib import Path
import numpy as np
import shapely as geo
from shapely.affinity import rotate,translate
from city.terrain.mesh import PLAN_UNIT
from city.decorations import catalog

WALK={2,61,62,63,64,66,67,69}
ROAD={1,9,35,36,37,56,60,68,90}
HALVES=[(.13,.13),(.29,.29),(.94,.32),(.29,.223),(.13,.13),(.36,.32),(.35,.35),(.06,.06),(.13,.13),(.35,.28),(.25,.25),(.10,.10),(0,0),(.11,.11),(.33,.98),(.33,.98),(.96,.83),(.385,.21),(.11,.11),(.412,.205),(.92,.304),(.278,.278),(1.6,11),(2,14.5)]

def rect(x,z,yaw,w,d):return translate(rotate(geo.box(-w,-d,w,d),-math.degrees(yaw),origin=(0,0)),x,z)

def world_props(root,fleet):
    data=(root/'world.bin').read_bytes();magic,n,count=struct.unpack_from('<4sII',data);assert magic in (b'VIL6',b'VIL7',b'VIL8');o=12
    byid={r['id']:r for r in catalog().values()};props=[];obstacles=[]
    for _ in range(n):c,=struct.unpack_from('<H',data,o);o+=9+c*29 if magic==b'VIL8' else 8+c*25
    for _ in range(count):
        k,=struct.unpack_from('<I',data,o);fmt='<I7f' if k==12 else '<I5fB';_,x,y,z,yaw,s,*extra=struct.unpack_from(fmt,data,o);o+=struct.calcsize(fmt)
        if k==12:
            # CityMap.FixtureHalf: the canopy is overhead. Only the
            # 12cm-wide back panel obstructs a ground-level walker/seat.
            # The native shelter dimensions are already in world metres.
            w,_canopyDepth=extra;w/=2;d=.06;variant=0
        elif k==24:w,d=1.22,6.095 if extra[0]>=4 else 3.03;variant=extra[0]
        elif k==25:w,d=6.5,3.5;variant=extra[0]
        elif k==26:w,d=byid[extra[0]]['half'];variant=extra[0]
        elif k==27:w,d=((.65,.65),(.75,.75),(.65,.62))[extra[0]];variant=extra[0]
        else:w,d=HALVES[k];variant=extra[0]
        props.append((k,x,y,z,yaw,s,variant))
        obstacles.append(rect(x,z,yaw,w,d) if k==12 else rect(x,z,yaw,w*s,d*s))
    data=(root/'buildings.bin').read_bytes();magic,count=struct.unpack_from('<4sI',data);assert magic==b'BLD2';o=8
    for _ in range(count):
        low,high,loops=struct.unpack_from('<ffH',data,o);o+=10
        for _ in range(loops):
            c,=struct.unpack_from('<H',data,o);o+=2;q=np.frombuffer(data,dtype='<f4',count=2*c,offset=o).reshape(-1,2);o+=c*8
            if high<0:continue
            p=geo.Polygon(q);obstacles.append(p if p.is_valid else geo.make_valid(p))
    assert o==len(data)
    models={r['id']:r['halfSize'] for r in fleet};a=json.loads((root/'activity.json').read_text())
    for (x,z,yaw),mid in zip(a['parked'],a['parkedModels']):
        w,d=models[mid];obstacles.append(rect(x,z,-yaw,w,d))
    return props,obstacles

def surfaces(path,region):
    data=path.read_bytes();magic,x,z,relief=struct.unpack_from('<4siiI',data);assert magic==b'VTP4' and x==z
    cols=-x*2//100;lengths=struct.unpack_from(f'<{cols*cols}I',data,16);o=16+4*len(lengths)+relief
    sidewalks=[];roads=[]
    def add(k,p):
        if k in WALK:sidewalks.append(p)
        elif k in ROAD:roads.append(p)
    for i,length in enumerate(lengths):
        raw=data[o:o+length];o+=length;ox,oz=x+(i%cols)*100,z+(i//cols)*100
        if not region.intersects(geo.box(ox,oz,ox+100,oz+100)):continue
        d=zlib.decompress(raw,-15);step,n,*rest=struct.unpack_from('<B6H',d);j=13+20*rest[-1];count=100//step;g=np.frombuffer(d,dtype='u1',count=count*count,offset=j).reshape(count,count);j+=count*count
        for zz,xx in zip(*np.nonzero(g!=255)):
            k=int(g[zz,xx]);
            if k in WALK|ROAD:add(k,geo.box(ox+xx*step,oz+zz*step,ox+(xx+1)*step,oz+(zz+1)*step))
        for _ in range(n):
            k,c=struct.unpack_from('<BH',d,j);j+=3;q=np.frombuffer(d,dtype='<u2',count=c*2,offset=j).reshape(-1,2);j+=c*4
            if k in WALK|ROAD:
                p=geo.Polygon(q*PLAN_UNIT+[ox,oz]);add(k,p if p.is_valid else geo.make_valid(p))
    assert o==len(data)
    return geo.union_all(sidewalks),geo.union_all(roads)

def fit(root,fleet,elevation=None):
    root=Path(root);path=root/'routes.json';routes=json.loads(path.read_text());ped=routes.get('pedestrians');
    if not ped:return []
    p=zlib.decompress(base64.b64decode(ped['packed']),-15);tag,n,e,k=struct.unpack_from('<4sIII',p);assert tag==b'PWN1' and len(p)==16+8*n+13*e+5*k
    xy=np.array(list(struct.iter_unpack('<ff',p[16:16+n*8])));edges=list(struct.iter_unpack('<IIiB',p[16+n*8:16+n*8+13*e]));places={i for i,kind in struct.iter_unpack('<IB',p[16+n*8+13*e:]) if kind==3};degree=Counter(i for a,b,*_ in edges for i in (a,b));leaves=[row[0] for row in ped['dwell']['anchors'] if row[1]==3 and row[0] in places and degree[row[0]]==1]
    if not leaves:return []
    nodes=geo.points(xy[leaves]);leaf_index=geo.STRtree(nodes)
    props,obstacles=world_props(root,fleet);generic=[i for i,row in enumerate(props) if row[0]==2 and row[-1]==0 and abs(row[5]-1)<.001]
    if not generic:return []
    region=geo.union_all(geo.buffer(geo.points([(props[i][1],props[i][3]) for i in generic]),5));walk,road=surfaces(root/'terrain.plan',region);geo.prepare(walk);geo.prepare(road)
    index=geo.STRtree(obstacles);through=geo.STRtree([geo.LineString([xy[a],xy[b]]) for a,b,w,_ in edges if w<0 and degree[a]>1 and degree[b]>1]);fits=[];stats=Counter();claimed=[];used=set()
    for i in generic:
        _,x,y,z,yaw,_,_=props[i];center=np.array([x,z]);u=np.array([math.cos(yaw),-math.sin(yaw)]);v=np.array([math.sin(yaw),math.cos(yaw)]);stand=center+v*.68;exit=center+v*.755
        # All proved actual body fits use a 0.40m lateral envelope and extend
        # to .93m in front. Board contact overlaps only this specific fixture.
        occupied=geo.Polygon([center+a*u+b*v for a,b in ((-.40,.00),(.40,.00),(.40,.94),(-.40,.94))]);wait=geo.LineString([stand,exit]).buffer(.34,cap_style='round')
        if not walk.covers(wait) or road.intersects(wait) or any(j!=i for j in index.query(wait,predicate='dwithin',distance=.015)) or any(j!=i for j in index.query(occupied,predicate='dwithin',distance=.05)) or through.query(occupied,predicate='dwithin',distance=.35).size:
            stats['space']+=1;continue
        if elevation is not None:
            pts=np.array([center,stand,exit,stand+u*.32,stand-u*.32,exit+u*.32,exit-u*.32]);
            if np.ptp(elevation(pts))>.024:stats['grade']+=1;continue
        fits_here=[]
        for j in leaf_index.query(geo.Point(stand),predicate='dwithin',distance=2.4):
            leaf=leaves[j]
            if leaf in used:continue
            line=geo.LineString([xy[leaf],stand,exit]);swept=line.buffer(.34,cap_style='round');
            if not walk.covers(swept) or road.intersects(swept) or index.query(swept,predicate='dwithin',distance=.005).size or through.query(swept,predicate='dwithin',distance=.10).size:continue
            if any(swept.dwithin(s,.10) or occupied.dwithin(s,.10) for s in claimed):continue
            fits_here.append((line.length,leaf,swept))
        if not fits_here:stats['connector']+=1;continue
        _,leaf,swept=min(fits_here,key=lambda q:(q[0],q[1]));used.add(leaf);claimed+=[swept,occupied];fits.append([leaf,i,round(x,4),round(y,4),round(z,4),round(yaw,6)])
    print('Public seating:',len(fits),'real generic unit-scale benches /',len(generic),'candidates; exclusions',dict(stats),flush=True)
    if fits:
        ped['benchSeating']={'version':1,'anchors':fits};path.write_text(json.dumps(routes,ensure_ascii=False)+'\n')
    return fits
