"""Small working-class greens outside real cul-de-sac turning heads.

Placement is tied to the accepted road endpoint, its local transverse
basis, existing lawn and existing sidewalk. Late fitting keeps every
original fixture, route and native turning-body clearance intact.
"""
import math
import random

import numpy as np
import shapely as geo
from shapely.ops import nearest_points

from city.decorations import catalog,prop_outline
from city.landscape import tree_trait,TREE_RADIUS,PALM_RADIUS,foliage_outline,plant_at
from city.terrain.mesh import WALK,GROUND_CONCRETE
from city.streets.network import right


def bearing(v):return math.atan2(v[0],v[1])


def rectangle(at,u,v,hu,hv):
    return geo.Polygon([at+x*u*hu+z*v*hv for x,z in ((-1,-1),(1,-1),(1,1),(-1,1))])


def flat(city,shape,limit):
    p=np.asarray(geo.get_coordinates(shape.exterior),float)
    return np.ptp(city.elevation(np.vstack([p,(p[:-1]+p[1:])*.5,np.asarray(shape.centroid.coords)])))<=limit


def furnish(plan,survey,road,walk,city,trees,fixtures,obstacles,people,patrols,controls):
    sites=plan.get('courtGreens',[])
    if not sites:return [],[],geo.Polygon(),[]
    records=catalog()
    grass=geo.union_all([g for g,k in survey.cover if k=='grass'])
    water=geo.union_all([g for g,k in survey.cover if k=='water'])
    transport=getattr(survey,'transport',None)
    old=[*obstacles,*survey.footprints.geometries,*getattr(survey,'entrance_paths',[]),
         *[p.buffer(1.6) for p in survey.doors.geometries],*getattr(survey,'private_driveways',[])]
    if transport:old.append(transport.ground_reserve)
    traits=getattr(survey,'tree_traits',{})
    for p in trees:
        _,scale,model=tree_trait(traits,p);old.append(geo.Point(p).buffer(TREE_RADIUS[model]*scale+.10))
    for row in fixtures:
        if row['kind']=='palm':
            idx=row.get('variant',0);radius=PALM_RADIUS[max(0,min(2,idx-1))] if idx else max(PALM_RADIUS)
            old.append(geo.Point(row['point']).buffer(radius*row.get('scale',1)+.10))
        elif row['kind']=='bush':old.append(foliage_outline(row))
        elif row['kind']=='parasol':old.append(geo.Point(row['point']).buffer(1.7*row.get('scale',1)))
        else:
            try:old.append(prop_outline(row,records))
            except KeyError:old.append(geo.Point(row['point']).buffer(.8))
    old.extend(geo.Point(h['point']).buffer(.25) for c in controls for h in c['heads'])
    # Crown-clear routes of potential existing overhead utility wires.
    poles=[q for q in fixtures if q.get('model')=='utilityPole']
    for i,a in enumerate(poles):
        old.append(geo.Point(a['point']).buffer(2.2))
        for b in poles[i+1:]:
            delta=np.asarray(b['point'])-a['point'];length=np.linalg.norm(delta)
            if not 18<=length<=58:continue
            if any(abs(delta@np.array([math.sin(q['yaw']),math.cos(q['yaw'])])/length)<.985 for q in (a,b)):continue
            if math.cos(a['yaw']-b['yaw'])<.985:continue
            old.append(geo.LineString([a['point'],b['point']]).buffer(1.2,cap_style='flat'))
    old_index=geo.STRtree(old)
    paths=[geo.LineString(q[:len(q)//2+1]) for q in patrols if len(q)>=2]
    if people:
        nodes=np.asarray(people['nodes']);links=np.asarray(people['edges'],dtype=int)
        if len(links):paths.extend(geo.linestrings(nodes[links[:,:2]]))
        paths.extend(geo.LineString([nodes[int(q[0])],q[2:4]]) for q in people.get('dwell',[]))
    path_index=geo.STRtree(paths)
    occupied=[];rows=[];patches=[];new_walk=[];stats=[];names=set()
    # Full dry green surface plus millimetre tolerance at the actual
    # curved sidewalk boundary. No inferred grass across adjacent roads.
    lawn=grass.buffer(.025)
    geo.prepare(lawn);geo.prepare(walk);geo.prepare(road)
    def safe(shape,*,path_margin=1.0,prop_margin=.25,walk_margin=.25,allow_walk=False):
        if shape.is_empty or not survey.frame.covers(shape) or not lawn.covers(shape):return False
        return (not road.dwithin(shape,.70) and not water.intersects(shape)
                and (allow_walk or not walk.dwithin(shape,walk_margin))
                and not old_index.query(shape,predicate='dwithin',distance=prop_margin).size
                and not path_index.query(shape,predicate='dwithin',distance=path_margin).size
                and not any(q.dwithin(shape,.20) for q in occupied))
    for site in sites:
        name=site.get('street');kind=site.get('kind')
        if not isinstance(name,str) or not name.strip() or name in names:raise ValueError(f'Bad court green street: {site}')
        names.add(name)
        street=next((q for q in plan['roads'] if q['name']==name),None)
        if not street or not street.get('culdesac'):raise ValueError(f'Court green requires an actual turning head: {site}')
        end=np.asarray(street['points'][-1],float);u=end-np.asarray(street['points'][-2],float);u/=np.linalg.norm(u);v=right(u)
        radius=float(street['culdesac'])
        def point(offset):
            at=np.asarray(offset,float)
            if at.shape!=(2,) or not np.isfinite(at).all():raise ValueError(f'Invalid local court offset {offset}')
            return end+at[0]*u+at[1]*v
        # The old bulb's entire carriageway, not just a planned axis,
        # remains the authority for every tree and hardstand.
        def fit_prop(model,at,yaw,*,scale=1,domain='court-green',reserved=None):
            rec=records.get(model)
            row=dict(kind='decoration' if rec else model,model=model,point=list(at),yaw=float(yaw),scale=scale,
                     domain=domain,district=name)
            if rec:row['variant']=rec['id']
            shape=prop_outline(row,records)
            if reserved is None:
                if not safe(shape):raise ValueError(f'Court prop conflicts with old circulation: {model} {at}')
            else:
                if not reserved.covers(shape.buffer(.20)) or not safe(shape,allow_walk=True):
                    raise ValueError(f'Court prop does not fit its own fitted pad: {model} {at}')
            if not flat(city,shape,.14):raise ValueError(f'Court prop on uneven ground: {model} {at}')
            occupied.append(shape);rows.append(row);return row
        before=len(rows);floor_info={}
        if kind=='pocket':
            c=point(site['center']);hu,hv=map(float,site['half'])
            if not 2.3<=hu<=3.5 or not 2.0<=hv<=4:raise ValueError(f'Invalid sitting pad: {site}')
            pad=rectangle(c,u,v,hu,hv)
            # Join the actual outside of the circular sidewalk without
            # filling, cutting or reducing the original through annulus.
            edge=nearest_points(geo.Point(c),walk)[1]
            link=geo.LineString([np.asarray(edge.coords[0])-u*.30,c-u*hu]).buffer(1.05,cap_style='flat')
            raised=pad.union(link).difference(walk)
            if (not pad.disjoint(walk) or not safe(raised,path_margin=.55,prop_margin=.15,allow_walk=True)
                    or not flat(city,pad,.16) or geo.distance(edge,geo.Point(c))>7.5):
                raise ValueError(f'Court sitting spur lacks clear lawn/sidewalk fit: {site}')
            # Same raised sideway material as the existing curb arc. The
            # shared FootwayEdges reader joins the pad at the curb shoulder.
            benches=[]
            for offset in (-1.23,1.23):
                benches.append(fit_prop('bench',c+u*(hu-.65)+v*offset,bearing(-u),reserved=pad))
            occupied.append(raised);patches.append((raised,WALK));new_walk.append(raised)
            floor_info=dict(pad=list(pad.exterior.coords),approach=list(link.exterior.coords),
                            raisedArea=raised.area,benches=[q['point'] for q in benches])
        elif kind=='service':
            c=point(site['center']);hu,hv=map(float,site['half'])
            if not 1.4<=hu<=2.4 or not 2.0<=hv<=3.6:raise ValueError(f'Invalid service hardstand: {site}')
            pad=rectangle(c,u,v,hu,hv)
            if not safe(pad) or not flat(city,pad,.18):raise ValueError(f'Court hardstand lacks clear lawn: {site}')
            q=nearest_points(pad,walk)[1];edge=nearest_points(q,pad)[1]
            approach=geo.LineString([q,edge]).buffer(.70,cap_style='flat').difference(walk)
            if not safe(approach,path_margin=.55,prop_margin=.15,allow_walk=True) or q.distance(edge)>8:
                raise ValueError(f'Court utility lacks access: {site}')
            boxes=[]
            for offset in (-1.05,1.05):
                boxes.append(fit_prop('utility',c+u*(hu-.55)+v*offset,bearing(-u),reserved=pad,domain='court-maintenance'))
            occupied.append(pad);patches.append((pad,GROUND_CONCRETE))
            # A short open-ended rear screen marks a maintenance recess;
            # never wrap a full inaccessible enclosure or fence a roadway.
            fc=c+u*(hu+.60);fence=[]
            for offset in (-2.06,2.06):
                at=fc+v*offset
                fence.append(dict(kind='decoration',model='dockFence',point=list(at),yaw=bearing(u),
                                  scale=1,domain='court-maintenance',district=name,variant=records['dockFence']['id']))
            outlines=[prop_outline(q,records) for q in fence]
            screen=geo.union_all(outlines)
            if not safe(screen) or not all(flat(city,q,.12) for q in outlines):
                raise ValueError(f'Court maintenance rear screen has no clear fit: {site}')
            # The two original sections deliberately share a straight
            # 8cm seam clearance; reserve the complete screen as one unit.
            rows.extend(fence);occupied.append(screen);occupied.append(approach)
            floor_info=dict(pad=list(pad.exterior.coords),hardstandArea=pad.area,
                            approach=[list(q.coords[0]),list(edge.coords[0])],
                            utility=[q['point'] for q in boxes],fence=[q['point'] for q in fence])
        else:raise ValueError(f'Unsupported court green: {site}')
        rng=random.Random(f"{plan['seed']}:court-green:{name}")
        # Authored group centers relative to the real head; irregular
        # shared low-poly vegetation, not dense repeated grid stuffing.
        planted=[];wanted=0
        for group in site.get('planting',[]):
            typ=group['kind'];c=point(group['at']);count=group['count'];reach=float(group.get('radius',1.8))
            if typ not in ('tree','bush') or type(count) is not int or not 1<=count<=7 or not .1<=reach<=4.2:
                raise ValueError(f'Invalid court planting group: {group}')
            wanted+=count;got=0
            for i in range(count*30):
                # Single trees first try the exact chosen position; small
                # tufts vary locally using their own deterministic seed.
                angle=rng.uniform(-math.pi,math.pi);d=0 if i==0 and typ=='tree' else math.sqrt(rng.random())*reach
                at=c+d*np.array([math.cos(angle),math.sin(angle)])
                size=rng.uniform(.94,1.22) if typ=='tree' else rng.uniform(.72,1.08)
                plant=plant_at(at,typ,rng,'working',size=size)
                if typ=='tree':
                    crown=plant.crown.buffer(.20,quad_segs=3)
                    if not safe(crown,walk_margin=.45,path_margin=.65,prop_margin=.20):continue
                    hull=crown
                else:
                    hull=plant.solid
                    if not safe(hull) or not flat(city,hull,.18):continue
                q=plant.fixture(name,'court-green');planted.append(q);rows.append(q);occupied.append(hull)
                got+=1
                if got==count:break
            if got==0:raise ValueError(f'Court planting group has no valid site: {name} {group}')
        stats.append(dict(street=name,kind=kind,endpoint=list(end),axis=list(u),bulb=radius,
                          models=dict((typ,sum(q['kind']==typ or q.get('model')==typ for q in rows[before:]))
                                      for typ in sorted(set(q.get('model',q['kind']) for q in rows[before:]))),
                          plantingWanted=wanted,planted=len(planted),fixtures=rows[before:],**floor_info))
    return rows,patches,geo.union_all(new_walk),stats
