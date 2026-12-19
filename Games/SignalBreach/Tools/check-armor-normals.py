#!/usr/bin/env python3
"""Exercise smooth rounded sides, a UV seam, and hard cap boundaries."""
import ast
import math
import re

from enemy_mesh import EnemyMesh, loft, packed_layout, rigid, stage

model = EnemyMesh("Actor", "Root", (0, 0, 0))
rings = [[(math.cos(i*math.tau/8), math.sin(i*math.tau/8), z) for i in range(8)]
         for z in (0., 1.)]
loft(model, "Shell", rings, lambda p:p, [rigid(0)]*2, "plate", ("plate","plate"))
for chart in model.charts:
    chart.measure()
layout = packed_layout(model.charts)

def data(doc, key):
    return ast.literal_eval(re.search(rf'\b{key} = (\[.*\])',doc)[1])

flat = stage(model,layout,False)
smooth = stage(model,layout,False,smooth_charts={"Shell"})
pp = data(smooth,"points")
nn = data(smooth,"normals")
nf = data(flat,"normals")
assert pp == data(flat,"points")
assert nn[:48] != nf[:48] and nn[48:] == nf[48:], "only the curved side should change"
seam = [n for p,n in zip(pp[:48],nn[:48]) if p == (1,0,0)]
assert len(seam) > 1 and len(set(seam)) == 1, seam
for p,n in zip(pp[:48],nn[:48]):
    assert math.dist((p[0],p[1],0),n) < 1e-5, (p,n)
assert "primvars:st" in smooth and data(smooth,"primvars:st") == data(flat,"primvars:st")
print("Rounded normals continuous across the UV seam; caps and UVs unchanged.")
