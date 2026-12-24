"""Deterministic, context-specific fixture arrangements on the actual city geometry.

Each proposal has a measured footprint, a named context and a clear surface.
Public furniture uses the curb edge (or a real surplus sidewalk), leaving a
1.8 metre pedestrian lane; nobody dresses a building by blocking its address.
The model ID is permanent: do not reorder the manifest's IDs once shipped.
"""
from collections import Counter, defaultdict
from pathlib import Path
import json
import math
import random

import numpy as np
import shapely as geo
from shapely.ops import nearest_points
from shapely.affinity import rotate, translate
from city.streets.network import axis, right
from city.streets.driveways import service_lanes
from city.waterfront import prop_outline as waterfront_outline

MANIFEST = Path(__file__).resolve().parents[4]/'games/harbor-district/data/street-props/decorations.json'
OLD = dict(hydrant=(.29,.223),meter=(.117,.094),news=(.285,.25),phone=(.305,.247),stop=(.23,.095),
           bin=(.278,.278),bench=(.94,.32),palm=(2.05,2.05),bollard=(.10,.10),lamp=(.24,.24))


def catalog():
    data=json.loads(MANIFEST.read_text())
    if data['version']!=1: raise ValueError('Unsupported decoration manifest')
    rows=data['models']
    records={r['name']:r for r in rows}
    if len(records)!=len(rows) or len({r['id'] for r in rows})!=len(rows): raise ValueError('Duplicate decoration ID/name')
    for r in rows:
        w,d=r['half']; h=r['height']
        if type(r['id']) is not int or not 0<=r['id']<256 or min(w,d,h)<=0 or not np.isfinite([w,d,h]).all():
            raise ValueError(f'Invalid decoration: {r}')
    return records


def prop_outline(item,records=None):
    """The placement envelope, not necessarily every individual solid."""
    kind=item['kind']; model=item.get('model',kind); scale=item.get('scale',1)
    if kind=='shelter':
        w,d=item['size']; box=geo.box(-w/2,-.06,w/2,d-.06)
    elif kind=='decoration' or kind in OLD:
        half=(records or catalog())[model]['half'] if kind=='decoration' else OLD[kind]
        w,d=np.asarray(half)*scale;box=geo.box(-w,-d,w,d)
    else:
        return waterfront_outline(item)
    return translate(rotate(box,-math.degrees(item['yaw']),origin=(0,0)),*item['point'])


class Placement:
    def __init__(self,survey,road,walk,bays,trees,grass,fixtures,records,anchors):
        self.survey,self.road,self.walk,self.grass=survey,road,walk,grass
        for mask in (road,walk,grass,survey.frame):geo.prepare(mask)
        self.records=records
        self.static=geo.STRtree([*survey.footprints.geometries,*[b.footprint(.8,front=-10) for b in bays],
            *[g.buffer(.45) for g in getattr(survey,'entrance_paths',[])],
            *[g.buffer(1.9) for g in survey.doors.geometries],
            *[p.buffer(.7) for p in getattr(survey,'private_driveways',[])],
            *[p.buffer(w+.5,cap_style='flat') for p,w in service_lanes(survey)],
            *[g.buffer(2.2) for _,g,t in survey.ways if t.get('footway')=='crossing'],
            *[p.buffer(1.25) for p,t in survey.kerbs],
            *[geo.Point(p).buffer(.65) for p in trees],
            *[p.buffer(.50) for _,p,_ in survey.controls],
            *[p.buffer(.95 if t.get('amenity')=='bench' else .45) for p,t in survey.uses],
            *[g for g,_ in survey.shelters],*[p.buffer(.65) for p,_ in survey.obstacles],
            *[prop_outline(p,records) for p in fixtures],
            *[geo.LineString(points).buffer(1.35) for points in anchors.get('walks',{}).values()],
            *[geo.Point(row['position']).buffer(6.) for row in anchors.get('parked',{}).values()]])
        self.water=geo.union_all([g for g,k in survey.cover if k=='water']);geo.prepare(self.water)
        self.hulls=defaultdict(list);self.props=[];self.stats=defaultdict(Counter);self.district_stats=defaultdict(Counter)
        self.positions=defaultdict(list)

    def propose(self,name,at,yaw,domain,zone,area,*,size=None,behind=None,parcel=None,half_clear=.18,spacing=0):
        rec=self.records.get(name)
        item=dict(kind='decoration' if rec else name,model=name,point=list(map(float,at)),yaw=float(yaw),
                  scale=1,domain=domain,district=zone)
        if rec: item['variant']=rec['id']
        if size:item['size']=size
        hull=prop_outline(item,self.records); clear=hull.buffer(half_clear,quad_segs=2)
        if parcel is not None and not parcel.covers(clear):return False
        if spacing and any(np.linalg.norm(np.asarray(at)-p)<spacing for p in self.positions[name]):return False
        if not self.survey.frame.covers(clear) or not area.covers(clear) or self.road.intersects(clear) or self.water.intersects(clear):return False
        if self.static.query(clear,predicate='intersects').size:return False
        # All parts of a new assembly share an occupied placement envelope.
        xmin,zmin,xmax,zmax=np.floor(np.array(clear.bounds)/16).astype(int)
        cells=[(x,z) for x in range(xmin,xmax+1) for z in range(zmin,zmax+1)]
        if any(clear.intersects(other) for key in cells for other in self.hulls[key]):return False
        if behind is not None:
            # Keep the cycle/pedestrian lane clear not just of this prop, but
            # ensure it is a real contiguous paved rectangle behind the curb.
            if not self.walk.covers(behind) or self.road.intersects(behind) or self.static.query(behind,predicate='intersects').size:return False
            bx,bz,ex,ez=np.floor(np.asarray(behind.bounds)/16).astype(int)
            if any(behind.intersects(other) for x in range(bx,ex+1) for z in range(bz,ez+1) for other in self.hulls[x,z]):return False
            for x in range(bx,ex+1):
                for z in range(bz,ez+1):self.hulls[x,z].append(behind)
        for key in cells:self.hulls[key].append(hull)
        self.positions[name].append(np.asarray(at));self.props.append(item);self.stats[domain][name]+=1;self.district_stats[zone][name]+=1
        return True


def serves_shop(point,tangent,outward,half,width,shops,road):
    """The tenant is on this side and within this frontage, not across a street."""
    probe=point+outward*(half+width/2)
    for k in shops.query(geo.Point(probe),predicate='dwithin',distance=14):
        tenant=shops.geometries[k]; delta=np.asarray(tenant.coords[0])-point
        if (delta@outward>half+width-.25 and abs(delta@tangent)<8 and
                road.disjoint(geo.LineString([probe,tenant.coords[0]]))):return True
    return False


def bearing(v):return math.atan2(v[0],v[1])

def local_seeds(plan):
    return plan.get('urbanDesign',{}).get('localDecorationSeeds',False)

def entity_rng(plan,purpose,*identity):
    # Separate stochastic decisions from unrelated entity iteration order.
    # Geometry is canonicalized at the caller; street stations are measured
    # in the named authored line and therefore don't shift on a new street.
    return random.Random(json.dumps([plan['seed'],'decorations-v2',purpose,*identity],separators=(',',':'),sort_keys=True))



def waste_furnishings(plan,place,dry,green,district):
    """Furnish side and service yards, never a main address, curb or travel aisle.

    Run after the original decoration proposals using a separate seed. Adding
    the waste kit does not shuffle any of the approved street furniture.
    """
    survey=place.survey
    rng=random.Random(f"{plan['seed']}:waste-v1")
    localized=local_seeds(plan)
    access=geo.union_all([place.road,*[g.buffer(w,cap_style='flat') for g,w in service_lanes(survey)]])
    hard=dry.difference(place.grass);geo.prepare(hard)

    def approach(at,limit):
        p=geo.Point(at)
        if access.distance(p)>limit:return False
        # The bin must be reachable from the frontage/service lane without
        # driving the shortest access route through a building footprint.
        q=nearest_points(p,access)[1]
        if p.distance(q)<.05:return False
        return not survey.footprints.query(geo.LineString([p,q]),predicate='intersects').size

    def candidates(shape,name,*,rear_only=False):
        coords=np.asarray(shape.exterior.coords);edges=[]
        for i,(a,b) in enumerate(zip(coords[:-1],coords[1:])):
            u=b-a;length=np.linalg.norm(u)
            if length<2*place.records[name]['half'][0]+.7 or (rear_only and i==0):continue
            u/=length;n=-right(u) if shape.exterior.is_ccw else right(u)
            # Ignore the street-facing side if a useful rear/flank is
            # available. Every candidate still goes through actual masks.
            mid=geo.Point((a+b)/2)
            edges.append((place.road.distance(mid),a,b,n,u))
        edges.sort(key=lambda e:-e[0])
        half=place.records[name]['half']
        for _,a,b,n,u in edges:
            for fraction in rng.sample((.22,.50,.78),3):
                for margin in (.42,.8,1.35):
                    at=a+(b-a)*fraction+n*(half[1]+margin)
                    yield at,bearing(n),u

    # Individual household wheeled bins tuck against side or rear walls.
    for site in getattr(survey,'infill_sites',[]):
        if site.use not in ('villa','bungalow','cottage','shack'):continue
        if localized:rng=entity_rng(plan,'house-waste',site.district,site.use,site.shape.normalize().wkb_hex)
        if rng.random()>(.45 if site.use in ('villa','bungalow') else .70):continue
        domain='estate' if site.use=='villa' else 'residential' if site.use=='bungalow' else 'working-class'
        for at,yaw,_ in candidates(site.shape,'wheelieBin',rear_only=True):
            if place.propose('wheelieBin',at,yaw,domain,site.district,dry,parcel=site.parcel,spacing=4,half_clear=.14):
                break

    # Shared apartment/commercial skips and industrial recycling pairs.
    # Work from real solid footprints instead of scattering them randomly
    # on foreground sidewalks. Doors, garages, service lanes, paths,
    # crossings, trees and pre-existing props are all reserved by Placement.
    for shape,tags in zip(survey.footprints.geometries,survey.tags):
        use=tags.get('building')
        chance={'industrial':.75,'warehouse':.70,'retail':.35,'commercial':.35,
                'apartments':.32,'office':.16,'hotel':.20}.get(use,0)
        if not chance or shape.geom_type!='Polygon' or shape.area<55:continue
        if localized:rng=entity_rng(plan,'building-waste',use,shape.normalize().wkb_hex)
        if rng.random()>=chance:continue
        zone=district(shape.centroid.coords[0])
        domain='industrial' if use in ('industrial','warehouse') else 'residential' if use=='apartments' else 'commercial'
        name=rng.choice(('dumpster','recycleDumpster'))
        for at,yaw,along in candidates(shape,name):
            # Leave at least 18 cm on the actual bin envelope before
            # any neighbor, while the truck lane itself stays empty.
            if not approach(at,18):continue
            if place.propose(name,at,yaw,domain,zone,hard,spacing=13,half_clear=.18):
                if use in ('industrial','warehouse') and rng.random()<.48:
                    other='recycleDumpster' if name=='dumpster' else 'dumpster'
                    for direction in (1,-1):
                        neighbor=at+direction*along*2.35
                        if approach(neighbor,18) and place.propose(other,neighbor,yaw,domain,zone,hard,spacing=11,half_clear=.18):
                            break
                break

    # Cargo apron collection points at the landward edge, not its central
    # container/crane aisles. Existing cargo/gantry geometry is reserved.
    yards=geo.union_all([g for g,k in survey.cover if k=='yard']);geo.prepare(yards)
    for x0,z0,x1,z1 in plan.get('waterfront',{}).get('cargoYards',[]):
        for name,z in [('dumpster',z0+3.0),('recycleDumpster',z1-3.0)]:
            for x in (x0+2.2,x0+6.5,x0+10.5):
                if approach([x,z],18) and place.propose(name,[x,z],-math.pi/2,'industrial','South Port',yards,spacing=11):
                    break


def coastal_tree_sites(trees,grass,sand):
    """Return original palm placements and kept ordinary tree locations.

    Sand-grown palms are a material decision, not an X/Z-specific placement.
    The existing coastal verge policy is retained for compatibility.
    """
    # Convert some existing valid coastal tree sites; use the same trunk
    # location, never add a palm on top of a deciduous tree.
    candidates=[]; tree_points=geo.STRtree([geo.Point(p) for p in trees]); last=[]
    # Path furnishing proposes temperate trees. On actual sand, retain only
    # suitably separated palm sites, leaving open recreation and views.
    sand_sites={i for i,p in enumerate(trees) if sand.covers(geo.Point(p))}
    for i,(x,z) in sorted(enumerate(trees),key=lambda row:(row[1][1],row[1][0])):
        if i not in sand_sites and not (815<x<865 and -500<z<500):continue
        p=geo.Point(x,z); at=np.array([x,z])
        if any(np.linalg.norm(at-q)<17 for q in last):continue
        area=sand if i in sand_sites else grass
        if not area.covers(p.buffer(2.5)) or tree_points.query(p,predicate='dwithin',distance=3.0).size>1:continue
        candidates.append(i);last.append(at)
    converted=[]
    removed=set(candidates)|sand_sites
    for i in candidates:
        converted.append(dict(kind='palm',model='palm',point=list(map(float,trees[i])),yaw=0.,scale=1,domain='seaside',district='Beachfront'))
    return converted,[p for i,p in enumerate(trees) if i not in removed]


def populate(plan,survey,road,walk,bays,trees,grass,fixtures=(),*,elevation=None):
    """Use actual lots/park bounds and curb geometry, not a random grid of clutter."""
    if 'autoDistricts' not in plan or not plan.get('decorations',True):return [],{}
    records=catalog()
    sand=geo.union_all([shape for shape,kind in survey.cover if kind=='sand'])
    converted,ordinary=coastal_tree_sites(trees,grass,sand)
    trees[:]=ordinary
    place=Placement(survey,road,walk,bays,trees,grass,[*fixtures,*converted],records,plan.get('missionAnchors',{}))
    place.props.extend(converted); place.stats['seaside']['palm']+=len(converted); place.district_stats['Beachfront']['palm']+=len(converted)
    place.positions['palm'].extend(np.array(p['point']) for p in converted)
    crossroads=geo.STRtree([g for _,g,t in survey.ways if t.get('footway')=='crossing'])
    shops=geo.STRtree([p for p,t in survey.uses if t.get('shop')])
    seed=plan['seed'];rng=random.Random(f'{seed}:decorations-v1')
    localized=local_seeds(plan)
    zones=[(name,geo.box(*d['bounds'])) for name,d in plan['autoDistricts'].items()]
    def district(p):return next((name for name,g in zones if g.covers(geo.Point(p))),'Original core')
    def use_at(p):
        idx=survey.footprints.nearest(geo.Point(p));return survey.tags[idx]['building'] if idx is not None else ''
    green=grass.difference(walk);geo.prepare(green)
    dry=survey.frame.difference(walk).difference(place.water);geo.prepare(dry)
    # House-specific clusters. The actual address and all driveways are
    # reserved. Reach toward the street while remaining in this parcel.
    for site in getattr(survey,'infill_sites',[]):
        role=site.use
        if role not in ('villa','bungalow','cottage','shack','industrial'):continue
        if localized:rng=entity_rng(plan,'premises',site.district,role,site.shape.normalize().wkb_hex)
        a,b=np.asarray(site.shape.exterior.coords[:2]);t=(b-a)/np.linalg.norm(b-a);out=-right(t)
        front=(a+b)/2; yaw=bearing(out);zone=site.district
        if role in ('villa','bungalow'):
            names=[]
            if rng.random()<.66:names.append(('yardMailbox',rng.uniform(.7,1.7)))
            if rng.random()<.54:names.append(('stonePlanter',rng.uniform(1.0,2.1)))
            # The front lot boundary is not the wall: the boundary sits at
            # the verge. Use actual matched fence and gate spans beside the
            # address, leaving the central door/driveway completely open.
            if role=='villa' and rng.random()<.67:
                frontlot=geo.Polygon([a-t*2,b+t*2,b+t*2+out*16,a-t*2+out*16]);geo.prepare(frontlot)
                for f in rng.sample((.22,.78),2):
                    side=-1 if f<.5 else 1
                    q=a+(b-a)*f
                    ray=geo.LineString([q,q+out*16]);hit=ray.intersection(walk)
                    if hit.is_empty:continue
                    end=np.asarray(nearest_points(geo.Point(q),hit)[1].coords[0])
                    pos=end-out*.55
                    # Gate is optional and is never freestanding: the fence
                    # wing must fit first, then the attached same-style span.
                    if place.propose('estateFence',pos,yaw,'estate',zone,green,parcel=frontlot,spacing=4,half_clear=.09):
                        wing=pos+side*t*3.48
                        place.propose('estateGate',wing,yaw,'estate',zone,green,parcel=frontlot,spacing=4,half_clear=.10)
                        break
            domain='estate' if role=='villa' else 'residential';area=green
        elif role in ('cottage','shack'):
            names=[]
            if rng.random()<.56:names.append(('refuseBags',.6))
            if rng.random()<.60:names.append(('yardMailbox',.75))
            if rng.random()<.36:names.append(('clothesline',.55))
            if rng.random()<.22:names.append(('tirePile',.6))
            domain='working-class';area=green
        else:
            # By the loading flank, never across its garage or drive access.
            if rng.random()>.65:continue
            names=[('utility',.6),('barrelCluster',.75),('palletStack',.65),('tirePile',.6)][:rng.randint(2,4)]
            if rng.random()<.17:names.append(('parkingBarrier',1.0))
            domain='industrial';area=dry
        domain_area=area;geo.prepare(site.parcel)
        for name,reach in names:
            # Front corners or side strips, not the door's central path.
            fs=list(rng.sample((.12,.25,.76,.9),4)); tried=[]
            for f in fs if name!='clothesline' else ():
                for offset in (reach,reach+.7,reach+1.5):
                    tried.append((a+(b-a)*f+out*offset,yaw))
            if domain in ('working-class','industrial'):
                for edge in list(zip(np.asarray(site.shape.exterior.coords[:-1]),np.asarray(site.shape.exterior.coords[1:]))) [1:]:
                    aa,bb=edge; length=np.linalg.norm(bb-aa)
                    if length<1.6:continue
                    u=(bb-aa)/length; n=-right(u)
                    if name=='clothesline':
                        tried.extend((aa+(bb-aa)*fraction+n*off,bearing(n)) for fraction in (.5,.32,.68) for off in (.45,.60,.75))
                    else:tried.append(((aa+bb)/2+n*(reach+.65),bearing(n)))
            for at,y in tried:
                if place.propose(name,at,y,domain,zone,domain_area,parcel=site.parcel,spacing=1.5):break
    # Reuse the original street models first. Inspect real crosswalks, public
    # surface and street profile. Wide commercial streets also allow tables.
    for row in plan['roads']:
        line=geo.LineString(row['points']);rule=plan['profiles'][row['profile']];half=rule['width']/2
        for sign,w in ((-1,rule['sidewalks'][0]),(1,rule['sidewalks'][1])):
            if w<2.8:continue
            for d in np.arange(11,line.length-6,18):
                if localized:rng=entity_rng(plan,'street',row['name'],sign,round(float(d),3))
                p=np.asarray(line.interpolate(d).coords[0]);u=axis(line,d);out=right(u)*sign
                if abs(axis(line,d-2)@axis(line,d+2))<.96:continue
                q=p+out*(half+w/2);zone=district(q);use=use_at(p+out*(half+w+6))
                commercial=use in ('retail','apartments','hotel','office') or zone in ('Original core','Ocean Downtown','West Market','Seaside Quarter')
                domain='commercial' if commercial else 'industrial' if 'Port' in zone or zone=='Dock Head' else 'working-class' if zone=='Mill Courts' else 'residential'
                options=[]
                if commercial:
                    options+=['hydrant','meter' if rule.get('parking') else 'hydrant','news','phone','bin','bikeRack','stonePlanter']
                    # Only actual tenant addresses on this frontage justify café seating.
                    # Generic nearest footprint, apartment or blind corner is not enough.
                    if w>=4.0 and serves_shop(p,u,out,half,w,shops,road):options+=['cafeSet']*3
                elif domain=='industrial':options=['hydrant','utility','bollard','bin']
                else:options=['hydrant','bin','utilityPole' if domain=='working-class' else 'hydrant']
                if rule['width']>=12 and w>=4.5:options+=['stop','shelter']
                # Stable varied opportunities, density kept lower on local lanes.
                if rng.random()>(.80 if commercial else .45):continue
                near_corner=crossroads.query(geo.Point(q),predicate='dwithin',distance=13).size
                name='hydrant' if near_corner and rng.random()<.58 else rng.choice(options);size=(3.4,1.4) if name=='shelter' else None
                hy,dep=(size[0]/2,size[1]) if size else records[name]['half'] if name in records else OLD[name]
                # Models face the road. Move the widest part against its
                # curb strip, then test a full 1.8m clear paved lane behind it.
                clearance=.35+dep
                at=p+out*(half+clearance)
                if size:
                    at=p+out*(half+.18+size[1]); behind_at=at+out*1.1
                else:behind_at=at+out*(dep+1.12)
                normal=-out;angle=bearing(normal)
                lane=geo.Polygon(behind_at+np.array([[-1,-1],[1,-1],[1,1],[-1,1]])@np.stack([u*(hy+.35),out*.9]))
                if name=='utilityPole':
                    # Crossarms carry wires across the pole's axis, not along
                    # the kerb. High arms need not occupy the pedestrian lane.
                    at=p+out*(half+1.12);angle=bearing(u)
                    behind_at=at+out*1.25
                    lane=geo.Polygon(behind_at+np.array([[-1,-1],[1,-1],[1,1],[-1,1]])@np.stack([u*.75,out*.9]))
                spacing={'hydrant':60,'meter':10,'news':115,'phone':145,'stop':160,'shelter':160,'utilityPole':34,'bin':26,'cafeSet':18}.get(name,9)
                place.propose(name,at,angle,domain,zone,walk,size=size,behind=lane,spacing=spacing,half_clear=.10)
    # Parks and seaside have an identifiable destination off the main footway.
    for bounds in plan.get('parks',[]):
        if localized:rng=entity_rng(plan,'park',bounds)
        park=geo.box(*bounds);zone=district(park.centroid.coords[0]);area=green.intersection(park);geo.prepare(area)
        path=walk.intersection(park)
        if path.is_empty:continue
        for name in (['parkFountain'] if park.area>10500 and (zone in ('Original core','Ocean Downtown','Ocean Heights','Beverly Ridge','West Gardens') or rng.random()<.40) else [])+(['parkSwing'] if zone in ('Mill Courts','West Gardens','Beverly Ridge') or rng.random()<.45 else [])+['stonePlanter']:
            success=False
            for _ in range(110):
                at=np.array([rng.uniform(bounds[0]+4,bounds[2]-4),rng.uniform(bounds[1]+4,bounds[3]-4)])
                p=geo.Point(at);distance=path.distance(p)
                if not 3.0<distance<15:continue
                toward=np.asarray(nearest_points(p,path)[1].coords[0])-at
                if place.propose(name,at,bearing(toward), 'park',zone,area,spacing=10):success=True;break
    sand=geo.union_all([g for g,k in survey.cover if k=='sand']);geo.prepare(sand)
    for x,z in plan.get('waterfront',{}).get('picnicGroups',[]):
        for name,area in [('beachShower',sand),('bin',sand)]:
            for dz in (-5,5,-8,8):
                at=[x+5,z+dz];
                if place.propose(name,at,math.pi/2,'seaside','Beachfront',area,spacing=20):break
        # Tall coastal palms belong at the landward edge, not in the sea.
        for dx in (-5,-11,-17):
            for dz in (-9,9,16):
                if place.propose('palm',[x+dx,z+dz],0,'seaside','Beachfront',green,spacing=7):break
    for x,z in plan.get('waterfront',{}).get('lifeguardPoints',[]):
        for dx in (-3,-6,3):
            if place.propose('lifeguardStand',[x+dx,z+3],math.pi/2,'seaside','Beachfront',sand,spacing=60):break
    yards=geo.union_all([g for g,k in survey.cover if k=='yard']);geo.prepare(yards)
    for x0,z0,x1,z1 in plan.get('waterfront',{}).get('cargoYards',[]):
        for z in (z0+4,z1-4):
            for x in (x0+24,x1-24):
                for name,dx,dz in [('utility',0,0),('barrelCluster',2,1.8),('palletStack',-2,1.1)]:
                    place.propose(name,[x+dx,z+dz],0,'industrial','South Port',yards,spacing=4)
    from city.utility_lines import complete_runs
    complete_runs(place,plan,district)
    waste_furnishings(plan,place,dry,green,district)
    from city.public_spaces import populate_public_spaces
    public=populate_public_spaces(plan,place,green,district,elevation=elevation)
    return place.props,{"domains":{k:dict(v) for k,v in place.stats.items()},
                        "districts":{k:dict(v) for k,v in place.district_stats.items()},
                        "publicSpaces":public}
