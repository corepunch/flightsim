"""Seeded street-frontage infill for different neighborhood building types.

The authored road and land-use boundaries remain the authority. A candidate
building, its private parcel and its street-facing entry corridor are tested
against the actual road/sidewalk union, not an imaginary regular block grid.
"""
from collections import Counter
from dataclasses import dataclass
import random

import numpy as np
import shapely as geo
from shapely.ops import substring
from city.streets.network import axis, right


@dataclass(frozen=True)
class Site:
    shape: object
    use: str
    floors: int
    roof: str
    storey: float
    district: str
    parcel: object


@dataclass(frozen=True)
class HomeDriveway:
    site: Site
    lane: object
    pad: object


# Width, depth, setback beyond pavement, side garden, floors, storey and
# roof families. Dimensions are local metres; setback and widths vary per lot.
PROFILES = {
    'villa': ((15,25),(12,23),(5,12),5,(1,2),3.25,('hipped','gabled','flat')),
    'bungalow': ((10,17),(9,14),(3,7),2.6,(1,1),3.1,('hipped','gabled')),
    'cottage': ((8,13),(7,12),(1.6,4.5),1.6,(1,2),3.05,('gabled','hipped')),
    'shack': ((6,9),(6,10),(.8,2.4),.9,(1,1),3.,('gabled','flat')),
    'apartments': ((14,25),(15,29),(.1,2.2),1.1,(3,6),3.45,('flat','mansard')),
    'office': ((23,41),(21,36),(.05,1.8),1.6,(5,13),3.65,('flat',)),
    'hotel': ((26,43),(23,33),(1,5),2.5,(4,9),3.65,('flat','hipped')),
    'retail': ((12,23),(11,19),(.03,.6),.9,(1,3),3.45,('flat','gabled')),
    'industrial': ((30,65),(23,53),(.02,.08),3.5,(1,2),5.4,('gabled','quadruple_saltbox','flat')),
}
# All shapes begin with the street edge; recessed wings are in the rear,
# preserving a usable door frontage and avoiding ornamental sliver triangles.
FORMS = {
    'bar': [(0,0),(1,0),(1,1),(0,1)],
    'left': [(0,0),(1,0),(1,.58),(.57,.58),(.57,1),(0,1)],
    'right': [(0,0),(1,0),(1,1),(.45,1),(.45,.65),(0,.65)],
    'step': [(0,0),(1,0),(1,.66),(.76,.66),(.76,1),(.24,1),(.24,.78),(0,.78)],
    'bay': [(.12,0),(.88,0),(.88,.16),(1,.16),(1,1),(0,1),(0,.16),(.12,.16)],
}


def site_candidates(plan, roads, road, walk, reserved, frame, transport_lots=None):
    """Return reproducible lots and per-zone rejected-candidate counts."""
    public = road.union(walk)
    geo.prepare(public)
    occupied = list(geo.get_parts(reserved))
    static = geo.STRtree(occupied)
    accepted = []
    stats = {}
    for name,zone in plan.get('autoDistricts',{}).items():
        boundary=geo.box(*zone['bounds'])
        if not frame.covers(boundary):
            raise ValueError(f'Neighborhood out of world: {name}')
        types=zone['mix']
        if any(t not in PROFILES or w<=0 for t,w in types.items()):
            raise ValueError(f'Invalid neighborhood mix: {name}')
        counts=Counter()
        for line,tags in roads:
            # Centerlines may be outside the zone even when frontage lies inside.
            if tags.get('name') not in zone['streets'] or not boundary.dwithin(line,100):
                continue
            half=float(tags['width'])/2
            for sign in (-1,1):
                width_walk=tags.get('sidewalks',(2,2))[0 if sign==1 else 1]
                rng=random.Random(f"{plan['seed']}:{name}:{tags.get('name')}:{tuple(line.coords)}:{sign}")
                d=12.
                while d<line.length-10:
                    use=rng.choices(list(types),weights=list(types.values()))[0]
                    widths,depths,setbacks,gap,floors,storey,roofs=PROFILES[use]
                    w,depth,setback=rng.uniform(*widths),rng.uniform(*depths),rng.uniform(*setbacks)
                    middle=d+w/2
                    # Advance even on rejection, keeping independent seeded spacing.
                    d+=w+2*gap+rng.uniform(0,2)
                    if middle+w/2>line.length-10:
                        break
                    tangent=axis(line,middle)
                    # No building spans a sharp bend. The next interval has its own tangent.
                    if abs(axis(line,middle-w/2)@tangent)<.97 or abs(axis(line,middle+w/2)@tangent)<.97:
                        counts['bend']+=1; continue
                    outward=right(tangent)*sign
                    point=np.array(line.interpolate(middle).coords[0])
                    # Basis must be CCW so that edge 0 is the public frontage.
                    along=tangent*sign
                    start=point+outward*(half+width_walk+setback)-along*w/2
                    # Industrial sheds and shacks are predominantly simple bars;
                    # larger homes deliberately include short wings and bay projections.
                    options={'villa':('left','right','step','bay','bar'), 'bungalow':('bar','left','bay'),
                             'cottage':('bar','bar','left','right'), 'shack':('bar','bar','bar','left'),
                             'industrial':('bar','bar','bar','left')}.get(use,('bar','bar','left','right','step'))
                    form=rng.choice(options)
                    xy=np.asarray(FORMS[form])*[w,depth]
                    shape=geo.Polygon(start+xy@np.array([along,outward]))
                    parcel=shape.buffer(gap,join_style='mitre')
                    # A strip from actual center frontage must meet the sidewalk,
                    # and avoid both traffic and the candidate's neighbors.
                    door_mid=(np.asarray(shape.exterior.coords[0])+np.asarray(shape.exterior.coords[1]))/2
                    curb=door_mid-outward*(setback+.6)
                    access=geo.LineString([door_mid,curb]).buffer(1.,cap_style='flat').difference(shape)
                    if not boundary.covers(shape.buffer(.15)) or not frame.covers(parcel):
                        counts['boundary']+=1; continue
                    if public.intersection(shape).area>.001 or road.intersection(access).area>.005 or not walk.dwithin(geo.Point(curb),.2):
                        counts['public']+=1; continue
                    # New automatic lots must obey the same projected deck
                    # envelope as the final transport/building invariant.
                    # Underground tunnels are not a surface reservation.
                    if transport_lots is not None and transport_lots.intersects(shape):
                        counts['transport']+=1; continue
                    if static.query(parcel.union(access),predicate='intersects').size or any(parcel.intersects(p) or access.intersects(p) for p in occupied[len(static.geometries):]):
                        counts['occupied']+=1; continue
                    # Protect the new home's front walk against a later candidate.
                    occupied.append(parcel.union(access))
                    levels=rng.randint(*floors)
                    if 'floors' in zone and use in zone['floors']:
                        levels=rng.randint(*zone['floors'][use])
                    accepted.append(Site(shape,use,levels,rng.choice(roofs),storey,name,parcel))
                    counts[use]+=1
        stats[name]=dict(counts)
    return accepted,stats


def home_driveways(survey,road,walk,bays,seed):
    """Private parking aprons for homes with enough real front garden depth.

    This is surface parking, not an imaginary garage under a shallow house.
    Register curb cuts with the same driveway profile as business access.
    """
    from city.buildings.compiler import building_seed
    driveways=[]
    survey.home_parking=[]
    links=geo.STRtree(getattr(survey,'entrance_paths',[]))
    blocked=geo.STRtree([*survey.footprints.geometries,*[b.approach(road) for b in bays],
                         *[p for p,k in survey.cover if k!='grass']])
    roads=geo.STRtree([part for part in geo.get_parts(road.boundary)])
    for site in getattr(survey,'infill_sites',[]):
        if site.use not in ('villa','bungalow') or (building_seed(site.shape)^seed)%5==0:
            continue
        a,b=np.asarray(site.shape.exterior.coords[:2])
        tangent=(b-a)/np.linalg.norm(b-a)
        outward=-right(tangent)
        for f in (.22,.78):
            end=a+(b-a)*f+outward*.65
            ray=geo.LineString([end,end+outward*32])
            hits=roads.query(ray,predicate='intersects')
            if not len(hits):continue
            hit=ray.intersection(geo.union_all([roads.geometries[i] for i in hits]))
            if hit.is_empty:continue
            from shapely.ops import nearest_points
            curb=np.asarray(nearest_points(geo.Point(end),hit)[1].coords[0])
            # Extend half a metre onto pavement so the native curb cutter
            # detects the crossing. The parking envelope remains off the road.
            if np.linalg.norm(curb-end)<8.6:continue
            lane=geo.LineString([curb+outward*.6,end])
            pad=lane.buffer(1.65,cap_style='flat').difference(road)
            parking=pad.difference(walk)
            if parking.area<17 or blocked.query( parking,predicate='intersects').size or links.query(pad,predicate='intersects').size:
                continue
            if any(pad.dwithin(q,.45) for q in driveways):continue
            if not walk.intersects(lane) or not survey.frame.covers(pad):continue
            survey.ways.append((None,lane,dict(highway='service',width='3.3',access='private')))
            driveways.append(pad)
            survey.home_parking.append(HomeDriveway(site,lane,pad))
            break
    return driveways
