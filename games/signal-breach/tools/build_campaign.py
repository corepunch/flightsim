"""Compile the authored Signal Breach campaign without external packs."""
import argparse
import json
from pathlib import Path
from PIL import Image
from cold_return_props import bake_props
from campaign_wear import EquipmentAtlas
from campaign_shell import bake_shell, interior_cells, perimeter
from campaign_lighting import fixtures, light_field, RANGE
from cold_return_radiosity import box_faces, srgb_linear
from cold_return_tactics import CELL

HERE = Path(__file__).resolve().parent
SOURCE = HERE/"campaign_maps.json"
OUT = HERE.parent/"environment/campaign"
LOW, HIGH = "CTVF", "RPM"
FLOOR = ".=:AbDa+E*"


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
                art=[], spots=list(fixtures(mission,grid)), signs=[], solids=[], props=[])
    hull, trim, deck, pad = (f"{role}/{theme}" for role in ("hull","trim","deck","pad"))
    rib, lamp, warm = "industrial/rib", "lights/strip", "lights/warm"
    def box(role,x,y,z,width,height,depth):
        plan["art"].append([role,"fit",*(round(q,4) for q in
            (x-width/2,y,z-depth/2,x+width/2,y+height,z+depth/2))])
    def at(i,j):
        return rows[j][i] if 0<=i<w and 0<=j<h else " "
    shell,_ = perimeter(rows)
    occupied = landmark_cells(mission)
    interior = interior_cells(mission)
    if interior & (shell | occupied):
        raise ValueError("Interior overlaps hull or landmark")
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
            if (i,j) in occupied or (i,j) in shell:
                continue
            x,z = ox+CELL*i,oz+CELL*j
            if c in " ~":
                continue
            if (i,j) in interior:
                # The curved surface replaces a whole obstacle, including its
                # prop slot. Continue the floor underneath its irregular base.
                box(deck,x,-.21,z,CELL,.21,CELL)
                if mission["interior"]["kind"]=="arch":
                    along_x = mission["interior"]["turns"]%2==0
                    dx,dz = (1.12,1.44) if along_x else (1.44,1.12)
                    u = x+.19*(i-mission["interior"]["x"])
                    v = z+.19*(j-mission["interior"]["z"])
                    box(hull,u,0,v,dx,1.72,dz)
                    box(rib,u,1.72,v,dx,.1,dz)
                continue
            if c=="#":
                cap = 1.94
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
            if surface==deck:
                # The deck is a continuous strip of plates across a row. Its
                # UV pitch is independent of targeting and lightmap tile size.
                pitch=(2.65,2.1,3.05)[j%3]
                plan["art"].append([deck,"deckTrim",x-CELL/2,-.21,z-CELL/2,
                                    x+CELL/2,0,z+CELL/2,0,pitch,z-CELL/2,CELL])
            else:
                box(surface,x,-.21,z,CELL,.21,CELL)
            for dx,dz in ((1,0),(-1,0),(0,1),(0,-1)):
                other = at(i+dx,j+dz)
                if other!="~":
                    continue
                box("industrial/hazard",x+dx*.674,-.26,z+dz*.674,.15 if dx else CELL,
                    .34,CELL if dx else .15)
                if (i+j)%2:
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
            box("lights/jamb",x+side*1.63,1.98,z+.409,.15,.46,.026)
    return plan


def bake(mission,plan,path,equipment):
    # The render path expects one UV chart per box face. Sample tops finely enough
    # to retain small shadows and share constant samples on the other faces.
    light=light_field(mission,plan)
    bake_shell(mission,plan,light)
    atlas=Image.new("RGB",(512,512))
    samples=atlas.load()
    charts=[]
    constants={}
    size=12
    def rgb(p,n):
        return tuple(min(255,round(value*255/RANGE)) for value in light(p,n))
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
    plan["radiosity"]=dict(version=1,range=RANGE,charts=charts)
    bake_props(plan,light,srgb_linear,equipment)
    del plan["solids"],plan["props"]


def build(directory):
    from campaign_materials import build_materials
    directory.mkdir(parents=True,exist_ok=True)
    colors=build_materials(directory)
    colors["industrial/prop-detail"]="equipment.png"
    decks=[(mission,geometry(mission)) for mission in plans()]
    names={prop["model"] for _,plan in decks for prop in plan["props"]}
    equipment=EquipmentAtlas(names,directory/"equipment.png")
    def write(name,data):
        (directory/name).write_text(json.dumps(data,separators=(",",":"))+"\n")
    write("finishes.json",colors)
    titles=[]
    for i,(mission,plan) in enumerate(decks,1):
        bake(mission,plan,directory/f"{i:02}-light.png",equipment)
        write(f"{i:02}.json",plan)
        titles.append(plan["location"])
    write("missions.json",titles)


if __name__=="__main__":
    cli=argparse.ArgumentParser(description=__doc__)
    cli.add_argument("--out",type=Path,default=OUT)
    build(cli.parse_args().out)
