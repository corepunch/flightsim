"""Outer Habitat's terraced residential pressure ring and dual power approach."""
from itertools import product
from math import cos, sin, tau

from campaign_architecture import floor, shell

CENTERS = {
    'A': (8, 41), 'B': (17, 30), 'C': (29, 22), 'D': (30, 43),
    'E': (44, 30), 'F': (48, 14), 'G': (35, 7), 'H': (17, 7), 'J': (31, 7),
}
STENCILS = {
    room: ('habitat-' + name, label, color)
    for room, name, label, color in (
        ('A', 'arrival', 'RESIDENT ENTRY', (.82, .93, .95)),
        ('B', 'isolation', 'BUS ISOLATION', (.82, .93, .95)),
        ('C', 'promenade', 'SUN DECK', (.99, .88, .61)),
        ('D', 'cistern', 'WATER SERVICE', (.64, .89, 1)),
        ('E', 'coupler', 'RING COUPLER', (.82, .93, .95)),
        ('F', 'reserve', 'RESERVE POWER', (.99, .88, .61)),
        ('G', 'air', 'ATMOSPHERE WATCH', (.82, .93, .95)),
        ('H', 'shelter', 'STORM SHELTER', (.82, .93, .95)),
    )
}
HEIGHTS = {'bunk': .84, 'planter': .84, 'recycler': 1.94,
           'cistern': 2.12, 'transformer': 2.04, 'reservoir': .84}
PAINT = {'habitat-foliage': 0x618b47, 'habitat-stem': 0xb5b46d, 'habitat-glaze': 0x92745f}
TALL = frozenset(('recycler', 'cistern', 'transformer'))
TILE = 'industrial/ceramic'
ZINC = 'industrial/zinc'
GRATE = 'industrial/grate'
AMBER = 'industrial/foundry'
PRESSURE = 'andromeda-floor/pressure'


def design(goals):
    deck, cover, heights, stairs = {}, {}, {}, {}

    def room(x, z, end_x, end_z, material, height=0, corners=0):
        for i, j in product(range(x, end_x + 1), range(z, end_z + 1)):
            if min(i-x, end_x-i) + min(j-z, end_z-j) >= corners:
                deck[i, j] = material
                heights[i, j] = height

    def stair(x, z, width, dx, dz, offset):
        for step in range(3):
            for lane in range(width):
                cell = (x + step*dx + lane*abs(dz), z + step*dz + lane*abs(dx))
                deck[cell] = ZINC
                heights[cell] = offset + 2*(step + 1)
                stairs[cell] = dx, dz

    room(4, 36, 12, 46, TILE, corners=2)
    room(10, 34, 13, 40, GRATE)
    room(12, 25, 21, 37, TILE, corners=1)
    room(14, 28, 19, 32, PRESSURE)
    # The upper promenade crosses the narrow service gap in a straight line.
    room(16, 22, 21, 26, ZINC)
    stair(22, 22, 5, 1, 0, 0)
    room(25, 19, 36, 27, TILE, 8, 2)
    room(27, 21, 34, 24, AMBER, 8)
    room(36, 22, 36, 26, ZINC, 8)
    stair(39, 22, 5, -1, 0, 0)
    room(40, 22, 44, 26, ZINC)
    # The lower lane takes a longer sweep through water service. It meets
    # the main deck before the coupler, so either branch can be reversed.
    room(18, 35, 21, 42, ZINC)
    room(22, 39, 39, 46, GRATE, corners=1)
    room(26, 40, 35, 45, PRESSURE)
    room(39, 40, 45, 44, GRATE)
    room(42, 34, 45, 40, GRATE)
    room(40, 25, 50, 36, TILE, corners=1)
    # Reserve machinery occupies a second raised deck. Its north stair
    # takes the squad to the atmosphere stations and the shelter.
    room(45, 22, 49, 25, ZINC)
    stair(45, 21, 5, 0, -1, 0)
    room(42, 9, 54, 18, AMBER, 8, 2)
    room(46, 12, 51, 15, TILE, 8)
    room(42, 11, 42, 15, ZINC, 8)
    stair(39, 11, 5, 1, 0, 0)
    room(35, 11, 38, 15, ZINC)
    room(30, 3, 38, 12, TILE, corners=1)
    room(30, 6, 34, 9, PRESSURE)
    room(23, 6, 30, 9, GRATE)
    room(12, 3, 23, 12, TILE, corners=2)
    room(14, 5, 19, 8, PRESSURE)

    for name, cells in (
        ('bunk', ((5,40),(6,44),(10,44),(13,8),(20,10),(22,7))),
        ('planter', ((14,27),(18,35),(28,20),(31,20),(34,21),(32,26),(35,5),(21,5))),
        ('recycler', ((14,33),(19,29),(43,32),(48,31),(49,34),(37,10))),
        ('cistern', ((25,41),(28,41),(31,41),(34,41),(37,44))),
        ('transformer', ((45,10),(48,11),(51,11),(52,15))),
        ('reservoir', ((25,44),(28,45),(33,45),(38,42),(43,42),(46,16),(50,16),(32,10))),
        ('bunk', ((15,11),(18,11))),
    ):
        for c in cells:
            cover[c] = (name, 0)
    for key, action, _ in goals:
        if action == 'use':
            x, z = CENTERS[key]
            cover[x+1, z] = ('console', 0)
    walls = {}
    for x, z in deck:
        for dx, dz in ((1,0),(-1,0),(0,1),(0,-1)):
            c = x+dx,z+dz
            if c in deck:
                continue
            walls[c] = TILE if c[1] < 16 or c[0] < 17 else 'industrial/oxide'
            heights[c] = max(heights.get(c,0), heights[x,z])
    assert cover.keys() <= deck.keys() and not cover.keys() & stairs.keys()
    return CENTERS, deck, walls, cover, (58,50), heights, stairs


def goal_cell(room, centers):
    return centers[room]


def vent_mount(room):
    return {'D': (23,39,0,-1), 'E': (46,36,0,1)}.get(room)


def pressure_wall(cell):
    return False


def stencil(room, metres):
    return None


def room_color(room):
    if room in 'CF':
        return (1, .84, .54), 'amber'
    if room in 'DE':
        return (.45, .79, 1), 'cyan'
    return (.84, .96, .91), 'white'


def shelter_gate(metres, brush):
    x,z = metres((26.5, 7.5))
    # A thin solid lintel and two wall-anchored jambs surround the recessed
    # moving panel. The door descends beneath the supported sill.
    brush(ZINC,x-.26,2.38,z-3.18,x+.26,2.67,z+3.18)
    for dz in (-3.04,3.04):
        brush(AMBER,x-.28,0,z+dz-.045,x+.28,2.38,z+dz+.045)
    door = dict(name='shelter-bulkhead',gate=0,baseMM=0,heightMM=2380,depthMM=220,
                travelMM=[0,-2490,0],durationTicks=1,surface='industrial/oxide')
    return [x,z,1,0,3], door


def art(deck, walls, mouth, metres, box, drum, pipe, ground, stairs, cover):
    # Floor markings split at bus isolation, then meet at the coupler.
    for ink, cells in (
        ('amber', ((20,24),(26,24),(30,24),(34,24),(41,24),(43,25))),
        ('cyan', ((20,34),(20,38),(23,43),(27,43),(31,43),(35,43),(40,43),(44,39),(44,36))),
    ):
        for cell in cells:
            x,z = metres(cell)
            y = ground(cell)
            for dx in (-.43,.43):
                box(ink,x+dx-.045,y+.003,z-.37,x+dx+.045,y+.009,z+.37)
    # Interior glass cassettes line the pressure wall overlooking the ring.
    # Their thin frames do not project into the tactical lane.
    for cell in ((27,19),(34,19),(27,27),(30,27),(33,27)):
        x,z = metres(cell)
        direction = -1 if cell[1]<22 else 1
        z += direction*.70
        y = ground(cell)
        box('steel',x-.67,y+1.01,z-.06,x+.67,y+2.10,z+.06)
        box('black',x-.61,y+1.08,z-.09,x+.61,y+2.03,z+.09)
        for dx in (-.31,.31):
            box('petrol',x+dx-.27,y+1.17,z-.105,x+dx+.27,y+1.94,z+.105)
        box('brass',x-.69,y+1.01,z-.113,x+.69,y+1.08,z+.113)
    # Recessed bus strips lead to reserve power without spanning a tread.
    x,z = metres(CENTERS['F'])
    y = ground(CENTERS['F'])
    for dx in (-1.9,1.9):
        box('black',x+dx-.14,y+.002,z-3.8,x+dx+.14,y+.006,z+1.1)
        for k in (-.06,.06):
            box('brass',x+dx+k-.019,y+.006,z-3.72,x+dx+k+.019,y+.014,z+1.0)
    # Segmented markers stop before each change of pitch. Position them
    # on actual landing brushes so the first riser remains easy to read.
    for cell,dx,dz in (((21,24),0,1),((40,24),0,1),((47,22),1,0),((38,13),0,1)):
        x,z = metres(cell)
        y = ground(cell)
        for k in (-1.30,-.65,0,.65,1.30):
            X,Z=x+k*dx,z+k*dz
            box('black',X-.18,y+.002,Z-.18,X+.18,y+.007,Z+.18)
            box('amber',X-.11,y+.007,Z-.11,X+.11,y+.015,Z+.11)
    # The refuge has a clear central landing. Two small lamps on the
    # corridor wall and floor edge strips lead toward that protected area.
    for cell in ((14,9),(20,9)):
        x,z = metres(cell)
        box('black',x-.09,.002,z-.58,x+.09,.007,z+.57)
        box('teal',x-.042,.007,z-.55,x+.042,.014,z+.54)
    x,z = metres((24,6))
    for dx in (-.43,.43):
        box('steel',x+dx-.16,1.58,z-.75,x+dx+.16,2.01,z-.61)
        box('teal',x+dx-.11,1.64,z-.61,x+dx+.11,1.94,z-.59)
    for cell,(kind,_) in cover.items():
        if kind not in HEIGHTS:
            continue
        x,z = metres(cell)
        y = ground(cell)
        top = y+HEIGHTS[kind]
        if kind == 'planter':
            box('iron',x-.67,y,z-.59,x+.67,y+.19,z+.59)
            box('habitat-glaze',x-.70,y+.19,z-.65,x+.70,top-.10,z+.65)
            box('silver',x-.70,top-.10,z-.65,x+.70,top-.06,z+.65)
            box('black',x-.62,top-.06,z-.57,x+.62,top-.035,z+.57)
            for dx in (-.43,-.14,.14,.43):
                base = (x+dx,top-.035,z)
                for i in range(5):
                    a = tau*i/5
                    tip = (x+dx+.10*cos(a),top+.075,z+.28*sin(a))
                    pipe('habitat-stem',base,tip,.012)
                    pipe('habitat-foliage',tip,(tip[0]+.10*cos(a),tip[1]+.065,tip[2]+.15*sin(a)),.044)
        elif kind == 'cistern':
            drum('iron',x,z,y,y+.16,.69)
            drum('petrol',x,z,y+.16,top-.18,.61)
            drum('silver',x,z,top-.18,top,.64)
            for dx in (-.35,.35):
                pipe('brass',(x+dx,y+.20,z+.45),(x+dx,y+1.93,z+.45),.09)
                pipe('petrol',(x+dx,y+.27,z+.50),(x+dx,y+.27,z+.68),.077)
            for h in (.28,.95,1.63):
                drum('silver',x,z,y+h,y+h+.09,.644)
        elif kind == 'transformer':
            box('iron',x-.69,y,z-.67,x+.69,y+.24,z+.67)
            box('ochre',x-.60,y+.24,z-.55,x+.60,top-.24,z+.55)
            box('iron',x-.62,top-.24,z-.57,x+.62,top-.16,z+.57)
            for dx in (-.40,0,.40):
                box('black',x+dx-.09,y+.32,z+.55,x+dx+.09,top-.33,z+.66)
                drum('steel',x+dx,z,top-.16,top-.05,.11)
                drum('white',x+dx,z,top-.05,top,.072)
            for dz in (-.36,.36):
                pipe('brass',(x-.64,y+.34,z+dz),(x-.64,top-.27,z+dz),.055)
                pipe('brass',(x+.64,y+.34,z+dz),(x+.64,top-.27,z+dz),.055)
            box('amber',x-.37,y+1.40,z+.668,x+.37,y+1.48,z+.688)
        elif kind == 'recycler':
            box('iron',x-.63,y,z-.65,x+.63,top,z+.65)
            for dx in (-.32,.32):
                drum('steel',x+dx,z,top-.15,top+.01,.23)
                box('teal',x+dx-.20,top-.50,z+.65,x+dx+.20,top-.36,z+.68)
        elif kind == 'bunk':
            box('steel',x-.62,y,z-.61,x-.49,top,z+.61)
            box('steel',x+.49,y,z-.61,x+.62,top,z+.61)
            box('teal',x-.48,top-.19,z-.60,x+.48,top,z+.60)
            box('white',x-.43,top,z-.54,x+.43,top+.018,z-.34)
        else:
            box('iron',x-.68,y,z-.62,x+.68,y+.14,z+.62)
            box('petrol',x-.65,y+.14,z-.59,x+.65,top,z+.59)
            box('silver',x-.55,top-.11,z-.64,x+.55,top-.06,z-.59)


def local_lights(metres, box, q3, ground, deck, stairs):
    lights = []
    # The southern service wall guides the crew around the tank island.
    # Each source sits immediately inside the lens of a bolted fixture.
    for cell in ((25,46),(35,46)):
        x,z = metres(cell)
        box('steel',x-.61,1.88,z+.53,x+.61,2.13,z+.75)
        box('teal',x-.51,1.91,z+.48,x+.51,2.09,z+.53)
        lights.append(dict(origin=q3((x,2.0,z+.41)),radius=8,intensity=325,color=(.53,.81,1)))
    return lights
