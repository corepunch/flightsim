"""Roof profiles for district lots in local metres."""
import numpy as np
import shapely as geo

from city.survey import number
from city.terrain.mesh import lot_axes


def finish(tags):
    return {'zinc':1,'metal':1,'slate':2,'tile':3,'glass':4,'grass':5}.get(
        tags.get('roof:material'),3 if tags.get('roof:colour')=='brown red' else 0)


def roof(poly,tags,storey):
    """Return roof triangles above the eaves in local metres. Keep courtyards open."""
    shape = tags.get('roof:shape')
    levels = number(tags.get('roof:levels'))
    if shape=='flat' or (not levels and shape not in (
            'gabled','gambrel','double_saltbox','quadruple_saltbox','pyramidal','hipped','mansard','skillion')):
        return np.empty((0,3,3))
    # Keep the surveyed vertices, but intersect oblique ridges at full
    # precision. Snapping a cut to the street grid can move it off the wall.
    poly = geo.set_precision(poly,0)
    origin,u,v,length,span = lot_axes(poly)
    # Leave narrow ledges and tiny footprint fragments flat.
    if span<3 or poly.area<16:
        return np.empty((0,3,3))
    rise = number(tags.get('roof:height')) or (storey*levels if levels else min(storey*.7,span*.55))
    if shape=='skillion':
        direction = number(tags.get('roof:direction'),None)
        if direction is None:
            return np.empty((0,3,3))
        slope = np.array([np.sin(np.radians(direction)),-np.cos(np.radians(direction))])
        projection = geo.get_coordinates(poly)@slope
        lines = []
        def height(points):
            return rise*(projection.max()-points@slope)/np.ptp(projection)
    elif shape in ('gabled','gambrel','double_saltbox'):
        # Intersections with the perimeter also split the gable ends.
        cuts = [.5] if shape=='gabled' else [.16,.5,.84]
        heights = [0,rise,0] if shape=='gabled' else [0,.78*rise,rise,.78*rise,0]
        lines = []
        for f in cuts:
            a = origin+v*(span*f)
            lines.append(geo.LineString([a-u,a+u*(length+1)]).intersection(poly))
        def height(points):
            return np.interp((points-origin)@v/span,[0,*cuts,1],heights)
    else:
        # Only the attic count is usually known. Offset the courtyard
        # as well as the outer ring to form a steep skirt under a cap.
        inset = span*.49 if shape in ('pyramidal','hipped') else min(span*.32,rise*.46)
        cap = poly.buffer(-inset,join_style='mitre')
        # On L-shaped, stepped or chamfered lots a rectangular half-span
        # overestimates the available roof depth. Reduce the setback until
        # a real ridge/cap fits; don't silently turn the attic into wall.
        while cap.is_empty and inset>.35:
            inset *= .75
            cap = poly.buffer(-inset,join_style='mitre')
        if cap.is_empty:
            return np.empty((0,3,3))
        lines = [cap.boundary]
        def height(points):
            return np.minimum(1,geo.distance(geo.points(points),poly.boundary)/inset)*rise
    # A long edge can bridge a hole in the unconstrained triangulation.
    # Split boundary edges only if needed. Never ship a partial roof.
    # A computed intersection can lie a few ulps outside its edge.
    envelope = poly.buffer(1e-7)
    for boundary in (poly,geo.segmentize(poly,3)):
        mesh = geo.delaunay_triangles(geo.GeometryCollection([boundary,*lines]))
        faces = geo.get_parts(mesh)
        faces = faces[geo.covered_by(faces,envelope)]
        if len(faces) and abs(geo.area(faces).sum()-poly.area)<.001:
            break
    else:
        return np.empty((0,3,3))
    points = geo.get_coordinates(faces).reshape(-1,4,2)[:,:3]
    y = height(points)
    result = np.stack((points[:,:,0],y,points[:,:,1]),axis=2)
    if shape in ('gabled','gambrel','double_saltbox','skillion'):
        # Close only boundary edges. Internal pairs have opposite winding.
        ends = {}
        for triangle in result:
            for a,b in zip(triangle,triangle[[1,2,0]]):
                key = (tuple(b),tuple(a))
                if key in ends:
                    del ends[key]
                else:
                    ends[(tuple(a),tuple(b))] = (a,b)
        walls = []
        for a,b in ends.values():
            c,d = [a[0],0,a[2]],[b[0],0,b[2]]
            if a[1]>.001:
                walls.append([b,a,c])
            if b[1]>.001:
                walls.append([b,c,d])
        if walls:
            result = np.concatenate((result,walls))
    return result
