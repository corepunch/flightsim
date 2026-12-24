"""Authored local, physically verified rear-axle bends on selected through routes.

A fit is a small explicit map recipe, not a per-frame priority exception.
The original directed lanes, vehicles, parking and road surfaces are retained;
only the proven subpath is changed and native stop stations are baked later.
"""
import math
import numpy as np
import shapely as geo
from shapely.ops import substring


def _tangent(a,b):
    d=b-a;length=np.linalg.norm(d)
    if length<.1:raise ValueError('Degenerate authored turn tangent')
    return d/length


def _index(points,where):
    d=np.linalg.norm(points-where,axis=1);ids=np.flatnonzero(d<=.015)
    return int(ids[0]) if len(ids)==1 else None


def _match(rows,keys):
    found=[]
    for i,row in enumerate(rows):
        if 'heights' in row or 'speedProfile' in row:continue # ground through routes only
        p=np.asarray(row['points'],float);indices=[_index(p,q) for q in keys]
        if all(j is not None for j in indices) and all(a<b for a,b in zip(indices,indices[1:])):found.append((i,p,indices))
    if len(found)!=1:raise ValueError(f'Authored turn lane selection is not unique: {keys}')
    return found[0]


def _rectangle(center,u,half):
    right=np.array([-u[1],u[0]]);w,l=half
    return geo.Polygon([center+u*l+right*w,center-u*l+right*w,center-u*l-right*w,center+u*l-right*w])


def _min_radius(p):
    d=np.diff(p,axis=0);length=np.linalg.norm(d,axis=1)
    cross=abs(d[:-1,0]*d[1:,1]-d[:-1,1]*d[1:,0]);span=np.linalg.norm(p[2:]-p[:-2],axis=1)
    if min(length)<.001:raise ValueError('Duplicate fitted turn point')
    radii=np.divide(length[:-1]*length[1:]*span,2*cross,out=np.full(len(cross),np.inf),where=cross>1e-8)
    return float(min(radii))


def _fleet(fleet):
    rows=[]
    for model in fleet:
        h=np.asarray(model['halfSize'],float)+.12;rear=float(model['centers'][2][2]);wheelbase=rear-float(model['centers'][0][2]);radius=wheelbase/math.tan(.54)
        if min(h)<=0 or radius<=0 or not np.isfinite([*h,rear,radius]).all():raise ValueError('Invalid native vehicle dimensions')
        rows.append((model['id'],h,rear,radius))
    return rows


def fit_one(p,indices,radius):
    """Deterministic tangent cubic with the original lane endpoints exact."""
    a0,a1,apex,b0,b1=indices;u=_tangent(p[a0],p[a1]);v=_tangent(p[b0],p[b1]);theta=math.acos(float(np.clip(u@v,-1,1)))
    if not math.radians(35)<theta<math.radians(155):raise ValueError('Authored turn angle outside supported street bend')
    t,_=np.linalg.solve(np.column_stack([u,-v]),p[b0]-p[a1]);corner=p[a1]+t*u;d=radius*math.tan(theta/2);entry=corner-u*d;exit=corner+v*d
    old=geo.LineString(p);s0=old.project(geo.Point(entry));s1=old.project(geo.Point(exit));q0=np.array(old.interpolate(s0).coords[0]);q1=np.array(old.interpolate(s1).coords[0]);stations=np.r_[0,np.cumsum(np.linalg.norm(np.diff(p,axis=0),axis=1))]
    if max(np.linalg.norm(q0-entry),np.linalg.norm(q1-exit))>.02 or not s0<stations[apex]<s1 or s1-s0>35:raise ValueError('Fitted turn endpoints no longer on authored lanes')
    i=int(np.searchsorted(stations,s0,side='right')-1);j=int(np.searchsorted(stations,s1,side='right')-1)
    a=_tangent(p[i],p[i+1]);b=_tangent(p[j],p[j+1]);theta=math.acos(float(np.clip(a@b,-1,1)));handle=4/3*radius*math.tan(theta/4)
    t=np.linspace(0,1,math.ceil(radius*theta/.22)+1)[:,None];z=1-t;curve=(z**3*q0+3*z*z*t*(q0+a*handle)+3*z*t*t*(q1-b*handle)+t**3*q1).round(3)
    corrected=np.vstack([p[:i+1],curve,p[j+1:]])
    # The compressed model data remains at identical millimetre precision.
    # Require old source coordinates outside the local subpath byte-exact.
    assert np.array_equal(corrected[:i+1],p[:i+1]) and np.array_equal(corrected[i+1+len(curve):],p[j+1:])
    return corrected,i,j,len(curve),s0,s1


def fit_through_turns(rows,recipes,road,obstacles,fleet,controls):
    if not recipes:return
    bodies=_fleet(fleet);minRadius=max(x[3] for x in bodies);oppositeWidth=max(x[1][0] for x in bodies);blocked=geo.STRtree(obstacles)
    road=geo.union_all([road]);geo.prepare(road)
    for recipe in recipes:
        if set(recipe)!=set(('approach','apex','departure','opposing','radius')):raise ValueError('Invalid authored through-turn recipe')
        radius=float(recipe['radius']);keys=np.asarray([*recipe['approach'],recipe['apex'],*recipe['departure']],float);oppKeys=np.asarray(recipe['opposing'],float)
        if keys.shape!=(5,2) or oppKeys.shape!=(2,2) or not np.isfinite(keys).all() or not np.isfinite(oppKeys).all() or not minRadius+.2<=radius<=12:raise ValueError('Invalid authored turn support/radius')
        index,p,indices=_match(rows,keys);other,q,_=_match(rows,oppKeys)
        if index==other:raise ValueError('Turn and opposing lane cannot be the same route')
        corrected,i,j,n,s0,s1=fit_one(p,indices,radius)
        actualRadius=_min_radius(corrected[max(0,i-1):min(len(corrected),i+n+3)])
        if actualRadius<minRadius+.10:raise ValueError(f'Fitted turn exceeds native steering limit: {actualRadius:.3f}')
        # Whole original vehicle body swept from true rear axle, including
        # .12m margin and straight shoulders. Opposing lane's actual widest
        # fleet body +.12 margin must remain clear at every fitted sample.
        line=geo.LineString(corrected);s1new=line.project(geo.Point(corrected[i+n]));start=max(0,s0-8);end=min(line.length,s1new+8);local=substring(line,start,end)
        pts=geo.get_coordinates(geo.segmentize(local,.10));dirs=np.gradient(pts,axis=0);dirs/=np.linalg.norm(dirs,axis=1)[:,None];opposing=geo.LineString(q);minimum=math.inf;samples=0
        for name,half,rear,_ in bodies:
            for point,direction in zip(pts,dirs):
                body=_rectangle(point+direction*rear,direction,half)
                gap=body.distance(opposing);minimum=min(minimum,gap);samples+=1
                if not road.covers(body) or blocked.query(body,predicate='intersects').size or gap<oppositeWidth:
                    raise ValueError(f'Fitted turn body not clear for {name} at {point.round(3)} opposing gap {gap:.3f}')
        # Preserve every existing spawn identity/count and order, remapping
        # only station indices to corrected geometry. No new actor slots.
        row=rows[index];oldSpawns=row.get('spawns');remapped=[]
        if oldSpawns is not None:
            for old in oldSpawns:
                if old<=i:new=old
                elif old>j:new=old+n-(j-i)
                else:new=int(np.argmin(np.linalg.norm(corrected-p[old],axis=1)))
                if not 0<=new<len(corrected)-1 or (remapped and new<=remapped[-1]):raise ValueError('Fitted turn cannot preserve original spawn ordering')
                remapped.append(new)
            row['spawns']=remapped
        # Keep every physical signal/phase and stop row. Downstream station
        # values move only by the actual subpath length delta; reject any fit
        # that would move an existing stop point or consume a signal crossing.
        original=geo.LineString(p);delta=line.length-original.length;updated=0
        for control in controls:
            for stop in control['stops']:
                if stop['flow']!=index:continue
                at=float(stop['at'])
                if s0<=at<=s1:raise ValueError('Fitted turn crosses existing signal stop station')
                if at>s1:
                    newAt=round(at+delta,3)
                    if line.interpolate(newAt).distance(original.interpolate(at))>.002:raise ValueError('Fit moves existing physical signal gate')
                    stop['at']=newAt;updated+=1
        row['points']=corrected.tolist()
        shift=max((np.linalg.norm(corrected[new]-p[old]) for old,new in zip(oldSpawns or (),remapped)),default=0)
        print(f'Authored through turn fit {index}: {samples} full fleet poses, radius {actualRadius:.3f}m, opposing center gap {minimum:.3f}m, preserved {len(remapped)} original spawn slots (max physical correction {shift:.3f}m), remapped {updated} downstream signal stations',flush=True)
