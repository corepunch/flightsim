"""Campaign practical lights, angled skylights and soft equipment shadows."""
from math import sqrt
from cold_return_tactics import CELL
from campaign_shell import interior_cells

ACCENTS = ((.06,.68,1), (1,.31,.05), (.02,.87,1), (.57,1,.22), (1,.21,.03),
           (.08,1,.61), (.68,.21,1), (1,.13,.04), (.10,.38,1), (.64,.87,1))
ICE = (.06,.64,1.)
AMBER = (1.,.26,.045)
RANGE = 4.5


def fixtures(mission,grid):
    """Aim each fixture at the deck, including the entrance and extraction lift."""
    ox,oz = grid["origin"]
    theme = mission["theme"]
    def spot(i,j,dx,dz,color,power,radius):
        x,z = ox+CELL*i,oz+CELL*j
        tint = sum(round(v**.5*255)<<shift for v,shift in zip(color,(16,8,0)))
        return [x+dx,3.8,z+dz,x,.03,z,tint,power,radius]
    i,j,_ = grid["exit"]
    yield spot(i,j+1,0,-1.45,ICE,1400,6)
    i,j,*_ = grid["units"][grid["corporal"]]
    yield spot(i+.35,j-.6,1.3,1.4,ACCENTS[theme],1180,6.8)
    if grid["doorEdges"]:
        i,j,*_ = grid["doorEdges"][0]
        yield spot(i+.5,j+1.35,0,-1.25,AMBER,1520,5.6)
    if m := mission.get("landmark"):
        yield spot(m["x"]-.25,m["z"]+m["depth"]-.5,1.6,-1.65,ACCENTS[theme],1640,7.8)
    if mission.get("interior",{}).get("kind")=="arch":
        arch = mission["interior"]
        yield spot(arch["x"],arch["z"],0,0,ICE,750,3.8)
    for index,fraction in enumerate((.27,.52,.76)):
        j = round((grid["height"]-1)*fraction)
        row = mission["rows"][j]
        walk = [i for i,t in enumerate(row) if t in ".:+=ab*"]
        if walk:
            side = 1 if (index+theme)%2 else -1
            color = AMBER if side==1 else ICE
            yield spot(walk[-1 if side==1 else 0]-side*.65,j,side*1.7,-1.3,color,1540,7.8)


def deck_visibility(x,z,sx,sy,sz,occluders):
    """Fade a lamp's direct light at the edges of projected equipment shadows."""
    dx,dz = sx-x,sz-z
    ix = 1/dx if abs(dx)>1e-6 else 1e6
    iz = 1/dz if abs(dz)>1e-6 else 1e6
    distance = sqrt(dx*dx+dz*dz+sy*sy)
    visibility = 1.
    for a,b,A,B,h in occluders:
        u,v = (a-x)*ix,(A-x)*ix
        s,t = (b-z)*iz,(B-z)*iz
        start = max(0.,min(u,v),min(s,t))
        end = min(h/sy,max(u,v),max(s,t))
        if end>start:
            visibility = min(visibility,max(.1,1-(end-start)*distance/.35))
    return visibility


def light_field(mission,plan):
    grid = plan["tactics"]
    ox,oz = grid["origin"]
    theme = mission["theme"]
    blockers = {}
    for prop in plan["props"]:
        a,_,b,A,h,B = plan["solids"][prop["solid"]]
        for j in range(round((b-oz)/CELL),round((B-oz)/CELL)+1):
            for i in range(round((a-ox)/CELL),round((A-ox)/CELL)+1):
                blockers[i,j] = (a,b,A,B,h)
    for i,j in interior_cells(mission):
        x,z = ox+CELL*i,oz+CELL*j
        h = .84 if mission["interior"]["kind"]=="cover" else 1.96
        blockers[i,j] = (x-.52,z-.52,x+.52,z+.52,h)
    lights = []
    for x,y,z,tx,_,tz,tint,power,radius in plan["spots"]:
        color = tuple((((tint>>s)&255)/255)**2*power/380 for s in (16,8,0))
        reach = radius*.49
        # A lamp only needs casters between its lens and its pool on the deck.
        nearby = [box for box in dict.fromkeys(blockers.values())
                  if box[0]<=max(x,tx+reach) and box[2]>=min(x,tx-reach)
                  and box[1]<=max(z,tz+reach) and box[3]>=min(z,tz-reach)]
        lights.append((x,y,z,tx,tz,1/reach**2,color,nearby))
    # The overhead louvers and the projected equipment shadows share a direction.
    slope = .51 if theme%2==0 else -.56
    shift = .28*theme
    def light(point,normal):
        x,y,z = point
        nx,ny,nz = normal
        sun = x*slope+z-y*.61+shift
        band = abs((sun+4.4)%8.8-4.4)
        beam = max(0.,min(1.,(1.49-band)*2.1))
        beam *= .17+.83*min(1.,abs((sun+.55)%1.1-.55)*5.5)
        ao = 1.
        deck = y<.15 and ny>.8
        if deck:
            i,j = round((x-ox)/CELL),round((z-oz)/CELL)
            for col in range(i-1,i+2):
                for row in range(j-1,j+2):
                    obj = blockers.get((col,row))
                    if not obj:
                        continue
                    a,b,A,B,h = obj
                    edge = max(a-x,x-A,b-z,z-B)
                    ao = min(ao,.23+.77*max(0.,edge)/.78)
                    # Project a box onto the deck from the high side window.
                    dx,dz = .57*h,.41*h
                    d = max(a-x,x-A-dx,b-z,z-B-dz)
                    beam *= min(1.,max(.08,(d+.16)*3.2))
        key = (.63+.37*ny-.21*nx+.18*nz)
        # Keep a cool bounce on vertical silhouettes even in unlit bays.
        fill = max(.065,(.105 if deck else .18)*key)
        sky = beam*max(0.,.86*ny-.52*nx-.36*nz)
        r,g,b = fill*.69+sky*.78,fill*.9+sky*1.03,fill*1.55+sky*1.44
        for sx,sy,sz,tx,tz,falloff,color,nearby in lights:
            height = y/sy
            dx,dz = x-tx-(sx-tx)*height,z-tz-(sz-tz)*height
            q = 1-(dx*dx+dz*dz)*falloff
            if q<=0:
                continue
            u,v,w = sx-x,sy-y,sz-z
            lambert = max(0.,(u*nx+v*ny+w*nz)/sqrt(u*u+v*v+w*w+.01))
            q = q*q*(.24+.76*lambert)
            if deck:
                q *= deck_visibility(x,z,sx,sy,sz,nearby)
            r+=q*color[0]
            g+=q*color[1]
            b+=q*color[2]
        return r*ao,g*ao,b*ao
    return light
