"""Adapt an authored dry dockyard into real sheltered public waiting rooms.

All fixtures use the existing native street/waterfront kit. No ferry, service
timetable, resident spawn or through-route is invented. Only a connected,
visit-only tail of the actual public footway is added after its original
geometry/parking survey, with all original node indices untouched.
"""
import math
from collections import Counter
import numpy as np
import shapely as geo
from shapely.affinity import rotate, translate
from city.decorations import catalog, prop_outline
from city.private_hedges import fixture_envelope
from city.landscape import tree_trait, TREE_RADIUS
from city.terrain.finishes import WALK_SLAB, WALK_PAVERS
from city.traffic.pedestrians import PLACE_KINDS

def point(value):
    p=np.asarray(value,dtype=float)
    if p.shape!=(2,) or not np.isfinite(p).all():raise ValueError(f'Invalid terminal point {value}')
    return p

def rect(value):
    if len(value)!=4 or not np.isfinite(value).all() or value[0]>=value[2] or value[1]>=value[3]:
        raise ValueError(f'Invalid terminal bounds {value}')
    return geo.box(*value)

def level(city,shape,limit):
    parts=[q for q in geo.get_parts(shape) if q.geom_type=='Polygon']
    samples=[]
    for q in parts:
        p=np.asarray(q.exterior.coords)
        samples.extend((p,(p[:-1]+p[1:])*.5,np.asarray(q.representative_point().coords)))
    return bool(samples) and np.ptp(city.elevation(np.vstack(samples)))<=limit

def physical_fixture(row,records):
    """Reuse the actual canopy model: the roof is overhead; only its
    12cm back panel is the existing native ground collision footprint."""
    row=dict(row)
    kind=row['kind'];row['point']=point(row['point']).tolist()
    row.setdefault('yaw',0.);row.setdefault('scale',1.)
    if not math.isfinite(row['yaw']) or row['scale']!=1: raise ValueError('Terminal furniture needs the fitted original scale')
    if kind=='decoration':
        if row.get('model') not in ('vendorCart','stonePlanter') or row['model'] not in records:raise ValueError('Unknown terminal decoration')
        row['variant']=records[row['model']]['id']
    elif kind=='shelter':
        size=row.get('size')
        if not isinstance(size,list) or len(size)!=2 or not (2.8<=size[0]<=7 and 1.4<=size[1]<=2.6):raise ValueError('Bad native waiting shelter')
    elif kind not in ('bench','bollard','pierLight','pierBin'):raise ValueError(f'Unsupported terminal furniture {kind}')
    roof=prop_outline(row,records)
    if kind=='shelter':
        w=row['size'][0]*.5
        solid=translate(rotate(geo.box(-w,-.06,w,.06),-math.degrees(row['yaw']),origin=(0,0)),*row['point'])
    else:solid=roof
    return row,roof,solid

def lanes(a,b,safe,solid):
    """The same surveyed ±.68m permissions as the ordinary native graph."""
    d=b-a;t=np.linalg.norm(d)
    if t<.12: return 0
    side=.68*np.array([-d[1],d[0]])/t
    flags=0
    for bit,s in ((1,1),(2,-1)):
        strip=geo.Polygon([a,b,b+s*side,a+s*side])
        if safe.covers(strip) and not solid.dwithin(strip,.38):flags|=bit
    return flags

def furnish(plan,survey,road,walk,city,trees,fixtures,obstacles,people,patrols,controls,spaces):
    specs=plan.get('waterfront',{}).get('terminalWaiting',[])
    if not specs:return [],[],geo.Polygon(),[],[]
    if not people or not isinstance(specs,list) or len(specs)>4:raise ValueError('Terminal requires the existing public network')
    if 'visitOnly' in people:raise ValueError('Ambiguous public visit-only extension')
    original_n,original_e=len(people['nodes']),len(people['edges'])
    original=np.asarray(people['nodes'],dtype=float)
    degree=Counter(v for a,b,*_ in people['edges'] for v in (a,b))
    crossing={v for a,b,w,*_ in people['edges'] if w>=0 for v in (a,b)}
    lines=[geo.LineString([original[a],original[b]]) for a,b,*_ in people['edges']]
    lines.extend(geo.LineString(q[:len(q)//2+1]) for q in patrols if len(q)>=2)
    lines.extend(geo.LineString([original[i],q[2:4]]) for q in people['dwell'] for i in [int(q[0])])
    line_index=geo.STRtree(lines)
    records=catalog()
    yard=geo.union_all([g for g,k in survey.cover if k=='yard'])
    water=geo.union_all([g for g,k in survey.cover if k=='water'])
    old=[*obstacles,*survey.footprints.geometries,*getattr(survey,'entrance_paths',()),
         *getattr(survey,'private_driveways',()),*[q.parcel for q in getattr(survey,'infill_sites',())],
         *[p.buffer(1.6) for p in survey.doors.geometries],*[q[3] for q in spaces]]
    transport=getattr(survey,'transport',None)
    if transport:old.append(transport.ground_reserve)
    traits=getattr(survey,'tree_traits',{})
    for p in trees:
        _,scale,model=tree_trait(traits,p);old.append(geo.Point(p).buffer(TREE_RADIUS[model]*scale))
    old.extend(fixture_envelope(q,records) for q in fixtures)
    old.extend(geo.Point(h['point']).buffer(.30) for c in controls for h in c['heads'])
    old_index=geo.STRtree([g for g in old if not g.is_empty])
    rows=[];patches=[];covered=[];solids=[];log=[];names=set()
    for site in specs:
        name=site['name'];zone=rect(site['yard']);base=rect(site['pad'])
        width=float(site['pathWidth']);entry=point(site['entry'])
        if name in names or not name.strip() or not 2.4<=width<=3.2 or not yard.covers(zone) or not zone.covers(base):
            raise ValueError(f'Invalid authored terminal yard {name}')
        names.add(name)
        matches=[int(i) for i in np.flatnonzero(np.max(np.abs(original-entry),axis=1)<.09)
                 if np.linalg.norm(original[i]-entry)<.09 and degree[i]>=2 and i not in crossing]
        if len(matches)!=1:raise ValueError(f'Terminal requires one actual public approach {name}: {matches}')
        anchor=matches[0];points=[original[anchor]];parents=[]
        for i,row in enumerate(site['waypoints'],1):
            if not isinstance(row,list) or len(row)!=2 or type(row[0]) is not int or not 0<=row[0]<i:raise ValueError('Terminal paths must form a single rooted tree')
            q=point(row[1]);a=points[row[0]];distance=np.linalg.norm(q-a)
            if not .25<=distance<=32 or any(np.linalg.norm(q-v)<.10 for v in points):raise ValueError('Invalid terminal connector')
            points.append(q);parents.append(row[0])
        if not 3<=len(points)<=48:raise ValueError('Invalid terminal size')
        terminal_lines=[geo.LineString([points[j],points[i]]) for i,j in enumerate(parents,1)]
        pad=base.buffer(-.4).buffer(.4,quad_segs=2)
        corridor=geo.union_all([q.buffer(width*.5,cap_style='round') for q in terminal_lines])
        raised=pad.union(corridor).difference(walk)
        if (raised.is_empty or not zone.buffer(.005).covers(raised) or not level(city,raised,.085) or
            road.dwithin(raised,.28) or water.intersects(raised) or any(raised.intersects(q) for q in covered)):
            raise ValueError(f'Terminal pavement outside its actual clear level yard: {name}')
        local=zone.buffer(34)
        protected=geo.union_all([g.intersection(local) for g in old_index.geometries[old_index.query(local,predicate='intersects')]]+solids)
        through=geo.union_all(line_index.geometries[line_index.query(local,predicate='intersects')])
        if protected.dwithin(raised,.22) or through.intersects(raised):raise ValueError(f'Terminal pavement would change a previous activity route: {name}')
        supported=walk.union(raised).buffer(.005);safe=supported.buffer(-.38,quad_segs=2)
        items=[];item_solids=[];envelopes=[]
        for request in site['fixtures']:
            row,hull,solid=physical_fixture(request,records)
            if (not zone.covers(hull.buffer(.015)) or protected.dwithin(solid,.25) or road.dwithin(solid,.38)
                or through.dwithin(solid,1.10) or any(solid.dwithin(l,1.06) for l in terminal_lines)
                or any(solid.dwithin(q,.12) for q in item_solids)):
                raise ValueError(f'Terminal furniture blocks actual activity: {name} {row}')
            # Actual seating/roof overlaps are intentional; both fit the
            # raised public pad. Only the small shore lights may sit on the
            # adjacent original level yard, with all other land dry.
            if row['kind']!='pierLight' and not pad.covers(hull):
                raise ValueError(f'Terminal fixture outside waiting room: {name} {row}')
            if row['kind']=='pierLight' and not level(city,hull,.085):raise ValueError('Uneven terminal light foundation')
            if row['kind']=='shelter' and any(hull.intersects(q) for q in envelopes):
                raise ValueError('Overlapping terminal roofs')
            if row['kind']=='shelter':envelopes.append(hull)
            items.append(row);item_solids.append(solid)
        # Reuse the actual native pier profile and piles. Its shore endpoint
        # is contiguous with the new dry walk; it is not a fabricated road,
        # vehicle route or waterborne pedestrian destination.
        pier=dict(site['pier']);p=point(pier['point'])
        if pier.get('kind')!='linerPier' or pier.get('scale')!=1 or not math.isfinite(pier['yaw']) or pier.get('deckLevel')!=.13:
            raise ValueError('Terminal requires the original real liner deck')
        direction=np.array([math.sin(pier['yaw']),math.cos(pier['yaw'])])
        land,sea=geo.Point(p-14.5*direction),geo.Point(p+14.5*direction)
        hull=prop_outline(pier,records)
        if (not survey.frame.covers(hull) or water.covers(land) or not water.covers(sea) or
            not supported.dwithin(land,.06) or protected.dwithin(hull,.30) or road.dwithin(hull,.38)):
            raise ValueError(f'Terminal pier missing real shoreline approach: {name}')
        solid=geo.union_all([protected,*item_solids])
        for a,b,line in zip((points[j] for j in parents),points[1:],terminal_lines):
            if not supported.covers(line.buffer(.40,cap_style='round')) or solid.dwithin(line,.40):raise ValueError('Terminal centerline not physically supported')
        # Subdivide long real promenades using the same modest street
        # waypoint lengths. Every extension edge has precisely one parent;
        # no new through shortcut or alternate resident origin exists.
        logical=[anchor];links=[];edge_start=len(people['edges'])
        for i,j in enumerate(parents,1):
            a,b=points[j],points[i];previous=logical[j];prev=a
            segments=max(1,math.ceil(np.linalg.norm(b-a)/4.8))
            for t in range(1,segments+1):
                q=np.round(a+(b-a)*t/segments,3)
                node=len(people['nodes']);people['nodes'].append(q.tolist())
                flags=lanes(prev,q,safe,solid)
                people['edges'].append([previous,node,-1,flags]);links.append([previous,node,flags]);previous=node;prev=q
            logical.append(previous)
        leaf=Counter(parents);visits=[];used=set()
        for request in site['visits']:
            i=request['waypoint'];kind=request['kind'];target=point(request['lookAt'])
            if type(i)is not int or not 0<i<len(points) or i in leaf or i in used or kind not in ('park','shop'):
                raise ValueError(f'Invalid terminal visitor leaf: {request}')
            used.add(i);goal=points[i];node=logical[i]
            if (not supported.covers(geo.Point(goal).buffer(.62)) or solid.dwithin(geo.Point(goal),.62) or
                through.dwithin(geo.Point(goal),1.24) or not .20<=np.linalg.norm(target-goal)<=15 or not survey.frame.covers(geo.Point(target))):
                raise ValueError(f'Invalid sheltered waiting/shore target: {request}')
            k=PLACE_KINDS.index(kind);people['places'].append([node,k]);people['dwell'].append([node,k,*target.tolist()])
            visits.append(dict(node=node,kind=kind,point=people['nodes'][node],lookAt=target.tolist()))
        if not visits:raise ValueError('Terminal must be a real leisure/shop destination')
        inner=pad.buffer(-.28,join_style='mitre')
        patches.extend([(inner,WALK_SLAB),(raised.difference(inner),WALK_PAVERS)])
        covered.append(raised);rows.extend(items+[pier]);solids.extend(item_solids)
        log.append(dict(name=name,pad=list(pad.exterior.coords),area=raised.area,entry=original[anchor].tolist(),anchor=anchor,
                        firstEdge=edge_start,links=links,visits=visits,fixtures=items,pier=pier,pathWidth=width))
    people['visitOnly']={'first':original_n,'end':len(people['nodes']),'oldEdges':original_e}
    return rows,patches,geo.union_all(covered),solids,log
