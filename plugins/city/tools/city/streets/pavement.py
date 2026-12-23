"""Rounded street curbs and raised aprons along cross-block paths."""
import numpy as np
import shapely as geo
from shapely.geometry.polygon import orient
from shapely.ops import nearest_points

from city.streets.network import axis, right
from city.survey import FRAME
from city.terrain.mesh import RAMP_WING, parts


CORNER_RADIUS = 2.4
APRON = 3.0
PATH_REACH = 14.0
HOLE = 4.0


def round_corners(road,walk,ramps):
    """Replace projecting sidewalk tips with tangent arcs shared by walk and asphalt."""
    # End the arc before either flare of a lowered curb, including garage drives.
    protected = []
    for x,z,vx,vz,half in ramps:
        center = np.array([x,z])
        offset = np.array([-vz,vx])*(half+RAMP_WING)
        protected.append(geo.LineString([center-offset,center+offset]))
    cuts = geo.STRtree(protected)
    # A corner usually touches only its own block pavement. Subtract the
    # nearby disjoint components instead of overlaying the entire city.
    sidewalk = geo.STRtree(list(parts(walk)))

    def fits(corner):
        for i in sidewalk.query(corner):
            corner = corner.difference(sidewalk.geometries[i])
            if corner.area<=1e-6:
                return True
        return corner.area<=1e-6

    def ring(boundary):
        points = np.asarray(boundary.coords)[:-1]
        # With asphalt on the left, only right turns project into the road.
        for i,p in enumerate(points):
            a,b = points[i-1]-p,points[(i+1)%len(points)]-p
            la,lb = np.linalg.norm(a),np.linalg.norm(b)
            if min(la,lb)<.1 or right(a)@b<=0:
                yield p
                continue
            u,v = a/la,b/lb
            cosine = u@v
            if abs(cosine)>.99:
                yield p
                continue
            # Distance from the old tip to tangency is radius * tan(turn/2).
            tangent = np.sqrt((1+cosine)/(1-cosine))
            reach = min(CORNER_RADIUS*tangent,la/2,lb/2)
            if len(cuts):
                tip = geo.Point(p)
                reach = min(reach,tip.distance(cuts.geometries[cuts.nearest(tip)]))
            if reach<.05:
                yield p
                continue
            center = p+(u+v)*reach/(1+cosine)
            ends = p+np.array([u,v])*reach
            rays = np.linspace(*ends,9)-center
            arc = center+rays*(reach/tangent)/np.linalg.norm(rays,axis=1)[:,None]
            arc[[0,-1]] = ends
            # A bare shoulder or a narrow footway cannot supply a whole corner.
            if not fits(geo.Polygon([p,*arc])):
                yield p
            else:
                yield from arc

    rounded = []
    for piece in parts(road):
        piece = orient(piece,sign=1)
        rounded.append(geo.Polygon(list(ring(piece.exterior)),[list(ring(h)) for h in piece.interiors]))
    asphalt = geo.union_all(rounded)
    return asphalt,walk.difference(asphalt)


def _outward(a,b,ccw):
    """Unit normal pointing out of the lot. `a` and `b` follow its ring."""
    edge = b-a
    length = float(np.linalg.norm(edge))
    normal = right(edge/length)
    return -normal if ccw else normal


def _rectangle(a,b,normal,depth):
    return geo.Polygon([a,b,b+normal*depth,a+normal*depth])


def _corner(point,left,right):
    quad = geo.Polygon([point,point+left,point+left+right,point+right])
    if not quad.is_valid or quad.area<0.02:
        return None
    return quad


def _key(point):
    return (round(float(point[0]),5),round(float(point[1]),5))


def _wall_rectangles(footprints,target,road):
    """One rectangle per wall whose whole length stands within reach of a path."""
    extras,ends = [],{}
    for shape in footprints:
        for part in geo.get_parts(shape):
            if part.geom_type!='Polygon':
                continue
            ring = part.exterior
            ccw = ring.is_ccw
            coords = list(ring.coords)
            for a,b in zip(coords,coords[1:]):
                a,b = np.asarray(a,dtype=float),np.asarray(b,dtype=float)
                if np.linalg.norm(b-a)<0.5:
                    continue
                da,db = target.distance(geo.Point(a)),target.distance(geo.Point(b))
                if not (0.05<da<=PATH_REACH and 0.05<db<=PATH_REACH):
                    continue
                normal = _outward(a,b,ccw)
                mid = (a+b)/2
                # The apron belongs on the side that faces the walk. Stop at
                # the walk so the test does not run on into the roadway.
                probe = geo.LineString([mid+normal*0.05,mid+normal*(PATH_REACH+0.5)])
                hit = probe.intersection(target)
                if hit.is_empty:
                    continue
                bridge = geo.LineString([mid,nearest_points(geo.Point(mid),hit)[1]])
                if bridge.intersection(road).length>0.05:
                    continue
                depth = min(APRON,max(da,db))
                extras.append(_rectangle(a,b,normal,depth))
                offset = normal*depth
                for end in (a,b):
                    ends.setdefault(_key(end),[]).append(offset)
    for key,offsets in ends.items():
        if len(offsets)!=2:
            continue
        quad = _corner(np.asarray(key,dtype=float),offsets[0],offsets[1])
        if quad is not None:
            extras.append(quad)
    return extras


def _solid(surface,clip,frame):
    """Merge the pieces, drop scraps and fill cracks smaller than a step."""
    surface = geo.make_valid(surface)
    kept = []
    for part in geo.get_parts(surface):
        if part.geom_type!='Polygon' or part.area<0.3:
            continue
        holes = [ring for ring in part.interiors if geo.Polygon(ring).area>=HOLE]
        kept.append(geo.Polygon(part.exterior,holes))
    if not kept:
        return geo.Polygon()
    return geo.union_all(kept).difference(clip).intersection(frame)


def path_sidewalks(survey,road,trails,bays):
    """A straight apron along each path-facing wall, and a link back to the path."""
    walls = [p for p,t in zip(survey.footprints.geometries,survey.tags) if t['building']!='industrial']
    blocked = geo.union_all([road,*survey.footprints.geometries,*[p for p,_ in survey.cover],
                             *[bay.approach(road) for bay in bays]])
    aprons = _wall_rectangles(walls,trails,road)
    apron = geo.union_all(aprons).difference(blocked).intersection(survey.frame) if aprons else geo.Polygon()
    links = []
    for line,width in survey.paths:
        # A link about every 30 m. It starts on the path and runs 0.5 m
        # into the apron so the two raised surfaces share an edge.
        spans = round(line.length/30)
        for i in range(1,spans):
            d = line.length*i/spans
            center = np.array(line.interpolate(d).coords[0])
            across = right(axis(line,d))
            for side in (-1,1):
                ray = geo.LineString([center,center+across*side*(PATH_REACH+width/2)])
                hit = ray.intersection(apron)
                if hit.is_empty:
                    continue
                depth = geo.Point(center).distance(hit)
                if depth<=width/2:
                    continue
                strip = geo.LineString([center,center+across*side*(depth+0.5)]).buffer(1.25,cap_style='flat')
                if strip.disjoint(blocked) and survey.frame.covers(strip):
                    links.append(strip)
    if apron.is_empty and not links:
        return geo.Polygon()
    return _solid(geo.union_all([apron,*links]),road,survey.frame)


def park_plazas(survey,parks,road,walk,trees,bays):
    """Make a planted park into a destination: a paved node with seats and light.

    Use the existing path network, never draw a circular plaza isolated in
    grass. Orient seats toward the square while keeping the main path open.
    """
    blocked=geo.STRtree([road,*survey.footprints.geometries,*getattr(survey,'entrance_paths',[]),
                         *[b.approach(road) for b in bays]])
    paths=geo.union_all([line for line,_ in survey.paths])
    occupied=[geo.Point(p) for p in trees]+[p for _,p,_ in survey.controls]+[p for p,_ in survey.uses]
    plazas=[]
    for park in parks:
        network=paths.intersection(park.buffer(-5))
        if network.is_empty:
            continue
        center=nearest_points(park.centroid,network)[1]
        p=np.array(center.coords[0]); plaza=center.buffer(3.9,quad_segs=8)
        if not park.covers(plaza) or blocked.query(plaza,predicate='intersects').size or not plaza.intersects(walk):
            continue
        plazas.append(plaza)
        for angle in np.linspace(0,2*np.pi,8,endpoint=False):
            out=np.array([np.cos(angle),np.sin(angle)])
            seat=geo.Point(p+out*3.1)
            if walk.distance(seat)<1.15 or any(seat.dwithin(q,2.1) for q in occupied):
                continue
            if len([q for q in occupied if center.dwithin(q,4)])>=4:
                break
            bearing=str(round(np.degrees(np.arctan2(-out[0],out[1])))%360)
            survey.uses.append((seat,dict(amenity='bench',direction=bearing)))
            occupied.append(seat)
        # A lamp and bin on the plaza shoulder, not on the cross-block path.
        for kind,angle in (('lamp',.6),('bin',.6+np.pi)):
            for da in np.arange(0,2*np.pi,.45):
                out=np.array([np.cos(angle+da),np.sin(angle+da)])
                point=geo.Point(p+out*3.3)
                if walk.distance(point)<.7 or any(point.dwithin(q,1.35) for q in occupied): continue
                if kind=='lamp': survey.controls.append((None,point,dict(highway='street_lamp')))
                else: survey.uses.append((point,dict(amenity='waste_basket')))
                occupied.append(point); break
    return geo.union_all(plazas)


def terminal_walks(lines,road,walk,footprints,*,frame=FRAME):
    """Complete the pavement across a blind street end where land permits.

    A stub ending in a working yard can remain open. A residential dead end
    should not have two sidewalks that stop abruptly with no curb return.
    """
    from collections import Counter
    ends=Counter(tuple(np.round(p,5)) for line,_ in lines for p in (line.coords[0],line.coords[-1]))
    index=geo.STRtree([p for p in footprints])
    tolerance=walk.buffer(.01)
    geo.prepare(tolerance)
    caps=[]
    for line,tags in lines:
        left,right_width=tags.get('sidewalks',(0,0))
        if min(left,right_width)<1:
            continue
        half=float(tags['width'])/2
        depth=min(left,right_width,3.)
        for end in (0,-1):
            p=np.array(line.coords[end]); point=geo.Point(p)
            if ends[tuple(np.round(p,5))]!=1 or frame.boundary.distance(point)<half+depth:
                continue
            out=axis(line,0 if not end else line.length)*(-1 if not end else 1)
            across=right(out)
            l,r=(left,right_width) if end else (right_width,left)
            cap=geo.Polygon([p-across*(half+l),p+across*(half+r),
                             p+out*depth+across*(half+r),p+out*depth-across*(half+l)])
            if index.query(cap,predicate='intersects').size or not frame.covers(cap):
                continue
            cap=cap.difference(road)
            if cap.area>.5 and tolerance.intersects(cap):
                caps.append(cap)
    return geo.union_all(caps)
