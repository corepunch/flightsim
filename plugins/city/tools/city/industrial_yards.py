"""Authored work compounds on existing industrial land (no new road network).

An explicit rectangular lot and a real private driveway are the authority.
Use the same service-lane curb geometry, photographed paving and packed props
as the rest of the city. Preserve the truck aisle; never scatter a prop into it.
"""
from collections import Counter
from dataclasses import dataclass
import math
import random

import numpy as np
import shapely as geo

from city.streets.driveways import service_lanes
from city.decorations import Placement,catalog,prop_outline
from city.terrain.mesh import STRIPE

ACCESS=6.4
PROFILES={'container':(48,58,12.5),'freight':(40,48,12.5),'workshop':(30,35,10.),'tankFarm':(48,60,12.5),'siloPlant':(38,48,12.5)}
PLANT_PROGRAMS=frozenset(('tankFarm','siloPlant'))

@dataclass(frozen=True)
class Yard:
    key: str
    kind: str
    district: str
    area: object
    lane: object
    origin: object
    u: object
    v: object
    width: float
    depth: float
    clear: object

    def at(self,x,z):return self.origin+self.u*x+self.v*z
    @property
    def yaw(self):return math.atan2(self.v[0],self.v[1])


def prepare(plan,survey,road,walk,bays,city,trees=()):
    """Validate parcels before the ordinary driveway/sidewalk cook."""
    rows=plan.get('industrialYards',[])
    if not rows:return []
    source=geo.STRtree([p.buffer(.5) for p in survey.footprints.geometries])
    industry=geo.STRtree([p for p,t in zip(survey.footprints.geometries,survey.tags) if t.get('building')=='industrial'])
    anchors=plan.get('missionAnchors',{})
    occupied=geo.STRtree([*getattr(survey,'entrance_paths',[]),*[p.buffer(1.5) for p in survey.doors.geometries],
        *[b.approach(road).buffer(.8) for b in bays],*getattr(survey,'private_driveways',[]),
        *[g.buffer(w+.5,cap_style='flat') for g,w in service_lanes(survey)],
        *[p.buffer(.5) for _,p,_ in survey.controls],*[p.buffer(.5) for p,_ in survey.uses],
        *[p.buffer(2.5) for p,_ in survey.kerbs],*[p.buffer(2.0) for _,p,t in survey.ways if t.get('footway')=='crossing'],
        *[geo.Point(p).buffer(.8) for p in trees],*[p.buffer(6) for p in survey.public_parks],*[p for p,k in survey.cover if k!='grass'],
        *[geo.LineString(points).buffer(1.35) for points in anchors.get('walks',{}).values()],
        *[geo.Point(row['position']).buffer(6.) for row in anchors.get('parked',{}).values()],survey.transport.ground_reserve])
    streets={r['name']:(geo.LineString(r['points']),plan['profiles'][r['profile']]['width']) for r in plan['roads']}
    accepted=[];keys=set()
    for r in rows:
        key=r['id'];kind=r['kind'];zone=r['district'];street_record=streets.get(r['street'])
        points=np.asarray(r['points'],float);access=np.asarray(r['access'],float)
        if (key in keys or kind not in PROFILES or zone not in ('West Port','South Port') or street_record is None
                or points.shape!=(4,2) or access.shape!=(2,2) or not np.isfinite(points).all() or not np.isfinite(access).all()):
            raise ValueError(f'Invalid industrial yard identity: {key}')
        keys.add(key)
        street,road_width=street_record
        if road_width<(6 if kind=='workshop' else 12):raise ValueError(f'Road too narrow for yard program: {key}')
        a,b,c,d=points;w=float(np.linalg.norm(b-a));depth=float(np.linalg.norm(d-a));minimum_w,minimum_d,radius=PROFILES[kind]
        if w<minimum_w or depth<minimum_d or w>90 or depth>105:raise ValueError(f'Invalid yard dimensions: {key}')
        u=(b-a)/w;v=(d-a)/depth;origin=(a+b)/2
        if abs(u@v)>.0001 or np.linalg.norm(c-b-d+a)>.001:raise ValueError(f'Yard must be an orthogonal rectangle: {key}')
        yard=geo.Polygon(points);lane=geo.LineString(access);pad=lane.buffer(ACCESS/2,cap_style='flat')
        start,end=access
        # Last station is inside the edge; the crossing meets the named ground
        # road, the current sidewalk, and the actual compound in that order.
        if ((end-start)@v<lane.length*.98 or abs((end-origin)@u)>.2 or not 1< (end-origin)@v <8
                or lane.length<5 or lane.length>85 or not road.covers(geo.Point(start))
                or street.distance(geo.Point(start))>10 or not walk.intersects(lane) or not yard.covers(geo.Point(end))
                or road.intersection(pad).area>ACCESS*1.1 or yard.intersects(road) or yard.intersects(walk)):
            raise ValueError(f'Invalid driveway connection: {key}')
        bounds=geo.box(*plan['autoDistricts'][zone]['bounds'])
        swept=yard.union(pad).buffer(.15)
        if (not bounds.covers(yard) or not survey.frame.covers(swept) or not industry.query(yard,predicate='dwithin',distance=32).size
                or source.query(swept,predicate='intersects').size or occupied.query(swept,predicate='intersects').size
                or any(old.area.union(old.lane.buffer(ACCESS/2,cap_style='flat')).dwithin(swept,2) for old in accepted)):
            raise ValueError(f'Yard conflicts with existing parcel/access/obstacle: {key}')
        # Broad vehicles cannot be aligned to wildly different corner heights.
        pts=np.vstack((points,(points+np.roll(points,-1,axis=0))/2,yard.centroid.coords,access))
        heights=[city.elevation(p) for p in pts]
        if max(heights)-min(heights)>.3:raise ValueError(f'Yard gradient too high: {key}')
        turn=origin+v*depth*(.30 if kind in PLANT_PROGRAMS else .48)
        clear=geo.Point(turn).buffer(radius,quad_segs=12).union(geo.LineString([start,turn]).buffer(ACCESS/2,cap_style='flat')).intersection(yard)
        if not yard.covers(geo.Point(turn).buffer(radius+.15)):raise ValueError(f'No turning apron: {key}')
        accepted.append(Yard(key,kind,zone,yard,lane,origin,u,v,w,depth,clear))
        survey.ways.append((None,lane,dict(highway='service',width=str(ACCESS),access='private')))
    return accepted


def attach_surfaces(survey,road,walk,grass,yards):
    """Keep the old global lawn overlay untouched; yards replace only local hard ground."""
    if not yards:return geo.Polygon()
    pads=[y.lane.buffer(ACCESS/2,cap_style='flat').difference(road) for y in yards]
    footprint=geo.union_all([y.area for y in yards]+pads)
    overlap=footprint.intersection(grass).area
    if overlap>.01:raise ValueError(f'Industrial yard conflicts with existing lawn ({overlap:.2f}m²)')
    survey.private_driveways.extend(pads)
    survey.cover.extend((y.area,'yard') for y in yards)
    return geo.union_all([p.intersection(walk) for p in pads])


def furnish(plan,survey,road,walk,bays,trees,grass,city,yards):
    """Matched storage rows and loading equipment on the outer apron.

    Return old-format fixtures plus photo-paint geometry. Full truck aisles
    are clearance reservations, not invisible collision hulls.
    """
    if not yards:return [],[],[],{}
    records=catalog()
    existing=[*survey.waterfront_props,*survey.decorations]
    place=Placement(survey,road,walk,bays,trees,grass,existing,records,plan.get('missionAnchors',{}))
    props=[];hulls=[];markings=[];report={}
    existing_solid=geo.STRtree([*[prop_outline(p,records) for p in existing],*[geo.Point(p).buffer(.4) for p in trees]])
    for y in yards:
        rng=random.Random(f"{plan['seed']}:industrial-yard:{y.key}")
        counts=Counter();before=len(props);occupied=[]
        access=y.lane.buffer(ACCESS/2,cap_style='flat').union(y.clear)
        if existing_solid.query(access,predicate='intersects').size:
            raise ValueError(f'Existing prop/trunk blocks working yard access: {y.key}')
        mirror=rng.choice((-1,1))
        def add(model,x,z,yaw=None,variant=0,required=False):
            at=y.at(x,z);is_decor=model in records
            row=dict(kind='decoration' if is_decor else model,point=list(map(float,at)),yaw=float(y.yaw if yaw is None else yaw),scale=1)
            if is_decor:row.update(model=model,variant=records[model]['id'],domain='industrial',district=y.district)
            else:row['variant']=variant
            hull=prop_outline(row,records);safe=hull.buffer(.02 if model=='dockFence' else .18,quad_segs=2)
            xy=np.asarray(hull.exterior.coords);heights=[city.elevation(p) for p in xy]
            fits=(y.area.covers(safe) and not y.clear.intersects(safe) and not survey.transport.ground_reserve.intersects(safe)
                 and not place.static.query(safe,predicate='intersects').size and not any(safe.intersects(h) for h in hulls)
                 and max(heights)-min(heights)<=.12)
            if not fits:
                if required:raise ValueError(f'Cannot fit required {model} in {y.key}')
                return False
            hulls.append(hull);occupied.append(hull);props.append(row);counts[model]+=1
            return row
        def container(x,z,large,stack):
            variant=rng.randrange(4)+(4 if large else 0)
            row=add('container',x,z,variant=variant,required=True)
            if stack:
                props.append(dict(row,deckLevel=float(city.elevation(row['point']))+2.59))
                counts['container']+=1;counts['upper']+=1
        if y.kind=='tankFarm':
            # Two contrasting storage vessels behind a clear delivery apron.
            add('industrialTankLow',-y.width*.24,y.depth-14.,y.yaw+math.pi,required=True)
            add('industrialTankTall',y.width*.24,y.depth-13.,y.yaw+math.pi,required=True)
        elif y.kind=='siloPlant':
            # A row of three genuine tall silos, independently shaded and
            # sharing the same maintenance aisle, not a row of texture boxes.
            for x in (-11.,0.,11.):add('industrialSilo',x,y.depth-8.,y.yaw+math.pi,required=True)
        elif y.kind=='container':
            # Three bays per flank, alternating 20/40ft loads; both flanks
            # face the same traffic aisle; no stacked lengths mismatch.
            for i,side in enumerate((-1,1)):
                for j,z in enumerate((13.,30.,47.)):
                    container(side*(y.width/2-5.),z,(j+i)%2==0,(j+i)%3==1)
        elif y.kind=='freight':
            for side in (-1,1):
                for z in (14.,35.):container(side*(y.width/2-4.),z,False,False)
        else:
            container(mirror*(-y.width/2+3.4),y.depth-9.,False,False)
        # Landmark compounds need a clear service area; their built-in pipes
        # and ladders supply industrial scale without waste/pallet clutter.
        if y.kind in PLANT_PROGRAMS:
            add('utility',-y.width/2+2.7,6.)
            add('dumpster',y.width/2-2.7,6.)
        # Working clusters are together on one apron edge: forks are directed
        # at the pallet load, waste/tire piles stay behind the storage corner.
        if y.kind not in PLANT_PROGRAMS:
            x=y.width/2-4.0;z=y.depth-5.0
            for name,xx,zz in [('palletStack',x,z),('palletStack',x-2.0,z),('barrelCluster',x+0.9,z-2.6),
                               ('utility',x+1.6,z-1.0),('dumpster',-y.width/2+3.4,5.0),('tirePile',-y.width/2+5.7,5.0)]:
                add(name,mirror*xx,zz)
            add('dockForklift',mirror*(x-4.0),z-5.0,required=True)
        # Joined L-shaped back-corner fences enclose the storage shoulders.
        # Two short runs meet at a real corner rather than standing as
        # unrelated fragments. The front and central apron remain open.
        for side in (-1,1):
            outer=y.width/2-1.
            count=3 if y.kind!='workshop' and side==mirror else 2
            for j in range(count):
                add('dockFence',side*outer,y.depth-3.20-j*4.12,y.yaw+math.pi/2,required=True)
            for j in range(2):
                add('dockFence',side*(outer-2.20-j*4.12),y.depth-1.,required=True)
        # Three-sided loading stand markings beside the storage, never over
        # a collider or central turning circle. Use existing road paint.
        for side in (-1,1):
            for z in (5.,y.depth-9.):
                x=side*(y.width/2-8.5)
                points=[y.at(x-side*1.7,z-2.0),y.at(x+side*1.7,z-2.0),y.at(x+side*1.7,z+2.0),y.at(x-side*1.7,z+2.0)]
                paint=geo.LineString(points).buffer(.075,cap_style='flat',join_style='mitre')
                if y.area.covers(paint) and not y.clear.intersects(paint) and not any(paint.intersects(h) for h in occupied):markings.append((paint,STRIPE))
        if y.kind in PLANT_PROGRAMS:
            expected=2 if y.kind=='tankFarm' else 3
            actual=sum(counts[name] for name in ('industrialTankLow','industrialTankTall','industrialSilo'))
            if actual!=expected:raise ValueError(f'Incomplete skyline compound: {y.key}')
        elif len(props)-before<10 or counts['palletStack']<1 or counts['dockFence'] not in (8,9):
            raise ValueError(f'Incomplete working compound: {y.key}, {counts}')
        report[y.key]=dict(kind=y.kind,area=round(y.area.area,2),driveLength=round(y.lane.length,2),
                           clearArea=round(y.clear.area,2),occupied=round(sum(h.area for h in occupied),2),models=dict(counts))
    return [p for p in props if p['kind']!='decoration'],[p for p in props if p['kind']=='decoration'],markings,report
