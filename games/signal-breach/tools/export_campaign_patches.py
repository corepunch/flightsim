"""Write the playable campaign's curved equipment surfaces as Radiant study maps."""
from base64 import b64decode
import json
from pathlib import Path
import shutil
import sys

from build_campaign import OUT
from cold_return_props import VERTEX

ROOT = Path(__file__).resolve().parents[3]
sys.path.insert(0, str(ROOT / "tools/bsp"))
from compile_q3_world import box_faces, write_map

OUTPUT = ROOT / "build/SignalBreach/Curves"
EQUIPMENT = "industrial/prop-detail"
BASE = "industrial/rib"


def patches(deck):
    # Rotate Y-up into Q3 Z-up, retaining the native winding and packed UVs.
    for mesh in deck["propMeshes"]:
        controls = b64decode(mesh.get("patchDef2", ""), validate=True)
        points = [(p[0], -p[2], p[1], *p[6:8]) for p in VERTEX.iter_unpack(controls)]
        if len(points)%9:
            raise ValueError("Incomplete quadratic span")
        for i in range(0,len(points),9):
            yield dict(material=EQUIPMENT, points=[points[j:j+3] for j in (i,i+3,i+6)])


def export():
    finishes = json.loads((OUT/"finishes.json").read_text())
    for name in (EQUIPMENT,BASE):
        target = OUTPUT/"textures"/(name+".png")
        target.parent.mkdir(parents=True,exist_ok=True)
        shutil.copyfile(OUT/finishes[name], target)
    for path in sorted(OUT.glob("[0-9][0-9].json")):
        spans = list(patches(json.loads(path.read_text())))
        if not spans:
            continue
        xs,ys = zip(*[(p[0],p[1]) for span in spans for row in span["points"] for p in row])
        lo,hi = (min(xs)-4,min(ys)-4,-.25),(max(xs)+4,max(ys)+4,0)
        faces = [[(*v,*uv) for v,uv in zip(face,((0,0),(1,0),(0,1)))] for face in box_faces(lo,hi)]
        world = dict(solids=[dict(material=BASE,faces=faces)], patches=spans,
                     start=[lo[0]+1, (lo[1]+hi[1])/2, 1], lights=[])
        write_map(world, OUTPUT/"maps"/(path.stem+".map"))
        print(f"{path.stem} — {len(spans)} patchDef2")


if __name__ == "__main__":
    export()
