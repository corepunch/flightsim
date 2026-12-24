"""Reinforced storage hardstands and fitted photographic work-yard marks.

Pure visual terrain finishes on actual authored industrial parcels. Existing
road, footway, furniture, door/drive reservations and traffic remain intact.
"""
from collections import Counter
import math
import random

import numpy as np
import shapely as geo
from city.industrial_yards import ACCESS,PROFILES,PLANT_PROGRAMS,container_door_access
from city.decorations import catalog,prop_outline
from city.terrain.finishes import LOT_ASPHALT
from city.terrain.mesh import GROUND_CONCRETE

# Explicit packed detail-material slots in City.h, not public road details.
YARD_REPAIR,YARD_DUST,YARD_WHITE,YARD_YELLOW=84,85,86,87
STORAGE=frozenset(('container','palletStack','barrelCluster','tirePile','dumpster','recycleDumpster','utility','dockForklift'))
PLANT=frozenset(('industrialTankLow','industrialTankTall','industrialSilo'))


def rectangle(y,x0,x1,z0,z1):
    return geo.Polygon([y.at(x,z) for x,z in ((x0,z0),(x1,z0),(x1,z1),(x0,z1))])


def planar(city,shape):
    """No height change: every overlapped 5m relief cell must be a plane.

    The terrain cooker already nodes all shared 5m grid lines. A new
    material split on these planar cells cannot alter collision height.
    Skip a non-planar whole hardstand, retain the original asphalt and
    use its existing mesh for visual paint/dust instead.
    """
    xmin,zmin,xmax,zmax=shape.bounds
    x0,z0=np.floor((np.array([xmin,zmin])-city.low)/5).astype(int)
    x1,z1=np.ceil((np.array([xmax,zmax])-city.low)/5).astype(int)
    if min(x0,z0)<0 or x1>=city.field.shape[1] or z1>=city.field.shape[0]:return False
    sample=city.field[z0:z1+1,x0:x1+1].astype(int)
    return not np.any(np.diff(np.diff(sample,axis=0),axis=1))


def ground_policy(plan,yards,cargo,decor,old_markings,patches,road,walk,city,fixtures=None):
    """Partition only old asphalt under real programs, append local stamps."""
    records=catalog();props=[*cargo,*decor]
    fixtures=props if fixtures is None else fixtures
    old_lots=geo.union_all([p for p,k in patches if k==LOT_ASPHALT])
    old_paint=geo.union_all([g for g,_ in old_markings])
    roadwalk=road.union(walk)
    all_slabs=[];all_marks=[];report={};diagnostics={}
    for y in yards:
        usable=y.area.intersection(old_lots).difference(roadwalk)
        if usable.is_empty:continue
        here=[q for q in props if 'deckLevel' not in q and y.area.covers(geo.Point(q['point']))]
        hulls=[prop_outline(q,records) for q in here]
        names=[q.get('model',q['kind']) for q in here]
        local_fixtures=[q for q in fixtures if 'deckLevel' not in q and y.area.covers(geo.Point(q['point']))]
        fixture_hulls=[prop_outline(q,records) for q in local_fixtures]
        door_areas=[container_door_access(q) for q in local_fixtures if q['kind']=='container']
        other_hulls=[h for h,q in zip(fixture_hulls,local_fixtures) if q.get('model',q['kind']) not in STORAGE]
        lane=y.lane.buffer(ACCESS/2,cap_style='flat')
        drive=lane.buffer(.8)
        turn=y.clear.buffer(.8)
        paint=old_paint.intersection(y.area)
        blocked=geo.union_all([*fixture_hulls,*door_areas,paint,drive,turn])
        # Grime can naturally continue underneath an actual cargo stack;
        # it is a floor photograph, not a blocking fixture. Still keep
        # actual door/vehicle zones and every painted boundary clean.
        dirt_blocked=geo.union_all([*other_hulls,*door_areas,paint,drive,turn])
        slabs=[];bands=[];plant_edges=[];deferred=0
        def slab(shape,program):
            nonlocal deferred
            actual=shape.intersection(usable)
            if actual.is_empty or actual.area<2:return
            if not planar(city,actual):
                deferred+=1;return
            slabs.append(actual)
        # Exact already-authored approach, not a new road or invented lane.
        slab(lane.intersection(y.area),'driveway throat')
        radius=PROFILES[y.kind][2]
        if y.kind in PLANT_PROGRAMS:
            # Heavy foundations follow each actual vessel, not a blanket
            # recolor of the whole industrial compound.
            for hull,name in zip(hulls,names):
                if name in PLANT:
                    # At a radius-constrained plant there may only be
                    # room for the original vessel foundation.
                    pad=hull.buffer(.75,join_style='mitre')
                    if turn.intersects(pad) or not y.area.covers(pad):pad=hull
                    slab(pad,'machinery foundation')
                    coords=np.asarray(hull.exterior.coords)-y.origin
                    xs=coords@y.u;zs=coords@y.v
                    plant_edges.append((float(xs.min()),float(xs.max()),float(zs.min())-.38))
        else:
            width={'container':7.5,'freight':6.3,'workshop':4.5}[y.kind]
            outer=y.width/2-.45
            inner=max(radius+1.05,y.width/2-width)
            for side in (-1,1):
                candidates=[]
                for hull,name,row in zip(hulls,names,here):
                    if name not in STORAGE:continue
                    delta=np.array(row['point'])-y.origin
                    if side*(delta@y.u)<inner-.75:continue
                    local=(np.asarray(hull.exterior.coords)-y.origin)@y.v
                    candidates.extend(local)
                if not candidates or outer-inner<1.6:continue
                z0=max(2.5,min(candidates)-1.0);z1=min(y.depth-.55,max(candidates)+1.0)
                if z1-z0<3:continue
                a,b=sorted((side*inner,side*outer))
                shape=rectangle(y,a,b,z0,z1)
                slab(shape,'lateral storage')
                bands.append((side,inner,z0,z1))
            rear=[]
            for hull,name,row in zip(hulls,names,here):
                if name not in STORAGE:continue
                delta=np.array(row['point'])-y.origin
                if delta@y.v<y.depth-13:continue
                rear.append(np.asarray(hull.exterior.coords)-y.origin)
            if rear:
                local=np.vstack(rear);xs=local@y.u;zs=local@y.v
                x0=max(-outer,float(xs.min())-1.0);x1=min(outer,float(xs.max())+1.0)
                z0=max(y.depth*.48+radius+1.05,float(zs.min())-1.0)
                z1=min(y.depth-.55,float(zs.max())+1.0)
                if x1-x0>4 and z1-z0>2:
                    slab(rectangle(y,x0,x1,z0,z1),'rear storage')
                    bands.append((0,z0,x0,x1))
        concrete=geo.union_all(slabs)
        remaining=usable.difference(concrete)
        all_slabs.extend(slabs)
        rng=random.Random(f"{plan['seed']}:industrial-ground:{y.key}")
        local_marks=[];mark_shapes=[]
        def accept(kind,center,normal,direction,w,h,purpose):
            center=np.asarray(center);normal=np.asarray(normal);direction=np.asarray(direction)
            axes=np.stack([normal*w,direction*h])
            outline=geo.Polygon(center+np.array([[-1,-1],[1,-1],[1,1],[-1,1]])@axes)
            safe=outline.buffer(.035,quad_segs=2)
            obstacles=dirt_blocked if kind==YARD_DUST else blocked
            if not usable.covers(safe) or obstacles.intersects(safe):return False
            if kind==YARD_REPAIR and not remaining.covers(safe):return False
            if any(safe.intersects(p) for p in mark_shapes):return False
            local_marks.append((kind,center,normal,direction,w,h,purpose))
            mark_shapes.append(outline);return True
        def paint_line(a,b,kind,width,purpose,dashed=False):
            a,b=np.asarray(a),np.asarray(b);span=np.linalg.norm(b-a)
            if span<.45:return
            # Clip desired operational line around real hulls, doors and
            # old marks. No stripe crosses the freight maneuver/driveway.
            axis=geo.LineString([a,b])
            free=axis.intersection(usable.buffer(-width*.5-.05)).difference(blocked.buffer(width*.5+.06))
            for piece in geo.get_parts(free):
                if piece.geom_type!='LineString' or piece.length<.45:continue
                coords=np.asarray(piece.coords);d=coords[-1]-coords[0];length=np.linalg.norm(d)
                if length<.45:continue
                along=d/length;across=np.array([-along[1],along[0]])
                # Short metric photo strips retain grain rather than
                # stretching a single marking across a 50m apron.
                count=max(1,int(math.ceil(length/3.2)))
                stride=length/count;gap=min(.32 if dashed else .10,stride*.25)
                for i in range(count):
                    extent=(stride-gap)*.5
                    if extent<.17:continue
                    accept(kind,coords[0]+along*((i+.5)*stride),across,along,width*.5,extent,purpose)
        # The loading lanes are measured storage bands, not arbitrary
        # centreline clutter. Paint their inner operational boundary.
        for side,inner,z0,z1 in bands:
            if side:
                x=side*(inner+.18)
                paint_line(y.at(x,z0+.15),y.at(x,z1-.15),YARD_YELLOW,.18,'storage lane edge')
                # The actual lateral band extends from the lane edge to
                # the working yard boundary; cap it with a short bracket.
                paint_line(y.at(x,z0+.15),y.at(side*(inner+1.7),z0+.15),YARD_YELLOW,.18,'storage lane entry')
            else:
                z=inner+.18
                paint_line(y.at(z0+.2,z),y.at(z1-.2,z),YARD_YELLOW,.18,'rear loading boundary',True)
        # A safety edge in front of actual machinery foundations is
        # associated with the vessel itself, not an anonymous apron line.
        for x0,x1,z in plant_edges:
            paint_line(y.at(x0+.2,z),y.at(x1-.2,z),YARD_YELLOW,.18,'machinery foundation edge',True)
        # Every ground cargo unit gets the *available* side/back bay
        # outline. The +Z model door end is left open for actual loading.
        for row in here:
            if row['kind']!='container':continue
            center=np.asarray(row['point']);angle=row['yaw'];f=np.array([math.sin(angle),math.cos(angle)]);r=np.array([math.cos(angle),-math.sin(angle)])
            half=1.22;depth=6.095 if row['variant']>=4 else 3.03
            for side in (-1,1):
                edge=center+r*side*(half+.36)
                paint_line(edge-f*(depth+.28),edge+f*(depth-.12),YARD_WHITE,.15,'cargo bay side')
            edge=center-f*(depth+.28)
            paint_line(edge-r*(half+.36),edge+r*(half+.36),YARD_WHITE,.15,'cargo bay closed end')
        # Local dirt belongs near a real storage strip. Repair is allowed
        # only on asphalt, and only on a side shoulder outside maneuvers.
        # These are existing photographic stamps, no texture synthesis.
        for side,inner,z0,z1 in bands:
            if not side:continue
            for z in (z0+2.4,(z0+z1)*.5,z1-2.4):
                if z<=z0+.6 or z>=z1-.6:continue
                x=side*(inner+rng.uniform(1.45,2.1))
                accept(YARD_DUST,y.at(x,z),y.u,y.v,rng.uniform(.5,.8),rng.uniform(.8,1.35),'lateral stock dust')
            for z in (z0+2.,z1-2.):
                x=side*(inner-1.1)
                if accept(YARD_REPAIR,y.at(x,z),y.u,y.v,rng.uniform(.54,.78),rng.uniform(1.05,1.65),'asphalt apron repair'):break
        if y.kind in PLANT_PROGRAMS:
            # Small maintenance dirt near the two real side service zones,
            # never in the pump/tanker turning circle or vessel footprint.
            for side in (-1,1):
                for z in (8.,y.depth-8.):
                    if accept(YARD_DUST,y.at(side*(y.width/2-2.2),z),y.u,y.v,.65,1.25,'plant service dust'):break
        kinds=Counter(q[0] for q in local_marks)
        report[y.key]=dict(concreteArea=round(concrete.area,2),asphaltArea=round(remaining.area,2),nonPlanarHardstandsDeferred=deferred,
            whiteMarks=kinds[YARD_WHITE],yellowMarks=kinds[YARD_YELLOW],dust=kinds[YARD_DUST],repair=kinds[YARD_REPAIR])
        all_marks.extend((kind,center,normal,direction,w,h) for kind,center,normal,direction,w,h,_ in local_marks)
        diagnostics[y.key]=(concrete,mark_shapes,[r[-1] for r in local_marks])
    # Original material surface coverage stays exact; only change the
    # photograph on the accepted local planar pieces. No new sidewalk or
    # road layer, collision/height or survey.cover change.
    concrete=geo.union_all(all_slabs)
    result=[]
    for p,k in patches:
        result.append((p.difference(concrete),k) if k==LOT_ASPHALT and p.intersects(concrete) else (p,k))
    result.extend((p,GROUND_CONCRETE) for p in all_slabs)
    return result,all_marks,report,diagnostics


def append_marks(wear,marks):
    """Append scoped details after public road/hardware stamps; never reorder."""
    for kind,center,normal,along,w,h in marks:wear.stamp(kind,center,normal,along,w,h)
    if marks:wear.index=geo.STRtree([s[0] for s in wear.stamps])
