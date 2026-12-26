"""Snap a folded Cold Return deck and its collision, without creating any world art."""
from collections import deque
from itertools import combinations
import math

COMMON_ARMOR = "Mantis"
CORPORAL_ARMOR = "Foundry"
ESCORT = (COMMON_ARMOR, "Bulwark", "Relay")
ARMOR_LIBRARY = (COMMON_ARMOR, CORPORAL_ARMOR, "Bulwark", "Relay", "Riptide", "Warden")

CELL = 1.5
MAX_WIDTH, MAX_HEIGHT = 64, 40
CONTACT_HEIGHT = .18  # See BreachCollision. This excludes floor and the pit bottom.
UNIT_RADIUS = .48     # Existing Signal Breach player collider.
SIGHT_HEIGHT = 1.26   # Fire can cross waist-high cover, but not bulkheads.
DIRECTIONS = ((0, -1), (1, 0), (0, 1), (-1, 0))  # NESW; set bit means blocked.
WALKABLE = ".E"
EPSILON = 1e-8


def swept_interval(a, b, rect, padding=0):
    """Clip the complete centre-to-centre segment against a horizontal brush."""
    t0, t1 = 0., 1.
    for p,q,l,r in zip(a,b,rect[:2],rect[2:]):
        l -= padding
        r += padding
        if abs(q-p)<EPSILON:
            if p<l-EPSILON or p>r+EPSILON:
                return None
        else:
            c,d = sorted(((l-p)/(q-p),(r-p)/(q-p)))
            t0,t1 = max(t0,c),min(t1,d)
            if t0>t1+EPSILON:
                return None
    return t0,t1


def supported(a, b, deck):
    """The union of deck spans must support the whole move, not just its end cells."""
    extent = 0.
    for left,right in sorted(s for r in deck if (s:=swept_interval(a,b,r)) is not None):
        if left>extent+EPSILON:
            return False
        extent=max(extent,right)
        if extent>=1-EPSILON:
            return True
    return False


def component(start, cells, edges, width, forbidden=frozenset()):
    """Travel with the exact native graph; forbidden cells check mandatory crossings."""
    if start in forbidden:
        return set()
    seen={start}
    todo=deque([start])
    while todo:
        x,z=todo.popleft()
        for i,(dx,dz) in enumerate(DIRECTIONS):
            p=x+dx,z+dz
            if (not edges[z*width+x] & (1<<i) and p not in forbidden
                    and p in cells and p not in seen):
                seen.add(p)
                todo.append(p)
    return seen


def hits(a,b,boxes,pad=0):
    return any(swept_interval(a,b,r,pad) is not None for r in boxes)


def formation(arrival, exit_, connected, points, edges, width, deck, solid, size):
    """Keep the corporal mobile and give every escort an unoccupied first step."""
    def nearby(c):
        return (math.dist(points[c],points[arrival])<=CELL*2
                and not hits(points[arrival],points[c],solid,UNIT_RADIUS)
                and supported(points[arrival],points[c],deck))

    candidates=sorted(filter(nearby,connected-{arrival,exit_}),
                      key=lambda c:(math.dist(points[c],points[arrival]),c))
    steps={}
    for x,z in [arrival,*candidates]:
        mask=edges[z*width+x]
        steps[x,z]={(x+dx,z+dz) for i,(dx,dz) in enumerate(DIRECTIONS)
                    if not (mask & (1<<i)) and (x+dx,z+dz) in connected}
    for escort in combinations(candidates,size-1):
        squad=[arrival,*escort]
        occupied=set(squad)
        if all(steps[c]-occupied for c in squad) and exit_ in component(
                arrival,connected,edges,width,occupied-{arrival}):
            return squad
    raise ValueError("Tactics squad does not fit in the authored arrival room")


def compile_grid(level, squad_size=1+len(ESCORT), enemies_per_gate=None):
    """Export one finite board entirely from one expanded world-space deck."""
    deck=level["deck"]
    if not deck:
        raise ValueError("Tactics requires a walkable Cold Return deck")
    # Keep one metre-space lattice phase everywhere. Bounds include a little
    # shell outside the deck so real walls don't turn into empty map tiles.
    low=tuple(math.floor(min(r[i] for r in deck)/CELL)*CELL for i in (0,1))
    high=tuple(math.ceil(max(r[i] for r in deck)/CELL)*CELL for i in (2,3))
    width,height=(round((hi-lo)/CELL)+1 for hi,lo in zip(high,low))
    if not (0<width<=MAX_WIDTH and 0<height<=MAX_HEIGHT):
        raise ValueError(f"Tactics board {width}x{height} exceeds {MAX_WIDTH}x{MAX_HEIGHT}")
    points={(x,z):(low[0]+x*CELL,low[1]+z*CELL) for z in range(height) for x in range(width)}
    rect=lambda s:(s[0],s[2],s[3],s[5])
    solid=[rect(s) for s in level["solids"] if s[1]<=CONTACT_HEIGHT<=s[4]]
    occluders=[rect(s) for s in level["solids"] if s[1]<=SIGHT_HEIGHT<=s[4]]
    cover=[rect(s) for s in level["solids"] if s[1]<=CONTACT_HEIGHT<=s[4]<SIGHT_HEIGHT]

    def category(p):
        if not supported(p,p,deck):
            return "#" if hits(p,p,occluders) else " "
        if not hits(p,p,solid,UNIT_RADIUS):
            return "."
        if not hits(p,p,occluders,UNIT_RADIUS) and hits(p,p,cover,UNIT_RADIUS):
            return "C"
        return "#"

    chars=[category(p) for p in points.values()]
    edges,sight=[],[]
    for (x,z),p in points.items():
        here=chars[z*width+x]
        walls,occluded=0,0
        for i,(dx,dz) in enumerate(DIRECTIONS):
            q=points.get((x+dx,z+dz))
            there=" " if q is None else chars[(z+dz)*width+x+dx]
            if (here not in WALKABLE or there not in WALKABLE or not supported(p,q,deck)
                    or hits(p,q,solid,UNIT_RADIUS)):
                walls|=1<<i
            if here in "# " or there in "# " or hits(p,q,occluders):
                occluded|=1<<i
        edges.append(walls)
        sight.append(occluded)

    free={c for c in points if chars[c[1]*width+c[0]] in WALKABLE}
    door_edges=[]
    if door:=level.get("door"):
        for (x,z),(u,v) in points.items():
            if not (door["minX"]<u<door["maxX"] and v<door["z"]<=v+CELL):
                continue
            peer=(x,z+1)
            if (peer not in free or (x,z) not in free
                    or (edges[z*width+x] | sight[z*width+x]) & (1<<2)):
                raise ValueError(f"Tactics door {door['id']} overlaps a static obstruction")
            door_edges.append([x,z,*peer])
        if not door_edges:
            raise ValueError(f"Tactics door {door['id']} must cross a grid edge")

    def snap(at, allowed, distance=CELL):
        a,b=at
        nearest=sorted(allowed,key=lambda c:(math.dist(points[c],at),c))
        for c in nearest:
            p=points[c]
            if (math.dist(p,at)<=distance and supported((a,b),p,deck)
                    and not hits((a,b),p,solid,UNIT_RADIUS)):
                return c
        raise ValueError(f"No reachable tactics tile within {distance:g} m of {at}")

    route=level["route"]
    arrival=snap(route["arrival"][:2],free)
    connected=component(arrival,free,edges,width)
    exit_=snap(route["extraction"],connected)
    chars[exit_[1]*width+exit_[0]]="E"
    allies=formation(arrival,exit_,connected,points,edges,width,deck,solid,squad_size)

    destinations=[]
    checkpoints=route.get("checkpoints",[None]*len(route["gates"]))
    for (x,z,nx,nz,half,*_),at in zip(route["gates"],checkpoints):
        # Follow the same signed crossing as the real-time sectors. A cell
        # on the approach side or beyond a finite gate's jamb isn't a stop.
        def past_gate(p):
            dx,dz=p[0]-x,p[1]-z
            return dx*nx+dz*nz>=UNIT_RADIUS and abs(dx*nz-dz*nx)<=half-UNIT_RADIUS
        c=snap(at if at is not None else (x+nx*.8,z+nz*.8),
               {c for c in connected if past_gate(points[c])})
        if c!=exit_ and c not in destinations:
            destinations.append(c)
    destinations.append(exit_)

    occupied=set(allies)|set(destinations)
    encounters,enemies=[],[]
    for x,z,nx,nz,half,*locations in route["gates"]:
        # Record all authored starts. Prioritize the gate-adjacent positions
        # only if a small-squad rules consumer caps the active encounter count.
        slots=sorted(zip(locations[::2],locations[1::2]),key=lambda p:math.dist(p,(x,z)))
        chosen=[]
        for at in slots:
            c=snap(at,connected-occupied)
            occupied.add(c)
            chosen.append(c)
        encounters.append([[*c,0] for c in chosen])
        enemies.extend(chosen[:enemies_per_gate])
    units=[[*c,0,faction] for faction,team in enumerate((allies,enemies)) for c in team]
    return {"width":width,"height":height,"levels":1,"origin":list(low),
            "tiles":"".join(chars),"edges":edges,"sightEdges":sight,"doorEdges":door_edges,
            "units":units,"corporal":units.index([*arrival,0,0]),
            "escortArmor":list(ESCORT[:squad_size-1]),
            "exit":[*exit_,0],"destinations":[[*c,0] for c in destinations],
            "encounters":encounters,"requireExtraction":True}
