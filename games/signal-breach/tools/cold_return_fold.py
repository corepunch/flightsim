"""Fold level-construction coordinates into world-space switchback legs.

The middle leg is a 180° rigid rotation; it isn't a camera flip or portal.
Turn landings are ordinary deck rectangles bounded by the same swept walls.
"""
import math
from cold_return_machines import build_machine
from cold_return_floor import tile_rect,turn_features


def folded(plan, level):
    cuts = plan["switchbacks"]
    centers = plan["legCenters"]
    if len(cuts)!=2 or len(centers)!=3 or centers[0]!=0 or not cuts[1]<cuts[0]:
        raise ValueError("A switchback needs three legs and two ordered seams")
    offsets = (0, cuts[0]*2, 2*(cuts[0]-cuts[1]))

    def leg(z):
        return 0 if z>cuts[0] else 1 if z>cuts[1] else 2

    def transform(x,z,n):
        sign=-1 if n==1 else 1
        return centers[n]+sign*x, offsets[n]+sign*z

    def rect(row,n):
        a,b,c,d=row
        p,q=transform(a,b,n),transform(c,d,n)
        return [min(p[0],q[0]),min(p[1],q[1]),max(p[0],q[0]),max(p[1],q[1])]

    def cube(row,n):
        a,b,c,d=rect([row[0],row[2],row[3],row[5]],n)
        return [a,row[1],b,c,row[4],d]

    def scene_row(row):
        m,shape,*r=row
        if shape in ("box","fit","deckTrim"):
            n=leg((r[2]+r[5])/2)
            bounds=cube(r,n)
            if shape=="deckTrim":
                axis,length,cross,width=r[6:]
                if n==1: cross=(offsets[n] if axis==0 else centers[n])-cross-width
                elif n==2: cross+=offsets[n] if axis==0 else centers[n]
                r=[*bounds,axis,length,cross,width]
            else: r=bounds
        elif shape=="pipe":
            n=leg((r[2]+r[5])/2)
            r[0],r[2]=transform(r[0],r[2],n)
            r[3],r[5]=transform(r[3],r[5],n)
        else:
            n=leg(r[2])
            r[0],r[2]=transform(r[0],r[2],n)
            if n==1:
                if shape=="yawFit": r[6]+=math.pi
                elif shape=="slope": r[6]=-r[6]
                elif shape=="screen": r[5]+=2
        return [m,shape,*r]

    deck=plan["deck"]
    # Fold all existing floor, walls, machines, light fixtures and contact boxes.
    level["art"]=[scene_row(a) for a in level["art"]]
    for prop in level["props"]:
        box=level["solids"][prop["solid"]]
        if leg((box[2]+box[5])/2)==1:
            prop["turns"]+=2
            if "mount" in prop:
                x,z,w,d=prop["mount"]
                prop["mount"]=[-x,-z,w,d]
    level["solids"]=[cube(r,leg((r[2]+r[5])/2)) for r in level["solids"]]
    slices=[rect(r,leg((r[1]+r[3])/2)) for r in deck]
    level["deck"]=[rect(r,leg((r[1]+r[3])/2)) for r in level["deck"]]
    bl,bf,br,bn=plan["bridge"]["bounds"]
    level["bridge"]=rect([bl,bf,br,bn],leg((bf+bn)*.5))
    for spot in level["spots"]:
        n=leg(spot[2])
        spot[0],spot[2]=transform(spot[0],spot[2],n)
        spot[3],spot[5]=transform(spot[3],spot[5],n)
    for e in level["emitters"]:
        at=e["at"]; n=leg(at[2])
        at[0],at[2]=transform(at[0],at[2],n)
        if n==1: e["normal"][0]*=-1; e["normal"][2]*=-1
    for room in level["machines"]:
        at=room["at"]
        at[0],at[2]=transform(at[0],at[2],leg(at[2]))
    for sign in level["signs"]:
        n=leg(sign[3])
        sign[1],sign[3]=transform(sign[1],sign[3],n)
        sign.append(math.pi if n==1 else 0)

    mats=plan["materials"]
    def landing_box(name,x,z,X,Z,y,Y,solid=False,nav=False,fit=False):
        if not (x<X and z<Z and y<Y): raise ValueError("Invalid switchback geometry")
        vol=[x,y,z,X,Y,Z]
        level["art"].append([mats[name],"fit" if fit else "box",*vol])
        if solid:
            if nav: level["navBoxes"].append(len(level["solids"]))
            level["solids"].append(vol)

    turn_centers=[]
    # U-plenums lie at opposite physical ends. The inner return spans the
    # actual gap; entering the next leg requires reversing travel direction.
    for i,cut in enumerate(cuts):
        left=next(a for a,r in zip(slices,deck) if r[1]==cut)
        right=next(a for a,r in zip(slices,deck) if r[3]==cut)
        side=-1 if i==0 else 1
        seam=transform(0,cut,i)[1]
        z,Z=sorted((seam,seam+side*7.7))
        if left[2]>=right[0]: raise ValueError("Parallel decks need a physical gap")
        level["deck"].append([left[0],z,right[2],Z])
        turn_centers.append([(left[2]+right[0])*.5,(z+Z)*.5])
        floor=(left[0],z,right[2],Z)
        level["solids"].append([left[0],-.32,z,right[2],0,Z])
        lip0,lip1=(Z-.62,Z) if side<0 else (z,z+.62)
        features=turn_features(floor,((left[0],lip0,left[2],lip1),(right[0],lip0,right[2],lip1)))
        def deck_plate(role,r,y,Y):
            landing_box(role,*r,y,Y)
        def deck_trim(role,r,y,Y,profile):
            x,t,X,T=r
            level["art"].append(["andromeda-trim/"+role.removesuffix("Trim"),"deckTrim",x,y,t,X,Y,T,*profile])
        tile_rect(floor,plan["turnFloors"][i],features,deck_plate,deck_trim)
        landing_box("bulkhead",left[0]-.43,z,left[0],Z,-.31,1.58,True)
        landing_box("bulkhead",right[2],z,right[2]+.43,Z,-.31,1.32,True)
        z0,z1=(z-.42,z) if side<0 else (Z,Z+.42)
        landing_box("bulkhead",left[0],z0,right[2],z1,-.31,2.52,True)
        s0,s1=(seam,seam+.42) if side<0 else (seam-.42,seam)
        landing_box("rib",left[2],s0,right[0],s1,-.32,1.54,True,True)
        landing_box("orange",left[2],s0,right[0],s1,1.54,1.68)
        mid=(z+Z)*.5
        # Actual metal power banks along the U-turn shell, not a budget-
        # conditional spot that can disappear when practical counts change.
        # Units sit high and mostly outboard of the pre-existing hull collider.
        def rack_box(role,rect,y,Y,fit=False):
            landing_box(role,*rect,y,Y,fit=fit)
        def rack_pipe(role,p,q,radius):
            level["art"].append([mats[role],"pipe",*p,*q,radius])
        def rack_light(material,at,normal,watts,reach,warm,actor):
            level["emitters"].append({"material":material,"at":list(at),"normal":list(normal),
                                      "watts":watts,"range":reach})
            if actor:
                level["liveOnly"].append(len(level["spots"]))
                x,y,t=at
                c=0xffaa64 if warm else 0x86c8f7
                level["spots"].append([x,y,t,x,.02,t+normal[2]*4,c,680,8.2])
        for j,k in enumerate(range(math.ceil(left[0]+3),math.floor(right[2]-2),8)):
            q=z-.28 if side<0 else Z+.28
            assembly={"name":("North" if i==0 else "South")+f" switchback power bank {j+1}",
                      "kind":"rack","at":[k,q],"base":1.02,"side":-side,
                      "warm":(j+i)%3!=2,"watts":84,"range":13.6,"actor":j==1}
            build_machine(assembly,rack_box,rack_pipe,None,rack_light,mats)
            level["machines"].append({"name":assembly["name"],"at":[k,1.02,q]})
        for k in range(math.ceil(left[0]+2),math.floor(right[2]-1),4):
            edge=(z-.015) if side<0 else (Z-.058)
            landing_box("trim",k-.19,edge,k+.19,edge+.11,.55,2.43)
            landing_box("coolLamp" if i else "warmLamp",k-.45,mid+.18,k+.45,mid+.27,.02,.055)

    gates,checkpoints=[],[]
    for sector in plan["sectors"]:
        a,b,z=sector["gate"]
        n=leg(z)
        normal=1 if n==1 else -1
        mid,half=(a+b)*.5,(b-a)*.5
        if door:=sector.get("door"):
            left,right=a,b
            a,b=door["span"]
            mid=(a+b)*.5
            # Either crossing trips the same encounter plane. The center
            # remains aligned with the primary opening.
            half=max(mid-left,right-mid)
            minimum,maximum=sorted((transform(a,z,n)[0],transform(b,z,n)[0]))
            level["door"]={"id":door["id"],"material":plan["materials"]["pressureLeaf"],"minX":minimum,"maxX":maximum,
                           "z":transform(mid,z,n)[1],"normalZ":normal,"closed":door["closed"]}
        x,t=transform(mid,z,n)
        row=[x,t,0,normal,half]
        for u,v in sector["spawns"]:
            if leg(v)!=n: raise ValueError("Encounter spawn and gate must share the same leg")
            row.extend(transform(u,v,n))
        gates.append(row)
        checkpoints.append(transform(*sector["checkpoint"],n) if "checkpoint" in sector else None)
    x,z=plan["arrival"]
    ex,ez=plan["extraction"]
    level["route"]={"arrival":[x,z,math.pi],"gates":gates,"checkpoints":checkpoints,
                    "extraction":[*transform(ex,ez,leg(ez))],
                    "turns":turn_centers,"legCenters":centers}
    return level
