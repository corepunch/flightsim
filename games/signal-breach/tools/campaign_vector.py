"""Original 08 navigation interchange and transmitter plant."""
from itertools import product
from math import cos, sin, tau

from campaign_architecture import floor, shell

CENTERS = {
    'A': (8, 48), 'B': (10, 34), 'C': (11, 20), 'D': (22, 9),
    'E': (43, 9), 'F': (50, 26), 'G': (40, 42), 'H': (24, 48), 'I': (27, 24),
}
STENCILS = {
    room: ('vector-' + name, label, (.82, .93, .95))
    for room, name, label in (
        ('A', 'courier', 'COURIER DOCK'), ('B', 'decoder', 'VECTOR DECODER'),
        ('C', 'calibration', 'CALIBRATION SPINE'), ('D', 'relay', 'RELAY LOFT'),
        ('E', 'power', 'AMPLIFIER CONTROL'), ('F', 'array', 'ANTENNA ROTUNDA'),
        ('G', 'alignment', 'LIFT TRANSFER'), ('H', 'escape', 'SERVICE LIFT'),
    )
}
HEIGHTS = {'vector-bank': 1.94, 'vector-dish': 2.12, 'vector-buffer': .84, 'vector-bench': .84, 'vector-bearing': 1.10, 'vector-scope': 1.12, 'vector-amplifier': 2.06, 'vector-capstan': .84, 'vector-calibrator': 1.16, 'vector-junction': .84, 'vector-liftguide': 2.34}
TALL = frozenset(('vector-bank', 'vector-dish', 'vector-amplifier', 'vector-liftguide'))


def design(goals):
    deck, cover, heights, stairs = {}, {}, {}, {}
    dimensions = (60, 55)
    alloy, tile, grate = 'industrial/zinc', 'industrial/ceramic', 'industrial/grate'

    def room(x, z, end_x, end_z, material, height=0, chamfer=False):
        for i, j in product(range(x, end_x + 1), range(z, end_z + 1)):
            if chamfer and (i in (x, end_x)) and (j in (z, end_z)):
                continue
            deck[i, j] = material
            heights[i, j] = height

    def fit(x, z, end_x, end_z, key):
        for i, j in product(range(x, end_x + 1), range(z, end_z + 1)):
            cover[i, j] = (key, 0)

    room(4, 44, 13, 51, alloy, chamfer=True)
    room(7, 45, 9, 50, 'andromeda-floor/pressure')
    room(7, 39, 10, 43, grate)
    room(4, 29, 16, 38, tile, chamfer=True)
    room(6, 32, 11, 35, 'andromeda-floor/pressure')
    room(8, 25, 12, 28, grate)
    room(5, 15, 17, 24, alloy, chamfer=True)
    room(9, 17, 13, 22, 'industrial/foundry')
    room(11, 9, 15, 15, grate)
    room(16, 7, 21, 12, alloy)
    room(19, 4, 29, 14, 'industrial/foundry', chamfer=True)
    # A real upper amplifier gallery reached on two sides. Each intermediate
    # cell consists of actual stepped treads from the shared floor cooker.
    room(30, 7, 35, 11, grate)
    for x, height in ((35, 2), (36, 4), (37, 6)):
        room(x, 7, x, 11, alloy, height)
        for z in range(7, 12):
            stairs[x, z] = (1, 0)
    room(38, 4, 51, 15, tile, 8, True)
    room(43, 7, 46, 11, 'industrial/foundry', 8)
    for z, height in ((16, 6), (17, 4), (18, 2)):
        room(46, z, 50, z, alloy, height)
        for x in range(46, 51):
            stairs[x, z] = (0, -1)
    room(46, 19, 50, 20, grate)
    # The array turns about a raised base. Clear the Lantern
    # before the crew crosses to the alignment console.
    room(41, 20, 55, 33, 'industrial/foundry', chamfer=True)
    for x, z in product(range(41, 56), range(20, 34)):
        if min(x - 41, 55 - x) + min(z - 20, 33 - z) < 3:
            deck.pop((x, z), None)
            heights.pop((x, z), None)
    # A machined circular footing and surrounding lighter service apron.
    for x, z in tuple(deck):
        if 41 <= x <= 55 and 20 <= z <= 33:
            radius = (x - 52)**2 + (z - 26)**2
            if radius <= 4:
                deck[x, z] = alloy
            elif 5 <= radius <= 11:
                deck[x, z] = 'andromeda-floor/pressure'
    room(43, 34, 48, 37, grate)
    room(34, 38, 48, 46, tile, chamfer=True)
    room(37, 40, 43, 43, 'andromeda-floor/pressure')
    room(26, 44, 33, 48, grate)
    room(19, 45, 28, 51, alloy, chamfer=True)
    # The service lift car sits flush between its two fixed guide uprights.
    room(23, 47, 25, 50, 'andromeda-floor/pressure')
    # A low instrument service aisle links the western and eastern halves.
    # It provides cover and a flank to the array without bypassing a goal.
    room(18, 19, 25, 22, grate)
    room(24, 19, 32, 29, alloy, chamfer=True)
    room(28, 27, 34, 30, grate)
    room(33, 27, 42, 30, grate)
    room(24, 15, 27, 19, grate)
    room(27, 30, 30, 44, grate)

    for x, z in ((5, 46), (12, 49), (5, 22), (15, 16), (20, 5), (28, 12),
                 (39, 6), (49, 7), (26, 20), (31, 24), (53, 24), (52, 31),
                 (35, 40), (46, 44), (21, 49)):
        fit(x, z, x, z, 'vector-bank')
    for x, z in ((9, 30), (13, 35), (8, 17), (20, 12), (47, 13),
                 (25, 26), (35, 28), (44, 23), (46, 29), (43, 40), (38, 44)):
        fit(x, z, x, z, 'vector-bench')
    for x, z in ((6, 43), (16, 33), (25, 8), (44, 5), (42, 31), (39, 41), (22, 47)):
        if (x, z) in deck:
            fit(x, z, x, z, 'vector-buffer')
    fit(39, 39, 42, 39, 'vector-junction')
    fit(11, 17, 11, 18, 'vector-calibrator')
    fit(11, 22, 11, 23, 'vector-calibrator')
    fit(6, 50, 6, 50, 'vector-capstan')
    fit(11, 50, 11, 50, 'vector-capstan')
    fit(7, 33, 7, 35, 'vector-scope')
    fit(46, 7, 46, 9, 'vector-amplifier')
    fit(52, 26, 52, 26, 'vector-dish')
    for x, z in ((52, 28), (54, 26), (52, 24)):
        fit(x, z, x, z, 'vector-bearing')
    fit(22, 50, 22, 50, 'vector-liftguide')
    fit(26, 50, 26, 50, 'vector-liftguide')
    for room_key, action, _ in goals:
        if action == 'use':
            x, z = CENTERS[room_key]
            fit(x + 1, z, x + 1, z, 'console')
    walls = {}
    for x, z in deck:
        for dx, dz in ((1, 0), (-1, 0), (0, 1), (0, -1)):
            cell = (x + dx, z + dz)
            if cell in deck:
                continue
            cx, cz = cell
            walls[cell] = tile if cx > 33 and cz < 17 else 'industrial/oxide'
            heights[cell] = max(heights.get(cell, 0), heights[x, z])
    assert cover.keys() <= deck.keys() and not cover.keys() & stairs.keys()
    return CENTERS, deck, walls, cover, dimensions, heights, stairs


def goal_cell(room, centers):
    return centers[room]


def titan_anchor(centers):
    return 48, 23


def pressure_wall(cell):
    return False


def stencil(room, metres):
    return None


def room_color(room):
    if room in 'BEI':
        return (.56, .87, 1), 'cyan'
    if room in 'DFG':
        return (1, .77, .44), 'amber'
    return (.82, .92, 1), 'white'


def art(deck, walls, mouth, metres, box, drum, pipe, ground, stairs, cover):
    # The two unlit spokes read as separate conduits outside the lift lane.
    x, z = metres(CENTERS['H'])
    for dx in (-2.32, 2.32):
        box('black', x+dx-.09,.002,z-1.42,x+dx+.09,.006,z+3.68)
        box('silver', x+dx-.04,.006,z-1.42,x+dx+.04,.012,z+3.68)
    box('teal', x-1.68,.005,z+3.48,x+1.68,.015,z+3.58)
    for dx in (-3, 3):
        q = x+dx
        box('iron', q-.54,0,z+2.55,q+.54,.21,z+3.45)
        box('amber', q-.26,.22,z+2.84,q+.26,.25,z+3.16)
    for (cell, (kind, _)) in cover.items():
        if kind not in HEIGHTS:
            continue
        x, z = metres(cell)
        y = ground(cell)
        top = y + HEIGHTS[kind]
        if kind == 'vector-dish':
            drum('steel', x, z, y, y + .24, .69)
            drum('iron', x, z, y + .24, y + .72, .29)
            for radius, bottom, upper in ((.35, .72, .87), (.48, .87, 1.01),
                                          (.60, 1.01, 1.15), (.70, 1.15, 1.30)):
                drum('silver', x, z, y + bottom, y + upper, radius)
            for i in range(4):
                angle = tau*i/4
                pipe('steel', (x+.56*cos(angle), y+1.23, z+.56*sin(angle)), (x,y+1.83,z), .053)
            drum('cyan', x, z, y+1.83, y+1.98, .13)
        elif kind == 'vector-bank':
            box('iron', x-.66,y+.03,z-.68,x+.66,top-.10,z+.68)
            box('silver', x-.65,top-.10,z-.66,x+.65,top,z+.66)
            for row in range(4):
                a = y+.33+row*.36
                box('teal', x-.55,a,z+.68,x+.55,a+.27,z+.715)
                for col in range(3):
                    u = x-.40+col*.36
                    box('cyan', u,a+.12,z+.715,u+.13,a+.16,z+.722)
        elif kind == 'vector-liftguide':
            box('iron',x-.61,y+.03,z-.64,x+.61,y+.19,z+.64)
            for dx in (-.41,.41):
                box('steel',x+dx-.09,y+.19,z-.36,x+dx+.09,top,z+.36)
                box('silver',x+dx-.046,y+.23,z-.40,x+dx+.046,top-.12,z-.36)
            for a in (.28,1.02,1.78):
                box('black',x-.52,y+a,z-.43,x+.52,y+a+.12,z+.47)
            box('ochre',x-.63,top-.14,z-.49,x+.63,top,z+.49)
            box('teal',x-.25,top-.115,z-.53,x+.25,top-.045,z-.49)
        elif kind == 'vector-junction':
            box('iron',x-.67,y+.03,z-.53,x+.67,y+.24,z+.53)
            box('petrol',x-.65,y+.24,z-.55,x+.65,top-.10,z+.55)
            box('silver',x-.715,top-.10,z-.61,x+.715,top,z+.61)
            box('black',x-.60,top,z-.44,x+.60,top+.015,z+.44)
            box('teal',x-.39,top+.015,z+.28,x+.39,top+.024,z+.34)
            for dx in (-.38,0,.38):
                drum('amber',x+dx,z-.18,top+.015,top+.038,.073)
        elif kind == 'vector-calibrator':
            box('iron',x-.67,y+.03,z-.68,x+.67,y+.19,z+.68)
            drum('petrol',x,z,y+.19,top-.24,.52)
            drum('ochre',x,z,top-.24,top,.64)
            for dx in (-.43,.43):
                box('steel',x+dx-.09,y+.20,z-.47,x+dx+.09,top-.26,z+.47)
            box('white',x-.14,top,z-.14,x+.14,top+.035,z+.14)
        elif kind == 'vector-capstan':
            drum('steel',x,z,y,y+.12,.66)
            drum('ochre',x,z,y+.12,top-.12,.50)
            drum('iron',x,z,top-.12,top,.59)
            for dx in (-.38,.38):
                pipe('silver',(x+dx,y+.20,z-.36),(x+dx,top-.12,z+.36),.045)
        elif kind == 'vector-amplifier':
            box('iron',x-.61,y+.03,z-.68,x+.61,y+.26,z+.68)
            box('black',x-.52,y+.26,z-.57,x+.52,top-.12,z+.57)
            for dx in (-.43,-.14,.14,.43):
                box('silver',x+dx-.06,y+.29,z-.63,x+dx+.06,top-.18,z+.63)
            for dz in (-.43,.43):
                pipe('ochre',(x-.55,y+.36,z+dz),(x-.55,top-.12,z+dz),.08)
            box('steel',x-.62,top-.12,z-.68,x+.62,top,z+.68)
            box('amber',x-.65,y+1.43,z-.24,x-.62,y+1.57,z+.24)
        elif kind == 'vector-scope':
            box('iron',x-.67,y+.03,z-.67,x+.67,y+.22,z+.67)
            box('petrol',x-.62,y+.22,z-.67,x+.62,y+.86,z+.67)
            box('silver',x-.70,y+.86,z-.71,x+.70,top,z+.71)
            box('black',x-.57,top,z-.56,x+.57,top+.018,z+.56)
            for dx in (-.38,-.13,.13,.38):
                drum('cyan',x+dx,z,top+.018,top+.025,.067)
            pipe('teal',(x-.5,top+.025,z+.32),(x+.5,top+.025,z+.32),.018)
        elif kind == 'vector-bearing':
            drum('iron',x,z,y,y+.22,.66)
            drum('petrol',x,z,y+.22,y+.96,.50)
            drum('silver',x,z,y+.96,top,.60)
            for dx in (-.38,.38):
                box('ochre',x+dx-.11,y+.30,z-.44,x+dx+.11,y+.71,z-.37)
        elif kind == 'vector-bench':
            for dx in (-.48, .48):
                box('iron', x+dx-.09,y,z-.51,x+dx+.09,top-.12,z+.51)
            box('petrol', x-.70,top-.12,z-.62,x+.70,top,z+.62)
            box('white', x-.43,top,z+.19,x+.43,top+.012,z+.43)
        else:
            box('iron', x-.65,y,z-.65,x+.65,top-.16,z+.65)
            box('ochre', x-.70,top-.16,z-.70,x+.70,top,z+.70)
    # Segmented courier docking collar is fitted to the terminal wall.
    x, z = metres((8, 51))
    for k in range(8):
        a,b = tau*k/8, tau*(k+1)/8
        pipe('steel', (x+1.20*cos(a),1.35+.91*sin(a),z+.69),
             (x+1.20*cos(b),1.35+.91*sin(b),z+.69),.10)
    box('teal',x-.76,.004,z+.22,x+.76,.014,z+.34)
    for dx in (-1.36,1.36):
        box('black',x+dx-.09,.02,z+.63,x+dx+.09,2.4,z+.74)
        box('cyan',x+dx-.035,.27,z+.605,x+dx+.035,1.92,z+.623)
    # Real mounted task lights serve the long parallel service route.
    for cell in ((30, 34), (30, 40)):
        x, z = metres(cell)
        x += .75
        box('steel', x-.11,2.1,z-.78,x+.09,2.38,z+.78)
        box('teal', x-.13,2.18,z-.65,x-.11,2.27,z+.65)
    # Transit egress markings meet the floor in short, separated bands.
    for cell in ((29, 33), (29, 38), (31, 46), (36, 44), (42, 42)):
        if cell in cover:
            continue
        x, z = metres(cell)
        y = ground(cell)
        for dx in (-.43,.43):
            box('teal',x+dx-.034,y+.003,z-.53,x+dx+.034,y+.009,z+.53)



def local_lights(metres, box, q3, ground, deck, stairs):
    lights = []
    for cell in ((14, 33), (28, 9), (47, 8), (52, 26), (41, 43), (25, 46), (29, 34), (29, 40)):
        x, z = metres(cell)
        y = ground(cell)
        # Motivated by the adjacent luminous instrument and wall fittings.
        lights.append(dict(origin=q3((x, y+1.8, z)), radius=8, intensity=280,
                           color=(.71, .86, 1)))
    return lights
