"""One honest, open car shelter on a real fitted private driveway.

Only after the existing city activity cook: neither a new route nor a
parking lot, and no removal of a tree, fixture, door or parking space.
The actual accepted driveway remains the authority for access.
"""
from collections import Counter
from dataclasses import dataclass
import numpy as np
import shapely as geo
from city.landscape import tree_trait,TREE_RADIUS,PALM_RADIUS,foliage_outline
from city.decorations import prop_outline,catalog
from city.streets.network import right
from city.transport import TUNNEL

# one-car flat zinc shelter, steel/concrete post dimensions in metres.
HALF_WIDTH=2.18
POST_HALF=.14
POST_INSET=.17
ROOF_THICKNESS=.24
HEADROOM=2.60

@dataclass(frozen=True)
class Carport:
    roof: object
    posts: tuple
    along: tuple
    soffit: float
    crest: float
    min_ground: float
    district: str
    home: str
    center: tuple
    access: tuple
    roof_half: tuple

    @property
    def volume(self):
        return self.roof,self.crest-self.min_ground,self.soffit-self.min_ground

    def layout(self):
        return dict(district=self.district,home=self.home,center=list(self.center),along=list(self.along),
                    access=[list(p) for p in self.access],postCenters=[list(p) for p in self.posts],
                    postHalf=POST_HALF,soffit=self.soffit,crest=self.crest,half=list(self.roof_half))


def rectangle(center,u,v,half_u,half_v):
    return geo.Polygon([center+x*u*half_u+z*v*half_v for x,z in ((-1,-1),(1,-1),(1,1),(-1,1))])


def fit(plan,survey,road,walk,city,trees,fixtures,obstacles,spaces,people,patrols,fleet):
    if not plan.get('urbanDesign',{}).get('homeCarports'):return [],{}
    from city.buildings.compiler import building_seed
    if not fleet:raise ValueError('Carports need the actual passenger fleet')
    half_car_width=max(float(m['halfSize'][0]) for m in fleet)
    half_car_length=max(float(m['halfSize'][1]) for m in fleet)
    vehicle_height=max(float(m['height']) for m in fleet)
    # Not a fake one-size parking symbol: the bay must fit this game's
    # longest and widest physical passenger body, with bumper clearance.
    half_length=max(2.85,half_car_length+.32)
    ingress_half=max(1.30,half_car_width+.20)
    headroom=max(HEADROOM,vehicle_height+.35)
    if ingress_half>=1.65 or headroom>3.1 or half_length>3.8:return [],{'unsupported fleet':1}
    records=catalog()
    # Protect existing structures (incl roof eaves), parks, the transport
    # envelope, final furnishings and every passenger curb stall.
    transport=getattr(survey,'transport',None)
    roofs=[q for span in transport.spans if span.mode!=TUNNEL for q in span.quads()] if transport else []
    static=[*survey.footprints.geometries,*[g for g in getattr(survey,'public_parks',[])],
            *roofs,*[g for g,k in survey.cover if k in ('water','sand','yard')],
            *getattr(survey,'entrance_paths',[]),*[p.buffer(1.9) for p in survey.doors.geometries],
            *obstacles,*[row[3] for row in spaces]]
    if transport:static.append(transport.ground_reserve)
    tree_traits=getattr(survey,'tree_traits',{})
    for p in trees:
        _,scale,model=tree_trait(tree_traits,p)
        static.append(geo.Point(p).buffer(TREE_RADIUS[model]*scale+.15))
    for row in fixtures:
        if row['kind']=='palm':
            idx=row.get('variant',0)
            radius=PALM_RADIUS[max(0,min(2,idx-1))] if idx else max(PALM_RADIUS)
            static.append(geo.Point(row['point']).buffer(radius*row.get('scale',1)+.15))
        elif row['kind']=='bush':
            static.append(foliage_outline(row))
        elif row['kind'] not in ('lamp','post','stop') and row['kind']!='gantry':
            try:static.append(prop_outline(row,records))
            except KeyError:
                # A fixture not in the decoration registry still has a
                # conservative local hazard. Existing inventory obstacle
                # envelopes already account for these.
                static.append(geo.Point(row['point']).buffer(.8))
    # Keep every genuinely cooked path (including passing sides, not only
    # the nominal graph line). Full roof can be above ground paths but posts
    # must not touch the previous proven clearance. A conservative separate
    # STRtree makes this independent of how any later walk graph is sampled.
    walk_lines=[geo.LineString(q[:len(q)//2+1]) for q in patrols if len(q)>=2]
    if people:
        nodes=np.asarray(people['nodes']);links=np.asarray(people['edges'],dtype=int)
        if len(links):walk_lines.extend(geo.linestrings(nodes[links[:,:2]]))
        walk_lines.extend(geo.LineString([nodes[int(q[0])],q[2:4]]) for q in people.get('dwell',[]))
    path_index=geo.STRtree(walk_lines)
    solid_index=geo.STRtree(static)
    footprints=survey.footprints
    pads=list(getattr(survey,'private_driveways',[]))
    chosen=[];stats=Counter()
    for driveway in getattr(survey,'home_parking',[]):
        site=driveway.site
        stats['eligible driveways']+=1
        if (building_seed(site.shape)^plan['seed'])%3==0:
            stats['uncovered by design']+=1;continue
        start,end=np.asarray(driveway.lane.coords)
        u=(end-start)/np.linalg.norm(end-start);v=right(u)
        # Exact straight part of the accepted curb-to-home lane. Include
        # the parked envelope and ingress in the old collision fit, not a
        # separate painted parking pad placed next to a driveway.
        park=driveway.pad
        clear_lane=geo.LineString([start+u*.05,end-u*.05]).buffer(ingress_half,cap_style='flat')
        if solid_index.query(clear_lane,predicate='intersects').size:
            stats['old ingress conflict']+=1;continue
        # The inferred private frontage is the original home's street edge
        # continued to the sidewalk. Never expand sideways into another lot.
        a,b=np.asarray(site.shape.exterior.coords[:2]);t=(b-a)/np.linalg.norm(b-a)
        if abs(t@v)<.97:
            stats['oblique driveway']+=1;continue
        frontage=geo.Polygon([a-t*.2,b+t*.2,b+t*.2-u*35,a-t*.2-u*35])
        # Permit a small receding adjustment, never change the lane itself.
        why=None
        for shift in (.15,.45,.75,1.05):
            rear=end-u*shift;center=rear-u*half_length
            roof=rectangle(center,u,v,half_length,HALF_WIDTH)
            # Do not let the zinc canopy touch a house's eaves, other
            # private pad, existing tree crown, public sidewalk, or props.
            if not frontage.covers(roof) or road.dwithin(roof,.2) or walk.dwithin(roof,.18):
                why=why or 'public/frontage clearance';continue
            if footprints.query(roof,predicate='dwithin',distance=.55).size or solid_index.query(roof,predicate='dwithin',distance=.10).size:
                why=why or 'roof or old fixture clearance';continue
            if any(not p.equals(park) and p.dwithin(roof,.12) for p in pads) or any(c.roof.dwithin(roof,.15) for c in chosen):
                why=why or 'other private parking';continue
            parking=rectangle(center,u,v,half_length-.05,ingress_half)
            if not park.buffer(.001).covers(parking):
                why=why or 'short parking apron';continue
            posts=tuple(center+x*u*(half_length-POST_INSET-POST_HALF)+z*v*(HALF_WIDTH-POST_INSET-POST_HALF) for x,z in ((-1,-1),(1,-1),(1,1),(-1,1)))
            feet=[rectangle(p,u,v,POST_HALF,POST_HALF) for p in posts]
            if any(park.dwithin(f,.03) or clear_lane.dwithin(f,.16) or walk.dwithin(f,.3) or path_index.query(f,predicate='dwithin',distance=.98).size for f in feet):
                why=why or 'walk/ingress post clearance';continue
            # Keep even a tall passenger SUV below the soffit at all
            # surveyed points; no stepped roof or floating post on hills.
            heights=np.asarray(city.elevation(np.array([center+x*u*half_length+z*v*HALF_WIDTH for x in np.linspace(-1,1,7) for z in np.linspace(-1,1,5)])))
            if np.ptp(heights)>.38:
                why=why or 'slope';continue
            soffit=float(heights.max()+headroom);crest=soffit+ROOF_THICKNESS
            # A real clear car path: parked point minus its length still
            # inside the covered opening and width does not strike a post.
            access=(tuple(start+u*.05),tuple(center))
            chosen.append(Carport(roof,tuple(tuple(p) for p in posts),tuple(u),soffit,crest,float(heights.min()),
                                  site.district,site.use,tuple(center),access,(half_length,HALF_WIDTH)))
            stats['built']+=1;break
        else:stats[why or 'no roof fit']+=1
    return chosen,dict(stats)
