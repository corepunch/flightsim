"""Cook distribution cable spans from the same poles used for collision and art."""
import itertools
import math

import numpy as np
import shapely as geo

MIN_SPAN, MAX_SPAN = 18., 58.
MIN_CLEARANCE = 4.8


def sag(length):
    return min(1.15,.023*length)


def anchors(point,yaw,model,scale=1):
    """Local coordinates are shared with the Scener pole's manifest."""
    c,s = math.cos(yaw),math.sin(yaw)
    return np.asarray(model['wireAttachments'])*scale@np.array([[c,0,-s],[0,1,0],[s,0,c]])+point


def cable_pair(a,b,model,*,road,obstacles,city=None):
    """Full cable envelope, not merely endpoints, must be clear."""
    delta = np.asarray(b['point'])-a['point']
    length = np.linalg.norm(delta)
    if not MIN_SPAN<=length<=MAX_SPAN:
        return False
    direction = delta/length
    # Equal facing keeps the three phase conductors in order. The
    # crossarms are perpendicular to the shared street-side alignment.
    if any(abs(direction@np.array([math.sin(row['yaw']),math.cos(row['yaw'])]))<.985 for row in (a,b)):
        return False
    if math.cos(a['yaw']-b['yaw'])<.985:
        return False
    endpoints=[]
    for row in (a,b):
        x,z=row['point']
        y=row.get('y',0.0)
        endpoints.append(anchors([x,y,z],row['yaw'],model,row.get('scale',1)))
    A,B = endpoints
    for start,end in zip(A,B):
        segment = geo.LineString([start[[0,2]],end[[0,2]]])
        clear = segment.buffer(.22,cap_style='flat')
        if road.intersects(clear) or obstacles.query(clear,predicate='intersects').size:
            return False
        if city is not None:
            t=np.linspace(0,1,math.ceil(length)+1)
            pts = start+t[:,None]*(end-start)
            pts[:,1]-=4*sag(length)*t*(1-t)
            if np.min(pts[:,1]-city.elevation(pts[:,[0,2]]))<MIN_CLEARANCE:
                return False
    return True


def connections(poles,model,*,road,obstacles,city=None):
    """Greedy short spans, at most one continuation in each axial direction."""
    result=[];slots=set()
    pairs=sorted((np.linalg.norm(np.asarray(a['point'])-b['point']),i,j)
                 for (i,a),(j,b) in itertools.combinations(poles,2))
    records=dict(poles)
    for _,i,j in pairs:
        a,b=records[i],records[j]
        ab=np.asarray(b['point'])-a['point']
        slots_pair=((i,ab@np.array([math.sin(a['yaw']),math.cos(a['yaw'])])>0),
                    (j,ab@np.array([math.sin(b['yaw']),math.cos(b['yaw'])])<0))
        if any(s in slots for s in slots_pair):continue
        if cable_pair(a,b,model,road=road,obstacles=obstacles,city=city):
            slots.update(slots_pair);result.append((i,j))
    return result


def complete_runs(place,plan,district):
    """Place only companions that immediately connect to an existing pole.

    Each additional pole goes through the normal furniture placement policy.
    Retain the original random street inventory and do not consume its RNG.
    """
    model=place.records['utilityPole']
    from city.streets.network import axis,right
    roads=[(geo.LineString(row['points']),plan['profiles'][row['profile']]) for row in plan['roads']]
    barriers=geo.STRtree([p.buffer(.55) for p in place.survey.footprints.geometries])
    originals=[p for p in place.props if p['model']=='utilityPole']
    rows=list(originals)
    # Start with a sparse, deterministic run and fill in missing short spans.
    for a in originals:
        point=geo.Point(a['point'])
        line,profile=min(roads,key=lambda row:row[0].distance(point))
        d=line.project(point)
        u=axis(line,d)
        p=np.asarray(line.interpolate(d).coords[0]);out=right(u)
        sign=1 if (np.asarray(a['point'])-p)@out>0 else -1
        width=profile['sidewalks'][0 if sign<0 else 1]
        if width<3.4:continue
        tangent=np.array([math.sin(a['yaw']),math.cos(a['yaw'])])
        if abs(tangent@u)<.985:continue
        for direction in (-1,1):
            aligned=lambda b: np.dot(np.asarray(b['point'])-a['point'],u)*direction>0
            if any(aligned(b) and cable_pair(a,b,model,road=place.road,obstacles=barriers)
                   for b in rows if b is not a): continue
            for distance in (36,27,45,24):
                station=d+direction*distance
                if not 6<station<line.length-6:continue
                center=np.array(line.interpolate(station).coords[0]);heading=axis(line,station)
                if abs(heading@u)<.985:continue
                n=right(heading)*sign
                at=center+n*(profile['width']/2+1.12)
                if district(at)!=a['district']:continue
                candidate=dict(point=at.tolist(),yaw=a['yaw'],scale=1)
                if not cable_pair(a,candidate,model,road=place.road,obstacles=barriers):continue
                behind=at+n*1.25
                lane=geo.Polygon(behind+np.array([[-1,-1],[1,-1],[1,1],[-1,1]])@np.stack([heading*.75,n*.9]))
                if place.propose('utilityPole',at,a['yaw'],a['domain'],a['district'],place.walk,
                                 behind=lane,spacing=18,half_clear=.10):
                    rows.append(place.props[-1]);break


def bake(props,records,*,road,buildings,rail,city):
    """The finally accepted fixture list is authoritative (rail may reject poles)."""
    model=records['utilityPole']
    pole_id=model['id']
    poles=[(i,dict(point=[x,z],yaw=yaw,scale=scale,y=float(y)))
           for i,(kind,x,y,z,yaw,scale,id) in enumerate(props)
           if kind==26 and id==pole_id]
    obstacles=geo.STRtree([*[p.buffer(.55) for p,_,_ in buildings],*[p.buffer(3.0) for p in rail]])
    return connections(poles,model,road=road,obstacles=obstacles,city=city)
