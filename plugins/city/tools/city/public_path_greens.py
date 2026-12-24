"""Restrained existing low foliage on actual public path lawn shoulders.

This late append-only pass cannot alter any old walkway, fixture, parking,
road, address or pedestrian goal. No new seating pad or idle population is
invented; the site must be on the existing authored public path and lawn.
"""
import numpy as np
import shapely as geo
from city.decorations import catalog,prop_outline
from city.landscape import foliage_outline,tree_trait,TREE_RADIUS,PALM_RADIUS


def furnish(plan,survey,road,walk,city,trees,fixtures,obstacles,people,patrols,controls):
    sites=plan.get('publicPathGreens',())
    if not sites:return [],[]
    records=catalog()
    grass=geo.union_all([p for p,k in survey.cover if k=='grass'])
    private=geo.union_all([q.parcel for q in getattr(survey,'infill_sites',())]+list(getattr(survey,'private_driveways',())))
    old=[*obstacles,*survey.footprints.geometries,*getattr(survey,'entrance_paths',()),
         *[p.buffer(1.6) for p in survey.doors.geometries],private]
    transport=getattr(survey,'transport',None)
    if transport:old.append(transport.ground_reserve)
    traits=getattr(survey,'tree_traits',{})
    for p in trees:
        _,scale,model=tree_trait(traits,p);old.append(geo.Point(p).buffer(TREE_RADIUS[model]*scale+.10))
    for f in fixtures:
        if f['kind']=='bush':old.append(foliage_outline(f))
        elif f['kind']=='palm':
            v=f.get('variant',0);radius=PALM_RADIUS[max(0,min(2,v-1))] if v else max(PALM_RADIUS)
            old.append(geo.Point(f['point']).buffer(radius*f.get('scale',1)+.10))
        elif f['kind']=='parasol':old.append(geo.Point(f['point']).buffer(1.7*f.get('scale',1)))
        else:
            try:old.append(prop_outline(f,records))
            except KeyError:old.append(geo.Point(f['point']).buffer(.8))
    old.extend(geo.Point(h['point']).buffer(.25) for c in controls for h in c['heads'])
    solid=geo.STRtree([p for p in old if not p.is_empty])
    paths=[geo.LineString(q[:len(q)//2+1]) for q in patrols if len(q)>=2]
    if people:
        nodes=np.asarray(people['nodes']);links=np.asarray(people['edges'],dtype=int)
        if len(links):paths.extend(geo.linestrings(nodes[links[:,:2]]))
        paths.extend(geo.LineString([nodes[int(q[0])],q[2:4]]) for q in people.get('dwell',[]))
    occupied=geo.STRtree(paths)
    result=[];hulls=[];stats=[];used=set()
    for site in sites:
        name=site['name'];path=geo.LineString(site['path'])
        if name in used or not name.strip() or not any(line.equals(path) and width>=3 for line,width in survey.paths):
            raise ValueError(f'Public path green requires actual surveyed public walkway: {name}')
        used.add(name)
        if not 2<=len(site['clusters'])<=3:raise ValueError(f'Public path green cluster count: {name}')
        before=len(result)
        for cluster in site['clusters']:
            if not 2<=len(cluster)<=4:raise ValueError(f'Public path green group size: {name}')
            local=[];rows=[]
            for row in cluster:
                at=np.asarray(row['point'],float);variant=row['variant'];scale=float(row['scale']);yaw=float(row['yaw'])
                if at.shape!=(2,) or not np.isfinite([*at,scale,yaw]).all() or type(variant) is not int or not 0<=variant<3 or not .65<=scale<=1.15:
                    raise ValueError(f'Invalid public path low foliage: {name}')
                if not 2.8<=path.distance(geo.Point(at))<=10.5:raise ValueError(f'Public path green off shoulder: {name}')
                item=dict(kind='bush',model='bush',point=list(map(float,at)),variant=variant,scale=scale,yaw=yaw,domain='public-path-greens')
                hull=foliage_outline(item);safe=hull.buffer(.18,quad_segs=2)
                if (not survey.frame.covers(safe) or not grass.covers(safe) or road.dwithin(safe,1) or walk.dwithin(safe,.40)
                        or solid.query(safe,predicate='dwithin',distance=.18).size
                        or occupied.query(safe,predicate='dwithin',distance=1.0).size
                        or any(safe.intersects(p) for p in hulls+local)):
                    raise ValueError(f'Public path green conflicts with old access/fixture at {at}: {name}')
                # This authored lawn is flat. Reject a slope rather than
                # guess a bilinear root on a partial raised contour.
                lo=np.floor((np.asarray(hull.bounds[:2])-city.low)/5).astype(int);hi=np.ceil((np.asarray(hull.bounds[2:])-city.low)/5).astype(int)
                if np.ptp(city.field[lo[1]:hi[1]+1,lo[0]:hi[0]+1])>0:
                    raise ValueError(f'Public path green needs flat legal lawn: {name}')
                rows.append(item);local.append(hull)
            envelope=geo.union_all(local).convex_hull
            if (not grass.covers(envelope) or path.intersects(envelope) or walk.intersects(envelope)
                    or solid.query(envelope,predicate='intersects').size or occupied.query(envelope,predicate='dwithin',distance=1.0).size):
                raise ValueError(f'Public path vegetation group breaks public shoulder: {name}')
            result.extend(rows);hulls.extend(local)
        stats.append(dict(name=name,clusters=len(site['clusters']),fixtures=result[before:]))
    return result,stats
