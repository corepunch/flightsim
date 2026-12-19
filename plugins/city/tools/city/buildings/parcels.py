"""Partition district building footprints into disjoint lots."""
import numpy as np
import shapely as geo
from shapely.geometry.polygon import orient

from city.terrain.mesh import GRID, parts


def parcels(source):
    """Node surveyed outlines together without trimming buildings to road buffers."""
    polygons,levels = [],[]
    for footprint,heights in source:
        for piece in parts(geo.set_precision(footprint,GRID)):
            polygons.append(piece)
            levels.append(heights)
    shapes = np.array(polygons)
    tree = geo.STRtree(shapes)
    linework = geo.union_all(geo.boundary(shapes),grid_size=GRID)
    faces = geo.get_parts(geo.polygonize(geo.get_parts(linework)))
    owner = {}
    a,b = tree.query(geo.point_on_surface(faces),predicate='within')
    for i,j in zip(a,b):
        if i not in owner or levels[j] > levels[owner[i]]:
            owner[i] = j
    result = []
    for i,j in sorted(owner.items()):
        if faces[i].area >= .5:
            result.append((orient(faces[i],sign=1),*levels[j]))
    return result


def verify_footprints(polys):
    geoms = np.asarray(polys)
    a,b = geo.STRtree(geoms).query(geoms,predicate='intersects')
    use = a < b
    # Covers exact duplicates, containment and partial overlaps.
    conflicts = geo.relate_pattern(geoms[a[use]],geoms[b[use]],'T********')
    if conflicts.any():
        raise ValueError(f'{conflicts.sum()} intersecting building interiors')
    print(f'{len(geoms)} disjoint building parts, {use.sum()} touching pairs',flush=True)
