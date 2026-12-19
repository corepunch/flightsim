"""Expand Cold Return's metre-scale plan for the simulator, with no bake or render."""
import json
import math
from pathlib import Path

PLAN = Path(__file__).with_name("cold-return.json")


def expand(plan):
    """Emit the geometry, collision and lighting for the same authored world."""
    mats = plan["materials"]
    art, solid, spots, signs = [], [], [], []
    def box(role, rect, low, high, collide=False, fit=False):
        x,z,X,Z = rect
        if not (x < X and z < Z and low < high):
            raise ValueError(f"degenerate {role} box")
        art.append([mats[role], "fit" if fit else "box", x,low,z,X,high,Z])
        if collide: solid.append([x,low,z,X,high,Z])

    def pipe(role, start, end, r):
        art.append([mats[role], "pipe", *start, *end, r])

    def screen(x,y,z,w,h,side,cell):
        art.append(["industrial/service-panels","screen",x,y,z,w,h,side,cell])

    def drum(role, x, z, low, high, r):
        art.append([mats[role], "drum", x,low,z,high,r])

    L,F,R,N = plan["bounds"]
    wells = plan["grates"]
    cuts = sorted({F,N,*(v for a in wells for v in (a[1],a[3]))})
    for j,(z,Z) in enumerate(zip(cuts,cuts[1:])):
        x = L
        for a,b,A,B in sorted(wells):
            if b <= z and Z <= B:
                if x < a: box("floor",(x,z,a,Z),-.28,0)
                x = A
        if x < R: box("floor",(x,z,R,Z),-.28,0)
        if j%2==0:
            box("trim",(L,z,L+.28,Z),0,.035)
            box("trim",(R-.28,z,R,Z),0,.035)
    for x,z,X,Z in wells:
        box("well",(x,z,X,Z),-.71,-.63)
        for a in (x,X-.12): box("trim",(a,z,a+.12,Z),-.61,-.006)
        n = math.ceil((Z-z)/.26)
        for i in range(n):
            t=z+(Z-z)*(i+.5)/n
            box("grate",(x+.12,t-.037,X-.12,t+.037),-.08,-.006)
        for a in (x-.13,X): box("warning",(a,z,a+.13,Z),0,.01)
    # Debris uses a continuous reference deck. The bar geometry is intentionally
    # low relief and the grates support actors at the surrounding floor height.
    solid.append([L,-.30,F,R,0,N])
    for a,A,h in ((L-.45,L,2.4),(R,R+.45,1.05)):
        box("bulkhead",(a,F,A,N),-.28,h,True)
        x=(a+A)/2
        for y,r in ((h+.09,.12),(h+.38,.095)):
            pipe("trim",(x,y,F),(x,y,N),r)
            for z in range(math.ceil(F+2),math.floor(N),4):
                pipe("grate",(x,y,z),(x,y,z+.13),r+.028)
        for z in range(math.ceil(F+2),math.floor(N)-2,5):
            box("rib",(a-.06,z,A+.06,z+.29),.23,h+.25)
    # Insets on the camera-visible port wall. A real rim sits in front of the
    # filtered alpha-cutout sheet, with a different wall face behind its holes.
    for i,z in enumerate((5.5,-5.5,-14.5,-29,-39,-53.3,-67.5)):
        for y in (.31,1.56):
            box("trim",(L,z-1.11,L+.19,z+1.11),y,y+.10)
        for t in (z-1.11,z+1.01):
            box("trim",(L,t,L+.19,t+.10),.41,1.56)
        box("rib",(L-.015,z-1.01,L+.023,z+1.01),.41,1.56)
        screen(L+.135,.98,z,2.02,1.15,1,i%4)
        box("warmLamp" if i%2 else "coolLamp",(L+.027,z-.64,L+.045,z+.64),.59,.66,fit=True)
    box("rib",(L,F-.45,R,F),-.30,2.1,True)
    box("trim",(L,N,R,N+.45),-.30,.52,True)
    for i,sector in enumerate(plan["sectors"]):
        a,b,z=sector["gate"]
        for x,X in ((L,a),(b,R)):
            box("bulkhead",(x,z-.36,X,z+.36),0,1.22,True)
            box("trim",(x,z-.365,X,z+.365),1.22,1.34)
        box("warning",(a,z-.29,b,z+.29),0,.013)
        for x in (a-.38,b):
            box("orange",(x,z-.44,x+.38,z+.44),.35,3.06)
            box("coolLamp",(x+.07,z+.43,x+.30,z+.465),.88,1.47,fit=True)
        box("rib",(a-.40,z-.27,b+.40,z+.24),3.02,3.26)
        signs.append([sector["sign"], (a+b)/2, 3.13,z+.277,*sector["signSize"]])

    for block in plan["blocks"]:
        a,z,b,Z=block["rect"]
        h=block["height"]
        if block.get("reactor"):
            x,t=(a+b)/2,(z+Z)/2
            r=min(b-a,Z-z)/2
            box("warning",(a,z,b,Z),0,.12)
            box("bulkhead",(a,z,b,Z),.12,.52)
            # A broad service base supports the compressed-ring reactor vessel.
            drum("heatShield",x,t,.52,h,r*.84)
            for y in (.63,1.32,2.13,h-.16):
                drum("trim",x,t,y,y+.12,r*.94)
            drum("coolLamp",x,t,h,h+.13,r*.62)
            for k in (-1,1):
                pipe("trim",(x+k*r*.88,1.03,t+.6),(x+k*r*.88,2.7,t+.60),.145)
                pipe("orange",(x+k*r*.88,1.03,t+.6),(x+k*r*.88,1.03,t+1.82),.14)
                box("coolLamp",
                    (x+.60*k-.22,t+r*.82,x+.60*k+.22,t+r*.88),1.61,1.90,fit=True)
            screen(x,.30,Z+.018,2.35,.32,0,1)
            solid.append([a,0,z,b,h,Z])
        else:
            box("bulkhead",(a,z,b,Z),0,h-.10,True)
            box("trim",(a,z,b,Z),h-.10,h)
            for f in (.23,.50,.77):
                t=z+(Z-z)*f
                box("heatShield",(a+.14,t-.081,b-.14,t+.081),h,h+.06)
            screen((a+b)/2,h*.46,Z+.016,min(b-a-.3,2.2),h*.61,0,2)
            # Visually readable ribbed casing, no geometry in the movement lane.
            for x in (a+.24,b-.24):
                pipe("conduit",(x,h+.07,z+.12),(x,h+.07,Z-.12),.065)

    for f in plan["fixtures"]:
        x,z=f["at"]; tx,tz=f["aim"]; h=f["height"]
        warm=f["warm"]; role="warmLamp" if warm else "coolLamp"
        box("trim",(x-.36,z-.36,x+.36,z+.36),h-.116,h-.04)
        box(role,(x-.26,z-.18,x+.26,z+.18),h-.04,h+.015,fit=True)
        spots.append([x,h+.14,z,tx,.03,tz,0xffa564 if warm else 0x7dc7ff,
                      760 if warm else 930,7.8])
    # Extraction steps and a cyan receiving pad are distinct from the gate threshold.
    x,z=plan["extraction"]
    box("tread",(x-1.6,z-.77,x+1.6,z+.77),0,.028)
    for a in (x-1.63,x+1.47):
        box("coolLamp",(a,z-.67,a+.16,z+.67),.028,.06,fit=True)
    return {"schema":1,"location":plan["location"],"briefing":plan["briefing"],
            "sectorNames":[s["name"].upper() for s in plan["sectors"]],
            "art":art,"solids":solid,"spots":spots,"signs":signs}


def load():
    return expand(json.loads(PLAN.read_text()))
