"""Small distinct shore scenes on the accepted dry-sand headlands.

Run after city activity has been baked. A court is a real Scener net and
flush textile boundary; a dune is a local, physical height-field ridge
with the existing low bush variants. No old object or goal moves.
"""
import math
import random

import numpy as np
import shapely as geo
from shapely.affinity import rotate,translate
from shapely.ops import nearest_points

from city.decorations import catalog,prop_outline
from city.landscape import tree_trait,TREE_RADIUS,PALM_RADIUS,foliage_outline,BUSH_HALF
from city.terrain.finishes import COURT_TAPE

COURT_HALF=(4.,8.)
TAPE_WIDTH=.08
FREE_RUNOUT=1.30


def oriented(at,yaw,w,d):
    return translate(rotate(geo.box(-w,-d,w,d),-math.degrees(yaw),origin=(0,0)),*at)


def point(row):
    p=np.asarray(row,float)
    if p.shape!=(2,) or not np.isfinite(p).all():raise ValueError(f'Invalid shore position {row}')
    return p


def local_to_world(at,yaw,p):
    c,s=math.cos(yaw),math.sin(yaw)
    return at+np.asarray([c*p[0]+s*p[1],-s*p[0]+c*p[1]])


def flat(elevation,shape,limit):
    p=np.asarray(geo.get_coordinates(shape.exterior),float)
    samples=np.vstack([p,(p[:-1]+p[1:])*.5,np.asarray(shape.centroid.coords)])
    y=np.asarray(elevation(samples))
    return np.ptp(y)<=limit


def furnish(plan,survey,road,walk,city,trees,fixtures,obstacles,people,patrols,controls):
    sites=plan.get('waterfront',{}).get('headlandScenes',[])
    if not sites:return [],[],[]
    records=catalog()
    sand=geo.union_all([g for g,k in survey.cover if k=='sand'])
    water=geo.union_all([g for g,k in survey.cover if k=='water'])
    transport=getattr(survey,'transport',None)
    old=[*obstacles,*survey.footprints.geometries,*getattr(survey,'entrance_paths',[]),
         *[p.buffer(1.5) for p in survey.doors.geometries]]
    if transport:old.append(transport.ground_reserve)
    for p in trees:
        _,scale,model=tree_trait(getattr(survey,'tree_traits',{}),p)
        old.append(geo.Point(p).buffer(TREE_RADIUS[model]*scale+.10))
    for row in fixtures:
        if row['kind']=='palm':
            idx=row.get('variant',0);radius=PALM_RADIUS[max(0,min(2,idx-1))] if idx else max(PALM_RADIUS)
            old.append(geo.Point(row['point']).buffer(radius*row.get('scale',1)+.10))
        elif row['kind']=='bush':old.append(foliage_outline(row))
        elif row['kind']=='parasol':
            old.append(geo.Point(row['point']).buffer(1.70*row.get('scale',1)))
        else:
            try:old.append(prop_outline(row,records))
            except KeyError:old.append(geo.Point(row['point']).buffer(.8))
    old.extend(geo.Point(h['point']).buffer(.2) for c in controls for h in c['heads'])
    old_index=geo.STRtree(old)
    paths=[geo.LineString(q[:len(q)//2+1]) for q in patrols if len(q)>=2]
    if people:
        nodes=np.asarray(people['nodes']);links=np.asarray(people['edges'],dtype=int)
        if len(links):paths.extend(geo.linestrings(nodes[links[:,:2]]))
        paths.extend(geo.LineString([nodes[int(q[0])],q[2:4]]) for q in people.get('dwell',[]))
    path_index=geo.STRtree(paths)
    occupied=[];rows=[];patches=[];stats=[];names=set()
    # Work against a temporary field; publish only fully fitted sites.
    old_field=city.field
    changed_field=old_field.copy()
    def safe(shape,*,path_margin=1.0,prop_margin=.35):
        return (survey.frame.covers(shape) and sand.covers(shape) and
                not road.dwithin(shape,2) and not walk.dwithin(shape,2) and not water.dwithin(shape,2.5) and
                not old_index.query(shape,predicate='dwithin',distance=prop_margin).size and
                not path_index.query(shape,predicate='dwithin',distance=path_margin).size and
                not any(q.dwithin(shape,.3) for q in occupied))
    for site in sites:
        name=site.get('name');kind=site.get('kind');at=point(site.get('point'))
        if not isinstance(name,str) or not name.strip() or name in names:raise ValueError(f'Invalid shore scene name: {name}')
        names.add(name)
        if kind=='volleyball':
            yaw=float(site.get('yaw',0.))
            if not math.isfinite(yaw):raise ValueError(f'Invalid court bearing: {site}')
            # The existing net contains two actual posts just beyond the
            # 8m playing width, plus a raised (not ground-solid) net.
            net=records['beachNet']
            if not 4.1<=net['half'][0]<=4.9 or not 2.2<=net['height']<=2.6:
                raise ValueError('Beach net no longer fits the authored court')
            w,d=COURT_HALF;court=oriented(at,yaw,w,d)
            envelope=oriented(at,yaw,w+FREE_RUNOUT,d+FREE_RUNOUT)
            if not safe(envelope) or not flat(city.elevation,envelope,.20):
                raise ValueError(f'Unplayable court: {site}')
            # Genuine sand access from an old promenade shoulder to the
            # runout; no artificial graph leaf, visitor or teleport.
            q=nearest_points(envelope,walk)[1]
            edge=nearest_points(q,envelope)[1]
            approach=geo.LineString([q,edge]).buffer(.65,cap_style='flat')
            if (approach.is_empty or q.distance(edge)>14 or not sand.union(walk).covers(approach)
                or road.intersects(approach) or water.intersects(approach)
                or old_index.query(approach,predicate='intersects').size):
                raise ValueError(f'Court lacks a clear promenade approach: {site}')
            outer=oriented(at,yaw,w+TAPE_WIDTH/2,d+TAPE_WIDTH/2)
            inner=oriented(at,yaw,w-TAPE_WIDTH/2,d-TAPE_WIDTH/2)
            # Textile ground strips replace only sand pixels. No solid or
            # raised curb is attached to these shallow flat surfaces.
            patches.append((outer.difference(inner),COURT_TAPE))
            rows.append(dict(kind='decoration',model='beachNet',point=list(at),yaw=yaw,scale=1,
                             domain='shore-sports',district='Beachfront',variant=net['id']))
            occupied.append(envelope)
            stats.append(dict(name=name,kind=kind,center=list(at),yaw=yaw,half=list(COURT_HALF),
                              lineWidth=TAPE_WIDTH,runout=FREE_RUNOUT,approach=[list(q.coords[0]),list(edge.coords[0])]))
        elif kind=='dune':
            half=point(site.get('radii'));height=float(site.get('height',0));count=site.get('scrub')
            if min(half)<6 or max(half)>20 or not .25<=height<=1.05 or type(count) is not int or not 6<=count<=24:
                raise ValueError(f'Invalid dune dimensions: {site}')
            # A rounded bank on the actual five-metre relief lattice. Each
            # changed sample influences its four adjacent cells; validate
            # that full influence, not merely the non-zero sample centers.
            changes=[];influence=[]
            lo=np.floor((at-half-city.low)/5).astype(int);hi=np.ceil((at+half-city.low)/5).astype(int)
            for x in range(lo[0],hi[0]+1):
                for z in range(lo[1],hi[1]+1):
                    if not (1<=x<old_field.shape[1]-1 and 1<=z<old_field.shape[0]-1):continue
                    p=city.low+5*np.array([x,z]);r2=np.sum(((p-at)/half)**2)
                    rise=round(height*max(0.,1-r2)**2*100)
                    if rise<1:continue
                    top=int(old_field[z,x])+rise
                    if top>32700:raise ValueError(f'Dune outside height range: {site}')
                    changes.append((x,z,top,rise));influence.append(geo.box(*(p-5),*(p+5)))
            footprint=geo.union_all(influence)
            if not changes or not safe(footprint,path_margin=1.2,prop_margin=.75):
                raise ValueError(f'Dune changes an existing path, object or coastline: {site}')
            for x,z,top,_ in changes:changed_field[z,x]=top
            from city.terrain.mesh import surface_height,regular_face_height
            elevation=lambda p:surface_height(changed_field,city.low,p)
            rng=random.Random(f"{plan['seed']}:shore-dune:{name}")
            plants=[];hulls=[]
            # Several loose tufts following the ridge, rather than a lawn
            # grid or a hedge on an otherwise open swimming beach.
            clusters=[at+np.asarray([sx*half[0],sz*half[1]]) for sx,sz in ((-.48,-.10),(.12,.22),(.48,-.17))]
            for i in range(count*30):
                seed=clusters[i%len(clusters)]
                angle=rng.uniform(-math.pi,math.pi);radius=math.sqrt(rng.random())*3.0
                p=seed+radius*np.array([math.cos(angle),math.sin(angle)])
                variant=rng.randrange(3);scale=rng.uniform(.55,.93)
                item=dict(kind='bush',model='bush',point=list(p),yaw=rng.uniform(-math.pi,math.pi),
                          scale=scale,variant=variant,domain='shore-dune',district='Beachfront')
                hull=foliage_outline(item)
                if (not footprint.covers(hull) or elevation(p)-city.elevation(p)<.12
                    or not flat(elevation,hull,.14) or any(q.dwithin(hull,.27) for q in hulls)):
                    continue
                # Influence is a union of whole 5m cells proven to be dry
                # unraised sand. Place roots on the rendered native face,
                # not the smooth bilinear surface used for planning.
                lo=city.low+5*np.floor((np.asarray(p,dtype='<f4')-city.low)/5)
                if not footprint.covers(geo.box(*lo,*(lo+5))):continue
                item['groundLevel']=float(regular_face_height(changed_field,city.low,p))
                plants.append(item);hulls.append(hull)
                if len(plants)==count:break
            if len(plants)<max(6,count*2//3):raise ValueError(f'Not enough clear dune scrub sites: {site}')
            rows.extend(plants);occupied.append(footprint)
            stats.append(dict(name=name,kind=kind,center=list(at),radii=list(half),height=height,
                              actualRise=max(q[3] for q in changes)*.01,
                              baseHeight=float(regular_face_height(old_field,city.low,at)),
                              centerHeight=float(regular_face_height(changed_field,city.low,at)),
                              influence=list(footprint.bounds),heightSamples=len(changes),scrub=len(plants),
                              plants=[dict(point=q['point'],scale=q['scale'],variant=q['variant'],yaw=q['yaw'],
                                           groundHeight=q['groundLevel']) for q in plants]))
        else:raise ValueError(f'Unknown shore scene: {site}')
    city.field=changed_field
    return rows,patches,stats
