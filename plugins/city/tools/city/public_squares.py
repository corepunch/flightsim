"""Fit small civic rooms to an actual public promenade; retain the through way.

The recipe designates public land by stations/side/maximum depth on a surveyed
path. Within that envelope the final lawn, fixture clearances, grade and real
through-node positions decide whether a room, a spur and a leisure leaf fit.
Existing streets, paths and agenda identities are immutable.
"""
from collections import Counter
import math
import numpy as np
import shapely as geo
from city.court_greens import rectangle,flat,bearing
from city.decorations import catalog,prop_outline
from city.private_hedges import fixture_envelope
from city.landscape import tree_trait,TREE_RADIUS
from city.terrain.finishes import WALK_SLAB,WALK_PAVERS
from city.traffic.pedestrians import PLACE_KINDS

def fit_room(spec,axis,width,grass,walk,protected,through,city,graph,records,used):
    lo,hi=spec['stations'];side=spec['side'];feature=spec['feature']
    if (side not in (-1,1) or feature not in ('fountain','garden') or not 0<=lo<hi<=axis.length or
        not 6<=hi-lo<=45):raise ValueError(f'Invalid public-square bay: {spec}')
    p=np.asarray(graph['nodes']);degree=Counter(i for a,b,*_ in graph['edges'] for i in (a,b))
    gate_ids=np.flatnonzero((np.max(np.abs(p-np.asarray(axis.interpolate((lo+hi)/2).coords[0])),axis=1)<hi-lo+2))
    candidates=[]
    for i in gate_ids:
        point=geo.Point(p[i]);s=axis.project(point)
        if degree[i]<2 or point.distance(axis)>.24 or not lo<=s<=hi:continue
        candidates.append((abs(s-(lo+hi)*.5),int(i),s))
    for _,idx,s in sorted(candidates):
        a=p[idx];t=np.asarray(axis.interpolate(s+.25).coords[0])-np.asarray(axis.interpolate(s-.25).coords[0])
        t/=np.linalg.norm(t);n=side*np.array([t[1],-t[0]])
        # Search outward in the caller's public reservation only; the rear
        # edge may never exceed 10m from the original public path centre.
        for depth in (5.5,6.0,6.5,7.0):
            c=a+n*depth;pad=rectangle(c,t,n,2.50,2.50)
            pad=pad.buffer(-.44,join_style='mitre').buffer(.44,quad_segs=1)
            if not grass.covers(pad) or not flat(city,pad,.08) or walk.dwithin(pad,.32):continue
            if (protected.dwithin(pad,.28) or through.dwithin(pad,.95) or any(pad.dwithin(q,.65) for q in used)):continue
            # A straight spur from a proven through-node, not a nearest-point
            # diagonal through a lamp island. Overlap the raised faces; clip
            # away ALL old walk faces so the old promenade remains untouched.
            connection=geo.LineString([a,c]).buffer(1.05,cap_style='flat')
            raised=pad.union(connection).difference(walk)
            if (not grass.buffer(.022).covers(raised) or protected.dwithin(raised,.22) or
                not flat(city,raised,.085) or any(raised.intersects(q) for q in used)):continue
            # Original Scener-built textured municipal fountain vs a sheltered
            # parterre facing the existing trees. No posed or new seated NPC.
            kind='parkFountain' if feature=='fountain' else 'stonePlanter'
            placements=[c+n*.55] if feature=='fountain' else [c+n*1.35+t*1.05,c+n*1.35-t*1.05]
            items=[dict(kind='decoration',model=kind,variant=records[kind]['id'],point=q.tolist(),
                        yaw=bearing(n),scale=1.,domain='public-square') for q in placements]
            shapes=[prop_outline(row,records) for row in items];solids=geo.union_all(shapes)
            if not pad.covers(solids.buffer(.24)) or through.dwithin(solids,1.15):continue
            goal=np.round(c-(1.55 if feature=='fountain' else .45)*n,3)
            centerline=geo.LineString([a,goal]);lane=centerline.buffer(.40,cap_style='round')
            supported=walk.union(raised).buffer(.005)
            if not supported.covers(lane) or protected.intersects(lane) or solids.dwithin(lane,.04):continue
            # The leaf is off the legacy through network and has a stationary
            # radius plus extra clearance on the paved pad even when crowded.
            if not pad.covers(geo.Point(goal).buffer(.62)) or through.dwithin(geo.Point(goal),1.24):continue
            leaf=len(graph['nodes']);graph['nodes'].append(goal.tolist())
            graph['edges'].append([idx,leaf,-1,0]) # one short, single-file leisure spur
            park=PLACE_KINDS.index('park');focus=np.mean(placements,axis=0).round(3).tolist()
            graph['places'].append([leaf,park]);graph['dwell'].append([leaf,park,*focus])
            inner=pad.buffer(-.28,join_style='mitre')
            return items,[(inner,WALK_SLAB),(raised.difference(inner),WALK_PAVERS)],raised,dict(
                feature=feature,pad=list(pad.exterior.coords),area=raised.area,centre=c.tolist(),
                entrance=idx,entry=a.tolist(),node=leaf,goal=goal.tolist(),focus=focus,
                sites=[q['point'] for q in items],pathWidth=2.1,throughWidth=width)
    raise ValueError(f'No safe legal public-square room fits {spec}')

def furnish(plan,survey,road,walk,city,trees,fixtures,obstacles,people,patrols,controls):
    sites=plan.get('publicSquares',())
    if not sites:return [],[],geo.Polygon(),[]
    if not people:raise ValueError('Public squares require an actual walking network')
    grass=geo.union_all([g for g,k in survey.cover if k=='grass']);records=catalog()
    private=[q.parcel for q in getattr(survey,'infill_sites',())]+list(getattr(survey,'private_driveways',()))
    old=[*obstacles,*private,*survey.footprints.geometries,*getattr(survey,'entrance_paths',()),
         *[p.buffer(1.6) for p in survey.doors.geometries]]
    if getattr(survey,'transport',None):old.append(survey.transport.ground_reserve)
    traits=getattr(survey,'tree_traits',{})
    for p in trees:
        _,scale,model=tree_trait(traits,p);old.append(geo.Point(p).buffer(TREE_RADIUS[model]*scale))
    old.extend(fixture_envelope(q,records) for q in fixtures)
    old.extend(geo.Point(h['point']).buffer(.30) for c in controls for h in c['heads'])
    old_index=geo.STRtree(old)
    coords=np.asarray(people['nodes']);edges=np.asarray(people['edges'],int)
    lines=list(geo.linestrings(coords[edges[:,:2]]))
    lines.extend(geo.LineString(q[:len(q)//2+1]) for q in patrols if len(q)>=2)
    lines.extend(geo.LineString([coords[i],q[2:4]]) for q in people['dwell'] for i in [int(q[0])])
    line_index=geo.STRtree(lines);rows=[];patches=[];used=[];log=[]
    names=set()
    for site in sites:
        name=site['name'];line=geo.LineString(site['path'])
        matches=[w for path,w in survey.paths if path.equals(line)]
        if (not name.strip() or name in names or len(matches)!=1 or matches[0]<3 or
            not 1<=len(site['rooms'])<=3):raise ValueError(f'Invalid public-square promenade: {name}')
        names.add(name);rooms=[]
        for spec in site['rooms']:
            lo,hi=spec['stations']
            search=geo.LineString([line.interpolate(s) for s in np.linspace(lo,hi,9)]).buffer(13)
            lawn=grass.intersection(search)
            local=geo.union_all([g.intersection(search) for g in old_index.geometries[old_index.query(search,predicate='intersects')]])
            local=geo.union_all([local,road.intersection(search).buffer(.95)])
            old_walk=walk.intersection(search)
            through=geo.union_all(line_index.geometries[line_index.query(search,predicate='intersects')])
            items,layers,raised,room=fit_room(spec,line,matches[0],lawn,old_walk,local,through,city,people,records,used)
            rows.extend(items);patches.extend(layers);used.append(raised);rooms.append(room)
        log.append(dict(name=name,rooms=rooms))
    return rows,patches,geo.union_all(used),log
