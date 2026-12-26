"""Expand Cold Return's metre-scale plan for the simulator, with no bake or render."""
import json
import math
from pathlib import Path
from cold_return_fold import folded
from cold_return_machines import COMPRESSOR_CAP, build_machine
from cold_return_floor import hall_features,intersection,pressure_features,tile_rect,zone_rim
from cold_return_pressure import build_pressure_wall

PLAN = Path(__file__).with_name("cold-return.json")


def floor_key(role):
    return "andromeda-trim/"+role.removesuffix("Trim")


def expand(plan):
    """Emit the geometry, collision and lighting for the same authored world."""
    mats = plan["materials"]
    art, solid, spots, signs, shadow_spots, nav_boxes, emitters, live_only = [], [], [], [], [], [], [], []
    props=[]
    def collision(bounds, corners=True):
        if corners: nav_boxes.append(len(solid))
        solid.append(bounds)

    def box(role, rect, low, high, collide=False, fit=False, corners=True):
        x,z,X,Z = rect
        if not (x < X and z < Z and low < high):
            raise ValueError(f"degenerate {role} box")
        art.append([mats[role], "fit" if fit else "box", x,low,z,X,high,Z])
        if collide: collision([x,low,z,X,high,Z],corners)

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

    # Every deck band owns its floor and side walls. A horizontal return is
    # built where only one of two adjoining bands continues at an elbow.
    deck = plan["deck"]
    if not deck or any(not (L<R and F<N) for L,F,R,N in deck) or any(
        before[1]!=after[3] or min(before[2],after[2])-max(before[0],after[0])<2.75
        for before,after in zip(deck,deck[1:])
    ):
        raise ValueError("Deck bands must meet in travel order and leave an open elbow")
    bridge=plan["bridge"]["bounds"]
    bl,bf,br,bn=bridge
    floor_deck=[]
    for L,F,R,N in deck:
        if F<bf<bn<N:
            floor_deck.extend(([L,F,R,bf],bridge,[L,bn,R,N]))
        else: floor_deck.append([L,F,R,N])
    wells = [*plan["grates"],[-.25,bf+.32,.37,bn-.32]]
    if any(not (L<bl<br<R) for L,F,R,N in deck if F<bf<bn<N):
        raise ValueError("Bridge must leave space for the recessed side channels")

    def band(z):
        return next(r for r in deck if r[1]<=z<=r[3])

    def gate_opening(sector):
        a,b,z=sector["gate"]
        if "door" in sector:
            a,b=sector["door"]["span"]
        return a,b,z

    pressure=next((s for s in plan["sectors"] if "door" in s),None)
    pressure_bands={tuple(r) for r in deck[:3]} if pressure else set()

    # Assign skins before folding. Subdivide only the visible coplanar
    # floor faces; the gameplay reference slabs keep their original bounds.
    skins=[(bridge,"bridgeFloor",None)]
    for passage in plan["passages"]:
        if "floor" in passage:
            a,b=passage["opening"]
            f,n=passage["interval"]
            skins.append(([a,f,b,n],passage["floor"],None))
    for zone in plan["floorZones"]:
        rect=zone["rect"]
        if (min(rect[2]-rect[0],rect[3]-rect[1])<.75
            or not any(L<=rect[0]<rect[2]<=R and F<=rect[1]<rect[3]<=N for L,F,R,N in floor_deck)
            or any(intersection(rect,r) for r,_,_ in skins)
            or any(intersection(rect,r) for r in wells)):
            raise ValueError(f"Floor zone must fit clear of other surfaces: {zone['name']}")
        skins.append((rect,zone["material"],zone_rim(rect)))

    def trim(role,rect,low,high,profile):
        x,z,X,Z=rect
        art.append([floor_key(role),"deckTrim",x,low,z,X,high,Z,*profile])

    def tile_floor(x,z,X,Z,features):
        cuts={z,Z,*(f for f,_ in plan["floorBands"] if z<f<Z)}
        for (_,f,_,n),_,_ in skins:
            cuts.update(t for t in (f,n) if z<t<Z)
        cuts=sorted(cuts)
        for f,n in zip(cuts,cuts[1:]):
            middle=(f+n)*.5
            name=next(role for low,role in plan["floorBands"] if middle>=low)
            across=sorted({x,X,*(u for (a,b,A,B),_,_ in skins if b<=middle<=B for u in (a,A) if x<u<X)})
            for a,b in zip(across,across[1:]):
                centre=(a+b)*.5
                role,rim=next(((role,rim) for (p,q,P,Q),role,rim in skins
                               if p<=centre<=P and q<=middle<=Q),(name,None))
                tile_rect((a,f,b,n),role,features if rim is None else rim,box,trim)

    for j,(L,F,R,N) in enumerate(floor_deck):
        pressure_deck=(L,F,R,N) in pressure_bands
        doors=[(a,z,b,i==1) for i,k in enumerate(plan["sectors"]) for a,b,z in [gate_opening(k)]
               if F<=z<=N]
        for z,other in ((N,floor_deck[j-1] if j else None),(F,floor_deck[j+1] if j+1<len(floor_deck) else None)):
            if other and (L,R)!=(other[0],other[2]) and z not in plan["switchbacks"]:
                doors.append((max(L,other[0]),z,min(R,other[2]),False))
        ribs=[z for passage in plan["passages"] for z in passage["ribs"]]
        features=hall_features((L,F,R,N),doors,ribs,wells,[L,F,R,N]==bridge)
        if pressure_deck:
            a,b,z=gate_opening(pressure)
            divider_left,_,divider_right,_=pressure["door"]["freightDivider"]
            lanes=((pressure["door"]["bypassLeft"],divider_left),(divider_right,band(z)[2]))
            features=pressure_features((L,F,R,N),(a,b,z),lanes)+features
        cuts=sorted({F,N,*(v for a in wells for v in (a[1],a[3]) if F<v<N)})
        for z,Z in zip(cuts,cuts[1:]):
            x=L
            for a,b,A,B in sorted(wells):
                if b<=z and Z<=B:
                    if not L<a<A<R or a<x: raise ValueError("Grates must fit inside the deck without overlaps")
                    tile_floor(x,z,a,Z,features)
                    x=A
            tile_floor(x,z,R,Z,features)
        # The reference deck follows the real footprint, including under grates.
        collision([L,-.30,F,R,0,N],False)
    for L,F,R,N in deck:
        for a,b,h in ((L-.41,L,2.1),(R,R+.39,1.02)):
            if (L,F,R,N) in pressure_bands:
                collision([a,-.28,F,b,h,N],False)
                build_pressure_wall((a,F,b,N),-.28,h-.10,1,box)
                box("trim",(a,F,b,N),h-.10,h)
                continue
            box("bulkhead",(a,F,b,N),-.28,h,True,corners=False)
            x=(a+b)/2
            pipe("trim",(x,h+.11,F),(x,h+.11,N),.11)
            for z in range(math.ceil(F+1),math.floor(N)-1,4):
                pipe("grate",(x,h+.11,z),(x,h+.11,z+.13),.139)
                box("rib",(a-.03,z,b+.03,z+.22),.23,h+.18)

    def return_wall(x,X,z,side,painted=False):
        if X-x<.01: return
        z0,z1=sorted((z,z+.36*side))
        # Returns are placed entirely on the absent side of the floor seam.
        if painted:
            build_pressure_wall((x,z0,X,z1),-.29,1.37,0,box)
            collision([x,-.29,z0,X,1.37,z1])
        else:
            box("rib",(x,z0,X,z1),-.29,1.37,True)
        box("trim",(x,z0,X,z1),1.37,1.51)
        if not painted and X-x>.45:
            box("orange",((x+X)*.5-.18,z0,(x+X)*.5+.18,z1),1.23,1.53)

    for near,far in zip(deck,deck[1:]):
        L,F,R,_=near; l,_,r,_=far
        if F in plan["switchbacks"]: continue
        for x,X,side in ((L,l,-1),(r,R,-1),(l,L,1),(R,r,1)):
            owner=near if side<0 else far
            return_wall(x,X,F,side,painted=tuple(owner) in pressure_bands)
    L,F,R,_=deck[-1]
    return_wall(L,R,F,-1)
    L,_,R,N=deck[0]
    return_wall(L,R,N,1,painted=tuple(deck[0]) in pressure_bands)
    for x,z,X,Z in wells:
        box("well",(x,z,X,Z),-.71,-.63)
        for a in (x,X-.12): box("trim",(a,z,a+.12,Z),-.61,-.006)
        n = math.ceil((Z-z)/.26)
        for i in range(n):
            t=z+(Z-z)*(i+.5)/n
            box("grate",(x+.12,t-.037,X-.12,t+.037),-.08,-.006)
    # Insets on the camera-visible port wall. A real rim sits in front of the
    # filtered alpha-cutout sheet, with a different wall face behind its holes.
    for i,z in enumerate((5.5,-3.3,-14.5,-31,-39,-51.8,-67.5)):
        if tuple(band(z)) in pressure_bands: continue
        L,_,_,_=band(z)
        for y in (.31,1.56):
            box("trim",(L,z-1.11,L+.19,z+1.11),y,y+.10)
        for t in (z-1.11,z+1.01):
            box("trim",(L,t,L+.19,t+.10),.41,1.56)
        box("rib",(L-.015,z-1.01,L+.023,z+1.01),.41,1.56)
        screen(L+.135,.98,z,2.02,1.15,1,i%4)
        box("warmLamp" if i%2 else "coolLamp",(L+.027,z-.64,L+.045,z+.64),.59,.66,fit=True)
    # Reactor bridge: only the central span exists at gameplay height.
    # Raised guard rails and matching low clip boxes keep movement on the span.
    L,_,R,_=band((bf+bn)*.5)
    box("well",(L,bf,R,bn),-5.15,-4.98,True,corners=False)
    for x,X in ((L-.22,L+.03),(R-.03,R+.22)):
        box("bulkhead",(x,bf,X,bn),-4.98,-.19)
    for t in (bf,bn):
        box("rib",(L,t-.10,R,t+.10),-4.98,-.28)
        box("trim",(L,t-.115,R,t+.115),-1.10,-.91)
    for x in (bl-.16,br+.16):
        for y,r in ((.40,.065),(.94,.080),(-.56,.092),(-.94,.075)):
            pipe("trim",(x,y,bf),(x,y,bn),r)
        for t in (bf+.3,bf+1.8,bf+3.4,bf+5.0,bn-.25):
            box("rib",(x-.09,t-.085,x+.09,t+.085),-1.11,1.02)
        collision([x-.135,0,bf,x+.135,.98,bn],False)
    for x,X in ((L,bl),(br,R)):
        for t in (bf,bn):
            box("rib",(x,t-.10,X,t+.10),-.27,.27,True)
            box("warning",(x,t-.135,X,t+.135),.27,.32)
    for x in (L+.20,R-.20):
        pipe("conduit",(x,-1.34,bf),(x,-1.34,bn),.21)
        pipe("orange",(x,-1.88,bf),(x,-1.88,bn),.15)
    for x in (bl+.26,br-.30):
        for t in (bf+.32,bf+2.55,bn-.42):
            box("blueGuide",(x-.15,t-.16,x+.15,t+.16),.006,.032,fit=True)

    def mount_lamp(z,face,sign,y,warm,watts,reach):
        role="amberWallLamp" if warm else "blueWallLamp"
        # The same bulb housing can mount to either inward-facing bulkhead.
        shell=sorted((face,face+sign*.16))
        trim=sorted((face+sign*.145,face+sign*.219))
        lens=sorted((face+sign*.218,face+sign*.267))
        box("rib",(shell[0],z-.51,shell[1],z+.51),y-.27,y+.27)
        box("trim",(trim[0],z-.47,trim[1],z+.47),y-.24,y+.24)
        box(role,(lens[0],z-.405,lens[1],z+.405),y-.181,y+.181,fit=True)
        for t in (z-.53,z+.53):
            pipe("trim",(face+sign*.084,y-.54,t),(face+sign*.084,y+.53,t),.057)
        # Position just in front of lens; the lower tilt keeps its light pool
        # on the traversal deck rather than on the overhead camera.
        emitters.append({"material":mats[role],"at":[face+sign*.305,y,z],
                         "normal":[sign*.91,-.415,0],"watts":watts,"range":reach})
        live_only.append(len(spots))
        aimed(face+sign*.34,y,z,face+sign*3.2,z-.8,warm,580,6.6)

    for z,side,warm in plan["wallFixtures"]:
        L,_,R,_=band(z)
        sign=1 if side=="left" else -1
        face=L if sign==1 else R
        mount_lamp(z,face,sign,1.38 if side=="left" else .91,warm,30,11.25)
    # Three smaller pools run along the bridge inside the side guards;
    # the main room's far wall fixtures can't illuminate its upper span.
    mount_lamp(bf+.31,bl-.16,1,1.02,False,22,6.1)
    mount_lamp(bf+3.40,br+.16,-1,1.02,True,24,6.3)
    mount_lamp(bn-.25,bl-.16,1,1.02,False,24,6.1)

    def machine_light(material,at,normal,watts,reach,warm,actor):
        emitters.append({"material":material,"at":list(at),"normal":list(normal),
                         "watts":watts,"range":reach})
        if actor:
            live_only.append(len(spots))
            x,y,z=at
            aimed(x,y,z,x+normal[0]*2,z+normal[2]*2,warm,660,7.8)

    labels=[]
    for machine in plan["machines"]:
        build_machine(machine,box,pipe,drum,machine_light,mats)
        labels.append({"name":machine["name"],"at":[machine["at"][0],machine["base"],machine["at"][1]]})

    def pressure_frame(sector,a,b,z,L,R):
        bypass=sector["door"]["bypassLeft"]
        pocket=(b-a)*.5+.12
        top=2.64
        # The return collision seals against each jamb. The cheeks leave a
        # recess deep enough for the leaf to retract into the static wall.
        for x,X,end,inward in ((L,a,a,-1),(b,bypass,b,1)):
            deep=end+inward*pocket
            wall=sorted((x if inward<0 else X,deep))
            box("bulkhead",(wall[0],z-.17,wall[1],z+.17),0,top)
            for f,n in ((z-.36,z-.17),(z+.17,z+.36)):
                build_pressure_wall((x,f,X,n),0,top,0,box)
            collision([x,0,z-.36,X,top,z+.36])
            box("trim",(x,z-.375,X,z+.375),top,top+.15)
            jamb=sorted((end,end+inward*.19))
            for f,n,face in ((z-.405,z-.355,-1),(z+.355,z+.405,1)):
                box("orange",(jamb[0],f,jamb[1],n),.09,top)
                lens=sorted((z+face*.404,z+face*.417))
                box("gateLamp",(jamb[0]+.043,lens[0],jamb[1]-.043,lens[1]),1.86,2.29,fit=True)
        # Run the inner return along the service passage to delay its rejoin.
        box("pressureWall",(b,z-3.20,bypass,z-.36),0,2.1,True,fit=True)
        box("trim",(b,z-3.20,bypass,z-.36),2.1,2.22)
        box("rib",(a-.20,z-.23,b+.20,z+.23),top,3.10)
        box("orange",(a-.20,z-.25,b+.20,z+.25),2.76,2.87)
        mid=(a+b)*.5
        for face in (-1,1):
            f,n=sorted((z+face*.26,z+face*.52))
            box("workLamp",(mid-.45,f,mid+.45,n),2.89,2.98,fit=True)
        aimed(mid,2.89,z+.38,mid,z+1.4,False,1120,5.6)
        divider=sector["door"]["freightDivider"]
        _,_,freight,_=divider
        build_pressure_wall(divider,0,top,1,box)
        collision([divider[0],0,divider[1],divider[2],top,divider[3]])
        box("trim",divider,top,top+.15)
        # Keep the cargo opening clear from above. Light the threshold from
        # the divider so units remain visible all the way through the flank.
        for x in (freight-.19,R-.19):
            box("orange",(x,z-.36,x+.19,z+.36),.12,top)
            box("gateLamp",(x+.04,z+.36,x+.145,z+.38),1.35,2.12,fit=True)
        box("workLamp",(freight,z-.28,freight+.035,z+.28),1.86,2.14,fit=True)
        emitters.append({"material":mats["workLamp"],"at":[freight+.10,2,z],
                         "normal":[1,-.8,0],"watts":22,"range":4.5,"cone":.25})

    for sector in plan["sectors"]:
        a,b,z=gate_opening(sector)
        L,_,R,_=band(z)
        if "door" in sector:
            pressure_frame(sector,a,b,z,L,R)
            signs.append([sector["sign"],(a+b)*.5,3.13,z+.277,*sector["signSize"]])
            continue
        for x,X in ((L,a),(b,R)):
            box("bulkhead",(x,z-.36,X,z+.36),0,1.22,True)
            box("trim",(x,z-.365,X,z+.365),1.22,1.34)
        for x in (a-.38,b):
            box("orange",(x,z-.44,x+.38,z+.44),.35,3.06)
            box("gateLamp",(x+.025,z+.43,x+.355,z+.465),.83,1.53,fit=True)
            emitters.append({"material":mats["gateLamp"],"at":[x+.19,1.18,z+.51],
                             "normal":[0,-.55,1],"watts":24,"range":4.5})
        box("rib",(a-.40,z-.27,b+.40,z+.24),3.02,3.26)
        mid=(a+b)*.5
        box("workLamp",(mid-.45,z-.225,mid+.45,z+.225),2.96,3.02,fit=True)
        aimed(mid,2.9,z,mid,z+.6,False,1120,5.6)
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
            guide="amberGuide" if warm else "blueGuide"
            inward=1 if x<(a+b)*.5 else -1
            box("warning",(x-.14,far,x+.14,near),0,.017)
            for t in range(math.ceil(far), math.floor(near)):
                box(guide,(x-.12,t-.17,x+.12,t+.17),.018,.054,fit=True)
                # Recessed guide lenses spill sideways across the tread.
                emitters.append({"material":mats[guide],"at":[x+inward*.13,.14,t],
                                 "normal":[inward,-.35,0],"watts":14,"range":1.8})
        for i,z in enumerate(passage["ribs"]):
            full=i==0
            box("rib",(a-.20,z-.20,a+.20,z+.20),0,2.29)
            box("bulkhead",(b-.20,z-.20,b+.20,z+.20),0,1.52 if not full else 2.29)
            slope("trim",a+.38,2.55,z,.97,.31,.40,.73)
            if full: slope("trim",b-.38,2.55,z,.97,.31,.40,-.73)
            box("bulkhead",(a+.63,z-.20,(b-.63) if full else a+1.30,z+.20),2.77,3.06)
            # Structural legs match the low sweep. Shoulders and braces do not block underneath.
            for x in (a,b): collision([x-.20,0,z-.20,x+.20,1.52,z+.20],False)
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

    def fittings(item,base):
        # Insets are offsets from the supporting solid's centre in deck space.
        for fit in item.get("fittings",()):
            props.append({"model":fit["model"],"solid":len(solid)-1,"base":base,
                          "top":base+fit["height"],"mount":fit["mount"].copy(),
                          "turns":fit.get("quarterTurns",0)})

    def prop_mount(item, collision_height, top):
        a,z,b,Z=item["rect"]
        # A low mounting plate stays part of the deck. Its contact box also
        # anchors the model when the middle leg rotates through 180 degrees.
        box("rib",(a,z,b,Z),0,.105)
        box("trim",(a+.035,z+.035,b-.035,Z-.035),.105,.15)
        prop={"model":item["prop"],"solid":len(solid),"base":.15,
              "top":top,"turns":item["quarterTurns"]}
        props.append(prop)
        collision([a,0,z,b,collision_height,Z])
        # Only the tower or press head rises through the firing plane.
        # The feed bed and side cabinets stay low cover.
        if "upright" in item:
            left,far,right,near,peak=item["upright"]
            if not (a<=left<right<=b and z<=far<near<=Z and peak>top):
                raise ValueError(f"Upright outside mount: {item['name']}")
            prop.update(top=peak,upperSolid=len(solid))
            collision([left,collision_height,far,right,peak,near],corners=False)

    for block in plan["blocks"]:
        a,z,b,Z=block["rect"]
        h=block["height"]
        if "prop" in block:
            prop_mount(block,h-.10,h)
        elif block.get("reactor"):
            first_art,first_spot=len(art),len(spots)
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
            # A broad lower collar underlaps the crossing itself. The rest of
            # the illuminated core rises beside the bridge and stays below it.
            drum("trim",x,t,.39,.62,4.90)
            drum("reactorSlot",x,t,.62,.86,4.75)
            for i in range(first_art,len(art)):
                row=art[i]
                shape=row[1]
                row[3]-=plan["bridge"]["reactorSink"]
                if shape=="drum": row[5]-=plan["bridge"]["reactorSink"]
                elif shape in ("box","fit","pipe"): row[6]-=plan["bridge"]["reactorSink"]
            for i in range(first_spot,len(spots)):
                spots[i][1]-=plan["bridge"]["reactorSink"]
                spots[i][4]=-2.48
            aimed(x, -.50, t, x-2.85, t-1.0, False, 1480, 7.1)
        else:
            box("bulkhead",(a,z,b,Z),0,h-.10,True)
            fittings(block,h)
            box("orange" if block.get("accent") else "trim",(a,z,b,Z),h-.10,h)
            for f in (.23,.50,.77):
                t=z+(Z-z)*f
                box("heatShield",(a+.14,t-.081,b-.14,t+.081),h,h+.06)
            screen((a+b)/2,h*.46,Z+.016,min(b-a-.3,2.2),h*.61,0,2)
            # Visually readable ribbed casing, no geometry in the movement lane.
            for x in (a+.24,b-.24):
                pipe("conduit",(x,h+.07,z+.12),(x,h+.07,Z-.12),.065)

    def equipment_island(island, spans):
        a,z,b,Z=island["rect"]
        if not any(L<a<b<R and F<z<Z<N for L,F,R,N in spans):
            raise ValueError(f"Equipment island outside deck: {island['name']}")
        x,t=(a+b)*.5,(z+Z)*.5
        heights={"compressor":1.55,"pallet":1.0,"rack":1.85,"barrier":.94,"cabinet":1.65}
        h=island.get("height",heights[island["kind"]])
        # One physical footprint supplies both weapon cover and NPC corners.
        # The plinth and the visible equipment remain inside that footprint.
        if "prop" in island:
            prop_mount(island,h,h)
        else:
            box("rib",(a,z,b,Z),0,.19)
            box("trim",(a+.05,z+.05,b-.05,Z-.05),.19,.28)
            collision([a,0,z,b,h,Z])
            if island["kind"]=="compressor":
                fittings(island,.28+COMPRESSOR_CAP)
            for module in island.get("modules",(0,)):
                build_machine(dict(island,at=(x+module,t),base=.28),box,pipe,drum,machine_light,mats)
        labels.append({"name":island["name"],"at":[x,.15 if "prop" in island else .28,t]})

    for island in plan["islands"]:
        equipment_island(island,floor_deck)

    for f in plan["fixtures"]:
        x,z=f["at"]; tx,tz=f["aim"]; h=f["height"]
        warm=f["warm"]; role="warmLamp" if warm else "coolLamp"
        box("trim",(x-.36,z-.36,x+.36,z+.36),h-.116,h-.04)
        box(role,(x-.26,z-.18,x+.26,z+.18),h-.04,h+.015,fit=True)
        aimed(x,h+.14,z,tx,tz,warm,f.get("intensity",760 if warm else 930),f.get("range",7.8))
    # Extraction steps and a cyan receiving pad are distinct from the gate threshold.
    x,z=plan["extraction"]
    half=.77
    # One square chart keeps the original concentric artwork round, with
    # matching apron wings across the old 3.2 m by 1.54 m pad footprint.
    box("liftFloor",(x-half,z-half,x+half,z+half),0,.028,fit=True)
    for a,b in ((x-1.6,x-half),(x+half,x+1.6)):
        box("recoveryFloor",(a,z-half,b,z+half),0,.028)
    # Backlit shutter and light wells are visible from the final advance; no
    # obstruction is added between the player, threshold and extraction pad.
    F=deck[-1][1]
    box("rib",(x-2.78,F+.01,x+2.78,F+.26),.11,2.64)
    box("trim",(x-1.52,F+.25,x+1.52,F+.38),.15,2.22)
    for k in (-1,1):
        a=x+1.66*k
        box("exitLamp",(a-.16,F+.29,a+.16,F+.40),.26,2.42,fit=True)
        emitters.append({"material":mats["exitLamp"],"at":[a,1.33,F+.47],
                         "normal":[0,-.6,1],"watts":32,"range":5})
        box("orange",(a+k*.30-.14,F+.17,a+k*.30+.14,F+.45),.10,2.62)
    for a in (x-1.63,x+1.47):
        box("exitLamp",(a,z-.67,a+.16,z+.67),.028,.06,fit=True)
    level=folded(plan,{"schema":2,"location":plan["location"],"briefing":plan["briefing"],
            "sectorNames":[s["name"].upper() for s in plan["sectors"]],
            "art":art,"deck":floor_deck,"solids":solid,"navBoxes":nav_boxes,"props":props,
            "spots":spots,"emitters":emitters,"liveOnly":live_only,"machines":labels,"shadowSpots":shadow_spots,"signs":signs})
    # Turn landings exist only in folded world space. Add their equipment
    # after folding, with the same visual, lighting and collision contract.
    art,solid=level["art"],level["solids"]
    turn_spans=level["deck"][-len(plan["switchbacks"]):]
    for island in plan.get("turnIslands",()):
        index=island["turn"]
        if not 0<=index<len(turn_spans):
            raise ValueError(f"Unknown switchback for {island['name']}")
        equipment_island(island,[turn_spans[index]])
    # Aim from the far left of each bay cell. The oblique key throws shadows
    # across the deck and leaves room between pools for the coloured fixtures.
    for left,far,right,near in level["deck"]:
        nx=max(1,round((right-left)/6))
        nz=max(1,round((near-far)/6))
        for i in range(nx):
            for j in range(nz):
                x=left+(i+.5)*(right-left)/nx
                z=far+(j+.5)*(near-far)/nz
                dx=.28*(right-left)/nx
                dz=.15*(near-far)/nz
                level["emitters"].append({"material":mats["workLamp"],"at":[x-dx,5.6,z-dz],
                                          "normal":[dx,-5.6,dz],"watts":142,"range":9.5,"cone":.78})
    return level


def load():
    return expand(json.loads(PLAN.read_text()))
