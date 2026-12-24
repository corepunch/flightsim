"""Use surveyed finishes without changing the extents of the pavement."""
import shapely as geo

from city.streets.driveways import surface_way, width_metres
from city.streets.network import PAVERS
from city.terrain.finishes import WALK_ASPHALT, WALK_PAVERS, WALK_SLAB
from city.terrain.mesh import GROUND_CONCRETE, ROAD, WALK, parts

# Bound the finish around a path with unspecified width.
MAX_HALF_WIDTH = 4.0
FOOT = {'asphalt':WALK_ASPHALT,'concrete':WALK,'concrete:plates':WALK_SLAB,
        'paving_stones':WALK_PAVERS,'sett':WALK_PAVERS,'cobblestone':WALK_PAVERS}
MOTOR = {'concrete':GROUND_CONCRETE,'concrete:plates':GROUND_CONCRETE,
         'paving_stones':PAVERS,'sett':PAVERS,'cobblestone':PAVERS}


def paths(survey):
    lines = [(g,t) for _,g,t in survey.ways if t.get('highway')=='footway'
             and t.get('footway')!='crossing' and surface_way(t) and t.get('surface')]
    return lines + [(p,{'surface':material}) for p,material in getattr(survey,'plazas',[]) if material]


def walk_finishes(face,paths):
    # Clip before widening so a nearby parallel walk cannot inherit the tag.
    # Flat caps keep a change of finish at the surveyed endpoint.
    by_kind = {}
    for shape,tags in paths:
        slot = FOOT.get(tags.get('surface'),WALK)
        clipped = face.intersection(shape)
        if shape.geom_type=='LineString':
            if not clipped.length:
                continue
            half = width_metres(tags.get('width',''))/2 or MAX_HALF_WIDTH
            footprint = clipped.buffer(half,cap_style='flat',join_style='bevel')
            for piece in parts(face.intersection(footprint)):
                if piece.intersection(clipped).length:
                    by_kind.setdefault(slot,[]).append(piece)
        elif clipped.area:
            by_kind.setdefault(slot,[]).extend(parts(clipped))
    if not by_kind.keys()-{WALK}:
        yield face,WALK
        return
    yield from local_finishes(face,by_kind,WALK)


def finishes(faces,lines,default):
    index = geo.STRtree([g for g,_ in lines])
    for p,_ in faces:
        hits = index.query(p,predicate='intersects')
        if default==WALK:
            yield from walk_finishes(p,(lines[i] for i in hits))
            continue
        labels = {lines[i][1]['surface'] for i in hits
                  if lines[i][1].get('surface') and p.intersection(lines[i][0]).length>0}
        yield p,MOTOR.get(labels.pop(),default) if len(labels)==1 else default


def local_finishes(area,by_kind,default):
    # Where two finishes disagree only their overlap keeps the default.
    groups = {k:geo.union_all(rows) for k,rows in by_kind.items()}
    for k,g in groups.items():
        if k==default:
            continue
        patch = area.intersection(g).difference(geo.union_all([v for j,v in groups.items() if j!=k]))
        if patch.area:
            yield patch,k
            area = area.difference(patch)
    if area.area:
        yield area,default
