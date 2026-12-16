#!/usr/bin/env python3
"""Cook Harbor vehicle bodies and their distant meshes in metres."""
import argparse
from concurrent.futures import ProcessPoolExecutor
import json
from pathlib import Path
from panel_car_ao import bake as bake_ao
from panel_car_lamps import FACES, cook_fronts

from panel_car.layout import BodyStyle, resolve
from panel_car.mesh import Mesh, weld_shell
from panel_car.shell import shell
from panel_car.interior import engine_bay, van_footwell, interior
from panel_car.trim import exterior_trim


def render_mesh(lod,style=BodyStyle()):
    return tessellate(resolve(style),lod)


def tessellate(layout,lod):
    style=layout.style
    m=Mesh(style,lod)
    shell(m,layout,lod)
    for part in m.parts.values():
        part["shellIndexCount"]=len(part["indices"])
    if style.body=="van":
        van_footwell(m)
    else:
        engine_bay(m)
    interior(m,lod)
    base={mat:len(p["indices"]) for mat,p in m.parts.items()}
    exterior_trim(m,lod)
    for mat,p in m.parts.items():
        extra=len(p["indices"])-base.get(mat,0)
        if extra:
            p["trimIndexCount"]=extra
    weld_shell(m)
    return list(m.parts.values())


def cook(out,style=BodyStyle(),name="harbor-panel-sedan",*,parallel=True):
    layout=resolve(style)
    near,far=tessellate(layout,False),tessellate(layout,True)
    centers,width=layout.wheels
    # Batch mode parallelizes cars instead of nesting pools for their LODs.
    if parallel:
        with ProcessPoolExecutor(max_workers=1) as pool:
            result=pool.submit(bake_ao,near,centers,style.tire_radius,width)
            bake_ao(far,centers,style.tire_radius,width)
            near=result.result()
    else:
        for parts in (near,far):
            bake_ao(parts,centers,style.tire_radius,width)

    asset=dict(version=3,hinges=layout.hinges,sideGraphic=layout.graphic,atlas="harbor-panel-sedan.jpg",solidPanelFinish=True,reflectionMap="harbor-car-reflection.jpg",
               wheelCenters=centers,wheelRadius=style.tire_radius,wheelWidth=width,
               parts=near,farParts=far)
    if style.front!="standard":
        asset["frontStrip"]=FACES.index(style.front)
    out.mkdir(parents=True,exist_ok=True)
    (out/(name+".json")).write_text(json.dumps(asset,separators=(",",":"))+"\n")
    print(name,*(sum(len(p["indices"]) for p in level)//3 for level in (near,far)),flush=True)


def lineup():
    path=Path(__file__).parent/"VehicleSource/Lineup.json"
    for entry in json.loads(path.read_text()):
        try:
            yield entry["id"],BodyStyle(**entry["profile"])
        except (ValueError,TypeError) as error:
            raise ValueError(f"{path.name} / {entry['id']}: {error}") from error


def cook_lineup(out):
    variants=list(lineup())
    out.mkdir(parents=True,exist_ok=True)
    cook_fronts(out/"harbor-fronts.jpg")
    with ProcessPoolExecutor(max_workers=3) as pool:
        jobs=[pool.submit(cook,out,style,name,parallel=False) for name,style in variants]
        for job in jobs:
            job.result()


if __name__ == "__main__":
    p=argparse.ArgumentParser(description=__doc__)
    p.add_argument("output",type=Path)
    mode=p.add_mutually_exclusive_group()
    mode.add_argument("--profile",type=Path,help="JSON overrides for BodyStyle, in metres")
    mode.add_argument("--lineup",action="store_true",help="Cook the ten example bodies")
    args=p.parse_args()
    if args.lineup:
        cook_lineup(args.output)
    elif args.profile:
        style=BodyStyle(**json.loads(args.profile.read_text()))
        cook(args.output,style,args.profile.stem)
        if style.front!="standard":
            cook_fronts(args.output/"harbor-fronts.jpg")
    else:
        cook(args.output)
