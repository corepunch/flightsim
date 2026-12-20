#!/usr/bin/env python3
"""Check that packed diffuse transfers preserve original island orientation and split offsets."""
from itertools import product
from pathlib import Path
import tempfile

from PIL import Image

from enemy_mesh import ATLAS_SIZE, Chart, Island, Layout, bake_atlas

def chart(name, u, v, w, h):
    c = Chart(name, "plate")
    c.faces.append(([], [], [(u,v), (u+w,v), (u+w,v+h), (u,v+h)]))
    c.measure()
    return c

original = chart("original", 2, 3, 5, 4)
whole = chart("whole", 2, 3, 5, 4)
piece = chart("offset split", 4, 4, 2, 2)
image = Image.new("RGB", (ATLAS_SIZE * 2, ATLAS_SIZE * 2))
image.putdata([(x//2, y//2, (x+y)//4)
               for y in range(image.height) for x in range(image.width)])
with tempfile.TemporaryDirectory() as directory:
    path = Path(directory) / "paint.png"
    image.save(path)
    for old_turned, new_turned, part in product((False, True), (False, True), (whole, piece)):
        old = Island(22, 38, old_turned)
        new = Island(54, 65, new_turned)
        source = Layout(14, (old,))
        target = Layout(16, (new,))
        atlas = bake_atlas([part], [0], [original], source, target, path)
        u,v,w,h = part.bounds
        for frac_x,frac_y in ((.21,.26),(.76,.38),(.39,.73)):
            uv = [(u+w*frac_x, v+h*frac_y)]
            (x,y), = new.coordinates(part,uv,16)
            (sx,sy), = old.coordinates(original,uv,14)
            actual = atlas.getpixel((round(x),round(y)))
            expected = (round(sx),round(sy),round((sx+sy)/2))
            assert max(abs(a-b) for a,b in zip(actual,expected)) <= 2, (
                old_turned, new_turned, part.name, actual, expected)
print("8 UV bake cases passed: every turn combination, whole and split islands")
