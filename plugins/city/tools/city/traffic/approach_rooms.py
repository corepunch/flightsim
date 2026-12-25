"""Small physically certified local recovery rooms near narrow actual marked curbs.

A landing is often an L-shaped elbow: its graph anchor is deliberately
near the inside corner, not the center of the usable sidewalk. Pack a
bounded connected cover of true inscribed circles, never a fake enlarged
anchor circle. These permissions add no pedestrian node, graph edge,
landing reservation, signal phase, or preferred route.
"""
import math
import shapely as geo
from city.traffic.routes import continuous

RADIUS=2.35  # existing native retreat radius
WIDE=1.34    # two body separations with planning margin
STEP=.68     # original directional passing lane offset
MIN_CONNECTOR=.34
MARGIN=.38
MAX_ROOMS=4

def certify(graph,walk,road,solids,controls,nodes=None):
    signed={int(w) for row in controls for w in row.get('walks',())}
    reserved=set(graph.get('reservedWalks',()))
    # Both original directional lanes and a lawful centerline lead to the
    # same physical landing. A passing room never authorizes a road crossing.
    nodes=sorted(set(nodes) if nodes is not None else {int(i) for a,b,w,*_ in graph['edges']
                  if w in signed-reserved for i in (a,b)})
    if not nodes:return []
    safe=continuous(walk).buffer(-MARGIN,quad_segs=2).difference(continuous(road).buffer(MARGIN,quad_segs=2))
    if safe.is_empty:return []
    geo.prepare(safe);blockers=geo.STRtree(solids);rows=[]
    for i in nodes:
        x,z=map(float,graph['nodes'][i]);origin=geo.Point(x,z)
        if not safe.covers(origin):continue
        extent=2*RADIUS+.5
        local=safe.intersection(geo.box(x-extent,z-extent,x+extent,z+extent))
        parts=[p for p in geo.get_parts(local) if p.geom_type=='Polygon' and p.covers(origin)]
        if len(parts)!=1:continue
        patch=parts[0];boundary=patch.boundary;geo.prepare(patch)
        candidates={}
        for dx in range(-3,4):
            for dz in range(-3,4):
                if math.hypot(dx*STEP,dz*STEP)>RADIUS:continue
                center=(round(x+dx*STEP,3),round(z+dz*STEP,3));point=geo.Point(center)
                if not patch.covers(point):continue
                obstacle=blockers.nearest(point)
                distance=math.inf if obstacle is None else blockers.geometries[obstacle].distance(point)-MARGIN
                # Boundary distance certifies the full circle. The polygon
                # approximation below is only a deterministic cover score.
                radius=math.floor(100*min(RADIUS,boundary.distance(point)-.02,distance-.02))/100
                if radius<MIN_CONNECTOR:continue
                disk=point.buffer(radius,quad_segs=12)
                if not patch.covers(disk) or blockers.query(point,predicate='dwithin',distance=radius+MARGIN).size:continue
                candidates[dx,dz]=(center,radius,disk)
        if (0,0) not in candidates or not any(r>=WIDE for _,r,_ in candidates.values()):continue
        anchor=candidates.pop((0,0));chosen=[anchor];cover=anchor[2]
        while candidates and len(chosen)<MAX_ROOMS:
            choices=[]
            for key,(c,r,disk) in candidates.items():
                # Real overlap at least the existing .12m connector sample
                # spacing. Never fit a disconnected shoulder across an obstacle.
                if not any(math.dist(c,q)<=r+s-.12 for q,s,_ in chosen):continue
                gain=disk.difference(cover).area
                choices.append((-gain,-r,math.hypot(*key),key))
            if not choices:break
            score,_,_,key=min(choices)
            if -score<STEP*STEP:break
            item=candidates.pop(key);chosen.append(item);cover=cover.union(item[2])
        if not any(r>=WIDE for _,r,_ in chosen):continue
        rows.append([i,[[*c,round(r,2)] for c,r,_ in chosen]])
    return rows


def packed_infrastructure(path,elevation):
    """Real fixed retaining/pier/rail footprints from the native VIL8
    stations. Only additional dry-side recovery permissions are gated;
    existing ground or deck travel routes are not changed.
    """
    import struct
    import numpy as np
    raw=path.read_bytes();magic,count,_=struct.unpack_from('<4sII',raw)
    if magic!=b'VIL8':raise ValueError('Dry-side rooms require native VIL8 physical transport footprints')
    offset=12;out=[]
    for _ in range(count):
        n,width,lanes,slot,mode=struct.unpack_from('<HfBBB',raw,offset);offset+=9
        rows=list(struct.iter_unpack('<7fB',raw[offset:offset+29*n]));offset+=29*n
        half=width*.5
        for a,b in zip(rows,rows[1:]):
            p=np.asarray(a[:2]);q=np.asarray(b[:2]);u=np.asarray(a[3:5]);v=np.asarray(b[3:5]);sa,sb=a[6],b[6]
            landing=mode==3 and a[7]&8
            if (mode in (1,2)) or landing:
                for side,bit in ((-1,2),(1,4)):
                    inner=p+u*half*sa*side;other=q+v*half*sb*side
                    levels=elevation(np.asarray([inner,other]))
                    # Actual native non-tunnel merge opening and 35cm
                    # retaining wall threshold. Terrain relief is stored
                    # at centimeter precision; include its rounding band.
                    if mode!=2 and ((a[7]|b[7])&bit or min(levels[0]-a[2],levels[1]-b[2])<.34):continue
                    out.append(geo.Polygon([inner,other,other+v*.34*side,inner+u*.34*side]))
            else:
                if a[7]&1 and mode!=4:
                    # Same physical pier as native readBridge: width*.24
                    # on either side, plus its 0.6m longitudinal support.
                    f=np.asarray([u[1],-u[0]])*.6
                    left=p-u*width*.24;right=p+u*width*.24
                    out.append(geo.Polygon([left-f,right-f,right+f,left+f]))
                if min(a[5],b[5])>=.2:
                    for side in (-1,1):
                        l=p+u*half*sa*side;r=q+v*half*sb*side
                        steps=max(1,math.ceil(np.linalg.norm(r-l)/.22))
                        ts=np.linspace(0,1,steps+1);samples=l+ts[:,None]*(r-l)
                        deck=a[2]+ts*(b[2]-a[2]);ground=elevation(samples)
                        # Native rail height test 1.25m. Include the
                        # actual .13m public walk rise/relief rounding
                        # band in the projected conservative envelope.
                        if min(abs(deck-ground))<=1.40:
                            out.append(geo.LineString([l,r]).buffer(.14,cap_style='round'))
    return [q if q.is_valid else geo.make_valid(q) for q in out if not q.is_empty]

def fit_final(root,fleet,source_solids,elevation):
    """Fit against the final native material and obstacle packets, not
    the earlier logical sidewalk survey. A hidden viaduct landing can
    retain a surveyed walk polygon even where the actual ground is cut.
    """
    import base64,json,struct,zlib
    from pathlib import Path
    from city.public_seating import surfaces,world_props,rect
    from city.traffic.compact_walks import stamp
    root=Path(root);path=root/'routes.json';routes=json.loads(path.read_text())
    with (root/'world.bin').open('rb') as physical:
        if physical.read(4)!=b'VIL8':
            print('Native dry-side recovery not fitted: unknown physical transport packet',flush=True)
            return []
    data=routes.get('pedestrians')
    if not data:return []
    payload=zlib.decompress(base64.b64decode(data['packed']),-15)
    magic,n,e,places=struct.unpack_from('<4sIII',payload);off=16+8*n
    if magic!=b'PWN1' or len(payload)!=off+13*e+5*places:raise ValueError('Invalid native signed footway packet')
    xy=list(struct.iter_unpack('<ff',payload[16:off]))
    edges=list(struct.iter_unpack('<IIiB',payload[off:off+13*e]))
    signed={int(w) for row in routes['signals'] for w in row.get('walks',())}
    reserved=set(data.get('reservedWalks',()))
    # Exactly the existing physical ground rows that are also validated by
    # native CityMap, not arbitrary unnamed crossings or deck paint.
    wayfinding=json.loads((root/'layout.json').read_text()).get('transportWayfinding',{})
    certified={int(row['walk']) for row in wayfinding.get('groundCrossings',())
               if row.get('surface')=='ground'}-signed
    # Preserve independently certified signed and unsigned dry approach
    # scopes. A room in one class never creates authority in the other.
    scopes=(('approachRooms',signed),('groundApproachRooms',certified))
    result=[]
    for field,crossings in scopes:
        # A crossing mouth may legitimately be too narrow for a dry room.
        # Only use a directly connected, already surveyed ordinary approach
        # (the native strip gather radius). This adds no lane or graph edge.
        from collections import defaultdict
        public=n-len(data.get('busQueuePads',()))
        endpoints=defaultdict(set);adjacent=defaultdict(set)
        for a,b,w,flags in edges:
            if max(a,b)>=public:continue
            if w in crossings-reserved:
                endpoints[a].add(w);endpoints[b].add(w)
            elif w<0 and flags and math.dist(xy[a],xy[b])<=4:
                adjacent[a].add(b);adjacent[b].add(a)
        if not endpoints:continue
        anchors=set(endpoints)|{j for i in endpoints for j in adjacent[i]}
        region=geo.union_all([geo.Point(xy[i]).buffer(2*RADIUS+1) for i in sorted(anchors)])
        # Exact final VTP4 visible WALK and ROAD polygons. This is the existing
        # native public seating's material reader, not another city survey.
        walk,road=surfaces(root/'terrain.plan',region)
        _,baked=world_props(root,fleet)
        activity=json.loads((root/'activity.json').read_text())
        models={r['id']:r['halfSize'] for r in fleet}
        for row in activity.get('fittedParking',()):
            x,z,yaw=row['pose'];width,length=models[row['model']]
            baked.append(rect(x,z,-yaw,width,length))
        solids=list(source_solids)+baked+packed_infrastructure(root/'world.bin',elevation)
        fitted=dict(certify(dict(nodes=xy,edges=edges,reservedWalks=reserved),walk,road,solids,routes['signals'],anchors))
        chosen={}
        for endpoint,ws in sorted(endpoints.items()):
            if endpoint in fitted:continue
            for anchor in sorted(adjacent[endpoint]):
                if anchor not in fitted:continue
                key=(math.dist(xy[anchor],xy[endpoint]),endpoint,min(ws))
                if anchor not in chosen or key<chosen[anchor][0]:chosen[anchor]=(key,fitted[anchor])
        rows=[[i,key[1],key[2],rooms] for i,(key,rooms) in sorted(chosen.items())]
        if rows:
            data[field]=dict(version=1,sourceStamp=stamp(payload),rows=rows)
            result.extend(rows)
        print('Native '+field+':',len(rows),'ordinary anchors;',sum(len(q[3]) for q in rows),'actual convex rooms',flush=True)
    if result:
        path.write_text(json.dumps(routes,ensure_ascii=False)+'\n')
    return result
