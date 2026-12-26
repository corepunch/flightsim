"""Compile the authored Signal Breach campaign without external packs."""
import argparse
import json
import math
from pathlib import Path
from PIL import Image
from cold_return_props import bake_props, paint_atlas
from cold_return_radiosity import box_faces, srgb_linear
from cold_return_tactics import CELL

HERE = Path(__file__).resolve().parent
SOURCE = HERE/"campaign_maps.json"
OUT = HERE.parent/"environment/campaign"
LOW, HIGH = "CTVF", "RPM"
FLOOR = ".=:AbDa+E*"
ACCENTS = ((.24,.68,1), (1,.52,.18), (.32,.83,1), (.66,.86,.27), (1,.36,.15),
           (.16,1,.76), (.76,.38,1), (1,.22,.11), (.22,.42,1), (.8,.92,1))


def grid_for(rows):
    w, h = len(rows[0]), len(rows)
    text = "".join(rows)
    if not all(len(row)==w for row in rows) or set(text)-set(FLOOR+LOW+HIGH+" #~"):
        raise ValueError("Malformed campaign grid")
    def cells(token):
        return [[i%w, i//w, 0] for i,c in enumerate(text) if c==token]
    if (text.count("A"), text.count("a"), text.count("E"))!=(1,3,1) or text.count("*")>1:
        raise ValueError("Squad or destination count")
    doors = cells("D")
    if doors:
        x,z,_ = doors[0]
        if (doors!=[[x,z,0],[x+1,z,0]] or not z or x<1 or x+2>=w or
            any(t not in FLOOR for t in rows[z-1][x:x+2]) or
            rows[z][x-1]!="#" or rows[z][x+2]!="#"):
            raise ValueError(f"Door needs two clear crossings and jambs at {x},{z}")
    tiles = "".join("C" if t in LOW else "#" if t in HIGH else t if t in " #~E" else "." for t in text)
    units = [c+[0] for c in cells("A")+cells("a")]+[c+[1] for c in cells("b")]
    return dict(width=w, height=h, levels=1, origin=[-(w-1)*CELL/2,-(h-1)*CELL/2],
                tiles=tiles,edges=[0]*len(text),sightEdges=[0]*len(text),units=units,
                doorEdges=[[x,z-1,x,z] for x,z,_ in doors],corporal=0,
                escortArmor=["Mantis","Bulwark","Relay"],exit=cells("E")[0],
                destinations=cells("*")+cells("E"),requireExtraction=True)


def plans():
    return json.loads(SOURCE.read_text())


# Universal equipment meshes are posed and lit here with the same atlas as the study.
EQUIPMENT = {"C":"console", "T":"toolBench", "F":"freight", "V":"valve",
             "R":"supplyRack", "P":"powerCabinet", "M":"turbine"}


# Choose silhouettes by room function. Every replacement keeps the tile's
# original cover class and uses the same baked, UV-mapped equipment atlas.
FITTINGS = {
    1: {"M": ("filterPair", "dewar"), "P": ("powerCabinet", "filterPair"), "C": ("terminal", "console")},
    2: {"P": ("powerCabinet", "dewar"), "V": ("valve", "winch"), "T": ("terminal", "toolBench")},
    3: {"C": ("fieldKit", "console"), "M": ("cradle", "turbine"), "T": ("toolBench", "fieldKit")},
    4: {"M": ("turbine",), "P": ("filterPair", "dewar"), "C": ("winch", "terminal")},
    6: {"F": ("freight", "tug"), "C": ("tug", "winch"), "P": ("workstation", "powerCabinet")},
    7: {"R": ("filterPair", "supplyRack"), "P": ("turbine", "powerCabinet"), "C": ("terminal",)},
    8: {"F": ("winch", "freight"), "C": ("tug", "console"), "P": ("powerCabinet", "workstation")},
    9: {"R": ("archive",), "P": ("workstation", "archive"), "T": ("terminal", "fieldKit")},
}
LANDMARK_HEIGHT = {"reactor": 2.85, "maglev": 2.17, "cutter": 2.52}


def landmark_cells(mission):
    feature = mission.get("landmark")
    if not feature:
        return set()
    x, z, w, h = (feature[k] for k in ("x", "z", "width", "depth"))
    cells = {(i,j) for i in range(x,x+w) for j in range(z,z+h)}
    rows = mission["rows"]
    if (feature["model"] not in LANDMARK_HEIGHT or min(w,h)<2 or
            any(not (0<=j<len(rows) and 0<=i<len(rows[j])) or rows[j][i]!="#" for i,j in cells)):
        raise ValueError(f"{mission['title']}: landmark requires a solid wall footprint")
    return cells


def geometry(mission):
    theme, rows = mission["theme"], mission["rows"]
    grid = grid_for(rows)
    ox, oz = grid["origin"]
    w, h = grid["width"], grid["height"]
    plan = dict(schema=2, location=mission["title"], briefing=mission["hint"], tactics=grid,
                art=[], spots=[], signs=[], solids=[], props=[])
    hull, trim, deck, pad = (f"{role}/{theme}" for role in ("hull","trim","deck","pad"))
    rib, lamp, warm = "industrial/rib", "lights/strip", "lights/warm"
    def box(role,x,y,z,width,height,depth):
        plan["art"].append([role,"fit",*(round(q,4) for q in
            (x-width/2,y,z-depth/2,x+width/2,y+height,z+depth/2))])
    def at(i,j):
        return rows[j][i] if 0<=i<w and 0<=j<h else " "
    occupied = landmark_cells(mission)
    if occupied:
        feature = mission["landmark"]
        model = feature["model"]
        width, depth = CELL*feature["width"], CELL*feature["depth"]
        x = ox+CELL*(feature["x"]-.5)+width/2
        z = oz+CELL*(feature["z"]-.5)+depth/2
        top = LANDMARK_HEIGHT[model]
        box(rib,x,-.22,z,width,.29,depth)
        plan["props"].append(dict(model=model, solid=len(plan["solids"]), base=.07, top=top, turns=0))
        plan["solids"].append([x-width/2,0,z-depth/2,x+width/2,top,z+depth/2])
    counts = {}
    for j,row in enumerate(rows):
        for i,c in enumerate(row):
            if (i,j) in occupied:
                continue
            x,z = ox+CELL*i,oz+CELL*j
            if c in " ~":
                continue
            if c=="#":
                # Keep the southern silhouette low so the last playable row is readable.
                cap = .68 if at(i,j+1)==" " and j>h/2 else 1.94
                box(hull,x,-.16,z,1.496,cap+.16,1.496)
                box(rib,x,cap,z,1.5,.1,1.5)
                horizontal = at(i-1,j)=="#" or at(i+1,j)=="#"
                box(trim,x,cap+.1,z,1.47 if horizontal else .23,.035,.23 if horizontal else 1.47)
                if (i+2*j)%3==0:
                    box(warm if (i+j)%2 else lamp,x,cap+.135,z,
                        .74 if horizontal else .1,.024,.1 if horizontal else .74)
                continue
            surface = {"=":"industrial/grate", ":":pad, "+":pad, "D":"industrial/hazard",
                       "*":"industrial/hazard","E":"industrial/grate"}.get(c,deck)
            box(surface,x,-.21,z,CELL,.21,CELL)
            for dx,dz in ((1,0),(-1,0),(0,1),(0,-1)):
                other = at(i+dx,j+dz)
                if other not in " ~":
                    continue
                edge = "industrial/hazard" if other=="~" else trim
                box(edge,x+dx*.674,-.26,z+dz*.674,.15 if dx else CELL,
                    .34,CELL if dx else .15)
                if other=="~" and (i+j)%2:
                    box(warm,x+dx*.68,.08,z+dz*.68,.06 if dx else .52,.025,.52 if dx else .06)
            if c in "E*":
                for side in (-1,1):
                    box(lamp if c=="E" else warm,x+.57*side,.006,z,.09,.028,1.25)
            if c=="+" and at(i-1,j)!="+":
                box(trim,x-.66,.002,z,.13,.012,1.49)
            if c in EQUIPMENT:
                high = c in HIGH
                height = (1.72 if c=="M" else 1.92) if high else .84
                box(rib,x,0,z,1.41,.11,1.41)
                model=EQUIPMENT[c]
                if c=="M":
                    model=("turbine","dewar","winch","cradle","dewar")[theme%5]
                if c=="C" and theme%3==2:
                    model="tug"
                choices=FITTINGS.get(theme,{}).get(c)
                if choices:
                    count=counts.get(c,0)
                    model=choices[count%len(choices)]
                    counts[c]=count+1
                plan["props"].append(dict(model=model,solid=len(plan["solids"]),base=.11,
                                          top=height,turns=1 if at(i,j+1) in HIGH+"#" else 0))
                plan["solids"].append([x-.72,0,z-.72,x+.72,height,z+.72])
    if grid["doorEdges"]:
        i,j,_,_=grid["doorEdges"][0]
        x,z = ox+CELL*(i+.5), oz+CELL*(j+.5)
        plan["door"]=dict(minX=x-CELL,maxX=x+CELL,z=z,closed=True,material="pressure/leaf")
        for side in (-1,1):
            box(trim,x+side*1.63,0,z,.26,2.7,.805)
            box("lights/jamb",x+side*1.63,1.98,z+.409,.15,.46,.026)
        box(rib,x,2.64,z,3.55,.29,.58)
        box(lamp,x,2.75,z+.3,1.2,.09,.038)
    return plan


def light_field(mission,grid):
    """Cool and warm pools, contact darkening around cover and directional fill."""
    accent=ACCENTS[mission["theme"]]
    w,h=grid["width"],grid["height"]
    ox,oz=grid["origin"]
    blockers={}
    for j,row in enumerate(mission["rows"]):
        for i,c in enumerate(row):
            if c in HIGH+LOW+"#":
                blockers[i,j]=(ox+CELL*i,oz+CELL*j,.96 if c in LOW else 2.15)
    def light(point,normal):
        x,y,z=point
        u,v=(x-ox)/CELL,(z-oz)/CELL
        a=.5+.5*math.cos(u*.78+.35*v)
        b=(.5+.5*math.cos(v*1.24-.25*u))**2
        q=.55+.47*b+.22*a
        if y<.15 and normal[1]>.8:
            i,j=round(u),round(v)
            for col in range(i-1,i+2):
                for row in range(j-1,j+2):
                    obstacle=blockers.get((col,row))
                    if not obstacle:
                        continue
                    cx,cz,height=obstacle
                    d=max(abs(x-cx),abs(z-cz))-.64
                    q*=1-min(.68,max(0,.68-d*1.24))*(.8 if height<1 else 1.)
        key=.8+.24*normal[1]+.17*normal[2]-.1*normal[0]
        return tuple(key*q*(.72+accent[k]*(.32+.58*a)+(.6,.24,.14)[k]*(1-a)*b) for k in range(3))
    return light


def bake(mission,plan,path):
    # The render path expects one UV chart per box face. Sample tops finely enough
    # to retain small shadows and share constant samples on the other faces.
    light=light_field(mission,plan["tactics"])
    atlas=Image.new("RGB",(512,512))
    samples=atlas.load()
    charts=[]
    constants={}
    size=12
    def rgb(p,n):
        return tuple(min(255,round(value*255/2.5)) for value in light(p,n))
    for index,row in enumerate(plan["art"]):
        faces=box_faces(row)
        charts.append([])
        for k,f in enumerate(faces):
            if k!=2:
                color=rgb(f.centre,f.normal)
                if color not in constants:
                    n=len(constants)
                    x,y=n%512,511-n//512
                    samples[x,y]=color
                    constants[color]=[(x+.5)/512,(y+.5)/512]*2
                uv=constants[color]
            else:
                x,y=index%42*size,index//42*size
                if y+size>480:
                    raise ValueError("Mission exceeds lightmap capacity")
                for v in range(size):
                    for u in range(size):
                        samples[x+u,y+v]=rgb(f.point(u/(size-1),v/(size-1)),f.normal)
                uv=[(x+.5)/512,(y+.5)/512,(x+size-.5)/512,(y+size-.5)/512]
            charts[-1].append(uv)
    atlas.save(path)
    plan["radiosity"]=dict(version=1,range=2.5,charts=charts)
    bake_props(plan,light,srgb_linear)
    del plan["solids"],plan["props"]


def build(directory):
    from campaign_materials import build_materials
    directory.mkdir(parents=True,exist_ok=True)
    colors=build_materials(directory)
    colors["industrial/prop-detail"]="equipment.png"
    paint_atlas(directory/"equipment.png")
    def write(name,data):
        (directory/name).write_text(json.dumps(data,separators=(",",":"))+"\n")
    write("finishes.json",colors)
    titles=[]
    for i,mission in enumerate(plans(),1):
        plan=geometry(mission)
        bake(mission,plan,directory/f"{i:02}-light.png")
        write(f"{i:02}.json",plan)
        titles.append(plan["location"])
    write("missions.json",titles)


if __name__=="__main__":
    cli=argparse.ArgumentParser(description=__doc__)
    cli.add_argument("--out",type=Path,default=OUT)
    build(cli.parse_args().out)
