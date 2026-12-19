"""Expand Cold Return's metre-scale plan for the simulator, with no bake or render."""
import json
import math
from pathlib import Path

PLAN = Path(__file__).with_name("cold-return.json")


def expand(plan):
    """Emit the geometry, collision and lighting for the same authored world."""
    mats = plan["materials"]
    art, solid, spots, signs, shadow_spots = [], [], [], [], []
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

    def slope(role, x, y, z, w, h, depth, angle):
        art.append([mats[role], "slope", x,y,z,w,h,depth,angle])

    def yaw_fit(role, x, y, z, w, h, depth, angle):
        art.append([mats[role], "yawFit", x,y,z,w,h,depth,angle])

    def aimed(x, y, z, tx, tz, warm, intensity, distance, shadows=False):
        if shadows: shadow_spots.append(len(spots))
        spots.append([x,y,z,tx,.03,tz,0xffa564 if warm else 0x7dc7ff,intensity,distance])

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
        at=sector.get("signAt",[(a+b)/2,3.13,z+.277])
        w,h=sector["signSize"]
        if "signAt" in sector:
            x,y,t=at
            box("rib",(x-w*.54,t-.24,x+w*.54,t-.018),y-h*.6,y+h*.6)
            for u in (-w*.45,w*.45):
                box("trim",(x+u-.09,t-.22,x+u+.09,t-.12),1.48,y)
        signs.append([sector["sign"],*at,w,h])

    for passage in plan["passages"]:
        a,b=passage["opening"]
        far,near=passage["interval"]
        warm=passage["warm"]
        lamp="warmLamp" if warm else "coolLamp"
        # Rails and toe lights mark direction. Partial shoulders are cut away
        # on the camera side so actors remain visible under successive frames.
        for x in (a+.28,b-.30):
            box("warning",(x-.09,far,x+.09,near),0,.017)
            for t in range(math.ceil(far), math.floor(near)):
                box(lamp,(x-.045,t-.20,x+.045,t+.20),.018,.043,fit=True)
        for i,z in enumerate(passage["ribs"]):
            full=i==0
            box("rib",(a-.20,z-.20,a+.20,z+.20),0,2.29)
            box("bulkhead",(b-.20,z-.20,b+.20,z+.20),0,1.52 if not full else 2.29)
            slope("trim",a+.38,2.55,z,.97,.31,.40,.73)
            if full: slope("trim",b-.38,2.55,z,.97,.31,.40,-.73)
            box("bulkhead",(a+.63,z-.20,(b-.63) if full else a+1.30,z+.20),2.77,3.06)
            # Structural legs match the low sweep. Shoulders and braces do not block underneath.
            for x in (a,b): solid.append([x-.20,0,z-.20,x+.20,1.52,z+.20])
            if i%2==0:
                box(lamp,(a+.67,z-.171,a+1.22,z+.171),2.69,2.77,fit=True)
                aimed(a+.98,2.63,z,b-.64,max(far-.1,z-2.0),warm,1070 if warm else 890,6.4,shadows=warm and i==0)
            else:
                # The opposite wash is lower and grounded on the short camera-side pillar.
                slope("trim",b-.19,1.52,z,.57,.17,.33,-.60)
                box(lamp,(b-.48,z-.145,b-.22,z+.145),1.37,1.47,fit=True)
                aimed(b-.39,1.32,z,a+1.0,max(far-.1,z-2.0),warm,980 if warm else 790,5.7)
        for x,y,r in ((a+.07,1.91,.123),(a+.32,2.76,.112),(a+.67,2.88,.085)):
            pipe("trim",(x,y,far),(x,y,near),r)
            for z in passage["ribs"]:
                pipe("grate",(x,y,z-.1),(x,y,z+.1),r+.028)
        if warm:
            # Overhead service trays give this fork a ceiling edge, but the
            # unobstructed center remains wider than a Titan's diameter.
            cuts=[far,*passage["ribs"],near]
            wings=((a,a+1.16,2.88),(b-.86,b,2.66))
            for left,right,h in wings:
                for z,Z in zip(cuts,cuts[1:]):
                    if Z-z<.85: continue
                    box("bulkhead",(left,z+.13,right,Z-.13),h,h+.19)
                    for x in (left,right-.10):
                        box("trim",(x,z+.08,x+.10,Z-.08),h-.10,h+.20)
                    mid=(left+right)/2
                    box("warmLamp",(mid-.079,z+.23,mid+.079,Z-.23),h-.07,h+.01,fit=True)
                    box("conduit",(mid-.17,z+.20,mid-.08,Z-.20),h-.14,h+.02)
                    box("conduit",(mid+.08,z+.20,mid+.17,Z-.20),h-.14,h+.02)
                outer=left if h>2.8 else right
                tilt=.82 if h>2.8 else -.82
                for z in passage["ribs"]:
                    x=outer+(.24 if tilt>0 else -.24)
                    slope("trim",x,h-.31,z,.82,.22,.33,tilt)
                # Tie the short camera-side leg to its overhead edge without
                # loading the middle of the player/camera sightline.
                if tilt<0:
                    for z in passage["ribs"][1:]:
                        box("bulkhead",(b-.19,z-.117,b+.03,z+.117),1.52,h-.36)
            for z in (far+.3,near-.35):
                pipe("orange",(a+.54,1.38,z),(a+.54,2.1,z+.02),.135)
                pipe("orange",(a+.54,2.1,z+.02),(a+.54,2.44,z+.34),.135)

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
            # Color reads from above and from the approach: two broad cyan
            # torus-like collars, a radial crown, and tall segmented side windows.
            for y in (h*.51,h*.80):
                drum("trim",x,t,y-.055,y+.008,r*.967)
                drum("trim",x,t,y+.248,y+.285,r*.967)
                for k in range(12):
                    angle=math.tau*k/12
                    rad=r*.90
                    yaw_fit("reactorSlot",x+math.sin(angle)*rad,y+.13,t+math.cos(angle)*rad,
                            .54,.25,.34,angle)
            drum("trim",x,t,h-.18,h+.05,r*.87)
            drum("reactorSlot",x,t,h+.045,h+.15,r*.56)
            for k in range(8):
                angle=math.tau*k/8
                for lo,hi in ((h*.59,h*.76),(h*.89,h*.98)):
                    rad=r*.83
                    yaw_fit("reactorSlot",x+math.sin(angle)*rad,(lo+hi)/2,t+math.cos(angle)*rad,
                            .38,hi-lo,.27,angle)
                rad=r*.696
                yaw_fit("reactorSlot",x+math.sin(angle)*rad,h+.079,t+math.cos(angle)*rad,
                        .50,.09,.38,angle)
            tube_r=.105
            for k in (-1,1):
                u=x+k*r*.73
                pipe("trim",(u,.53,Z+.02),(u,1.30,Z-.3),tube_r)
                pipe("trim",(u,1.30,Z-.3),(u,h-.25,Z-.65),tube_r)
                ring=r*.88
                box("coolLamp",(u-.15,t+ring-.02,u+.15,t+ring+.065),h-.71,h-.34,fit=True)
            aimed(x-1.6,2.40,Z+.40,x-3.85,Z+3.8,False,1280,8.2,shadows=True)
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
        aimed(x,h+.14,z,tx,tz,warm,f.get("intensity",760 if warm else 930),f.get("range",7.8))
    # Extraction steps and a cyan receiving pad are distinct from the gate threshold.
    x,z=plan["extraction"]
    box("tread",(x-1.6,z-.77,x+1.6,z+.77),0,.028)
    # Backlit shutter and light wells are visible from the final advance; no
    # obstruction is added between the player, threshold and extraction pad.
    box("rib",(x-2.78,F+.01,x+2.78,F+.26),.11,2.64)
    box("trim",(x-1.52,F+.25,x+1.52,F+.38),.15,2.22)
    for k in (-1,1):
        a=x+1.66*k
        box("coolLamp",(a-.10,F+.29,a+.10,F+.40),.26,2.42,fit=True)
        box("orange",(a+k*.30-.14,F+.17,a+k*.30+.14,F+.45),.10,2.62)
    for a in (x-1.63,x+1.47):
        box("coolLamp",(a,z-.67,a+.16,z+.67),.028,.06,fit=True)
    return {"schema":1,"location":plan["location"],"briefing":plan["briefing"],
            "sectorNames":[s["name"].upper() for s in plan["sectors"]],
            "art":art,"solids":solid,"spots":spots,"shadowSpots":shadow_spots,"signs":signs}


def load():
    return expand(json.loads(PLAN.read_text()))
