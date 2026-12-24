"""Freeport mess fit-out: wash, hot line, serving and tray return.

Use the existing public mess, two entrances and steward working aisle. All
counter surfaces, openings, storage and practical lamps are authored solid
BSP geometry, not painted-on furniture or new gameplay terminals.
"""
from station_architecture import section
from station_program import METAL, STEEL, CERAM, EDGE, WHITE, AMBER, fixture, vessel

DARK='masonry/basalt'; CAST='industrial/foundry'; GRATE='industrial/grate'; OCHRE='industrial/ochre'


def tray(w,x,y,z,turned=False,filled=False):
    """One stackable mess tray with real rim and optional lidded ration cup."""
    hx,hz=(.24,.17) if turned else (.17,.24)
    w.box(DARK,(x-hx,y,z-hz),(x+hx,y+.06,z+hz))
    for dx in (-hx+.027,hx-.027):
        w.box(METAL,(x+dx-.027,y+.06,z-hz),(x+dx+.027,y+.112,z+hz))
    for dz in (-hz+.027,hz-.027):
        w.box(METAL,(x-hx+.054,y+.06,z+dz-.027),(x+hx-.054,y+.112,z+dz+.027))
    if filled:
        vessel(w,x,z,y+.06,y+.123,.107,CERAM)
        vessel(w,x,z,y+.12,y+.17,.103,OCHRE)


def cup(w,x,y,z,role=CERAM):
    # Raised dark drinking cap and broader collar on a sealed crew cup.
    vessel(w,x,z,y,y+.14,.090,role)
    vessel(w,x,z,y+.12,y+.17,.096,role)
    vessel(w,x,z,y+.166,y+.210,.065,DARK)


def service_lens(w,x0,x1,y,z,length):
    w.box(DARK,(x0-.05,y+.04,z-length/2-.06),(x1+.05,y+.16,z+length/2+.06))
    fixture(w,WHITE,(x0,y,z-length/2),(x1,y+.09,z+length/2))


def wash(w,z=28):
    # Countertop is really broken into four pieces around a recessed basin.
    # It is a sink 23cm deep rather than a black texture on a solid slab.
    x0,x1,z0,z1=5.60,6.32,z-.51,z+.51
    w.box(STEEL,(5.5,0,z-.85),(8.64,.65,z+.85))
    for a,b,c,d in ((5.5,x0,z-.85,z+.85),(x1,8.64,z-.85,z+.85),
                    (x0,x1,z-.85,z0),(x0,x1,z1,z+.85)):
        w.box(STEEL,(a,.65,c),(b,.85,d))
    for a,b,c,d in ((5.28,x0,z-.94,z+.94),(x1,8.68,z-.94,z+.94),
                    (x0,x1,z-.94,z0),(x0,x1,z1,z+.94)):
        w.box(CAST,(a,.85,c),(b,.99,d))
    w.box(DARK,(x0,.70,z0),(x1,.76,z1))
    for x in (x0,x1-.055):w.box(CERAM,(x,.76,z0),(x+.055,.99,z1))
    for zz in (z0,z1-.055):w.box(CERAM,(x0+.055,.76,zz),(x1-.055,.99,zz+.055))
    vessel(w,6.,z,.76,.81,.085,METAL)
    vessel(w,6.,z,.805,.85,.047,DARK)
    # Faucet ends over the actual cavity, its base supported behind the sink.
    w.box(METAL,(6.36,.99,z+.14),(6.46,1.53,z+.26))
    w.box(METAL,(6.02,1.44,z+.14),(6.46,1.54,z+.26))
    w.box(METAL,(6.02,1.36,z+.14),(6.12,1.46,z+.26))
    # Distinct service cabinet face, kick plate and dish rack with real plates.
    w.box(DARK,(5.44,.10,z-.74),(5.51,.23,z+.74))
    for zz in (z-.43,z+.43):
        w.box(CERAM,(5.45,.29,zz-.31),(5.51,.69,zz+.31))
        w.box(DARK,(5.39,.56,zz-.16),(5.46,.63,zz+.16))
    w.box(METAL,(6.54,.99,z-.66),(7.20,1.07,z+.61))
    for zz in (z-.61,z+.56):w.box(METAL,(6.56,1.07,zz-.045),(7.16,1.36,zz+.045))
    for zz in (z-.36,z-.03,z+.30):
        # Vertical plate silhouettes in a clean drying cradle.
        section(w,[(6.63,1.08),(6.91,1.08),(7.07,1.24),(6.91,1.43),(6.63,1.43),(6.49,1.24)],zz-.045,zz+.045,CERAM)
    # Narrow neutral wash lamp, no giant repeated orange fascia. Rear pipe
    # drops connect the supply/return manifold to the real wall/ceiling.
    w.box(STEEL,(6.0,2.13,z-.91),(8.58,2.38,z+.91))
    service_lens(w,6.06,6.32,2.055,z,1.33)
    for zz in (z-.38,z+.39):
        w.box(METAL,(8.18,1.05,zz-.085),(8.35,5.25,zz+.085))
        w.box(METAL,(7.84,1.08,zz-.085),(8.35,1.25,zz+.085))
        for yy in (1.36,2.53,4.3):w.box(CAST,(8.12,yy,zz-.14),(8.41,yy+.15,zz+.14))


def hot_line(w,z=31.25):
    w.box(STEEL,(5.5,0,z-.85),(8.64,.85,z+.85));w.box(CAST,(5.28,.85,z-.94),(8.68,.99,z+.94))
    # Double oven: real door returns, low kick plate, handles and small control.
    w.box(DARK,(5.44,.10,z-.76),(5.51,.21,z+.76))
    for zz in (z-.43,z+.43):
        w.box(DARK,(5.43,.27,zz-.35),(5.51,.72,zz+.35))
        w.box(METAL,(5.38,.29,zz-.31),(5.46,.66,zz+.31))
        w.box(DARK,(5.31,.58,zz-.23),(5.41,.655,zz+.23))
    fixture(w,AMBER,(5.42,.755,z-.28),(5.48,.817,z+.28))
    w.box(DARK,(5.55,.99,z-.78),(6.83,1.05,z+.78))
    for q in (-.43,.43):
        # Raised induction ring and two lidded pots; handles visible at the side.
        vessel(w,6.20,z+q,1.035,1.09,.39,CAST)
        vessel(w,6.20,z+q,1.085,1.48,.34,METAL)
        vessel(w,6.20,z+q,1.48,1.54,.37,CAST)
        w.box(DARK,(6.15,1.54,z+q-.12),(6.25,1.63,z+q+.12))
        for side in (-1,1):
            sx=6.20+side*.36;w.box(DARK,(sx-.07,1.31,z+q-.11),(sx+.07,1.39,z+q+.11))
    # A heavy angled extraction hood, real tapered side silhouette and grille.
    section(w,[(5.82,2.14),(8.60,2.14),(8.60,2.83),(6.36,2.83),(5.82,2.57)],z-.98,z+.98,STEEL)
    w.box(GRATE,(5.96,2.095,z-.89),(6.63,2.18,z+.89))
    service_lens(w,6.14,6.34,2.025,z,1.37)
    w.box(DARK,(5.76,2.28,z-.68),(5.85,2.46,z+.68))
    fixture(w,'andromeda-lamp/amber',(5.72,2.33,z-.55),(5.79,2.41,z+.55))
    w.box(METAL,(7.91,2.83,z-.32),(8.45,5.25,z+.32))


def serving(w,z=34.4):
    # Open shelf base rather than a third opaque counter block; actual side
    # supports and backed ledges hold the clean tray stacks.
    for zz in (z-.85,z+.69):w.box(STEEL,(5.5,0,zz),(8.64,.85,zz+.16))
    w.box(STEEL,(8.40,0,z-.85),(8.64,.85,z+.85))
    w.box(METAL,(5.63,.32,z-.69),(8.42,.40,z+.69))
    w.box(CAST,(5.28,.85,z-.94),(8.68,.99,z+.94))
    for q in (-.70,.70):w.box(METAL,(6.10,.99,z+q-.045),(6.20,1.79,z+q+.045))
    for y in (1.37,1.70):w.box(METAL,(5.75,y,z-.75),(6.47,y+.07,z+.75))
    # Stacked empty trays, sealed ration dishes and cups only where supported.
    for zz in (z-.43,z+.16):
        w.box(DARK,(5.78,.40,zz-.22),(6.26,.51,zz+.22))
        tray(w,6.03,.51,zz,turned=True)
    for zz in (z-.48,z,z+.48):tray(w,6.05,1.44,zz,turned=False,filled=(zz>z))
    for zz in (z-.44,z-.12,z+.31):cup(w,6.15,1.77,zz)
    # Counter-height beverage urn, recessed lever and drip base.
    w.box(DARK,(6.81,.99,z-.62),(7.39,1.08,z-.04))
    vessel(w,7.10,z-.33,1.08,1.65,.24,CERAM)
    vessel(w,7.10,z-.33,1.65,1.73,.27,METAL)
    w.box(METAL,(6.78,1.24,z-.37),(6.92,1.32,z-.28))
    w.box(DARK,(6.73,1.16,z-.37),(6.81,1.30,z-.28))
    # Lightweight open serving canopy with one localized pale lens and small
    # warm readiness indicator. Different scale/silhouette from the cook hood.
    w.box(STEEL,(5.72,2.17,z-.92),(8.61,2.42,z+.92))
    service_lens(w,5.96,6.18,2.10,z,1.31)
    fixture(w,AMBER,(5.67,2.235,z-.53),(5.73,2.335,z+.53))
    for q in (-.66,.66):w.box(METAL,(8.28,2.42,z+q-.085),(8.45,5.25,z+q+.085))


def stores(w):
    # Actual storage slots BETWEEN the stations, behind the public queue.
    # A chilled cabinet and open pantry establish a supply path to the hot line.
    z0,z1=29.03,30.19
    section(w,[(7.06,0),(8.60,0),(8.60,2.5),(7.23,2.5),(7.06,2.29)],z0,z1,STEEL)
    w.box(DARK,(7.00,.24,z0+.08),(7.08,2.16,z1-.08))
    w.box(CERAM,(6.96,.29,z0+.14),(7.03,2.08,z1-.14))
    w.box(METAL,(6.85,1.08,z1-.27),(6.98,1.49,z1-.18))
    w.box(GRATE,(6.99,.07,z0+.18),(7.08,.22,z1-.18))
    fixture(w,AMBER,(6.98,2.28,z0+.31),(7.04,2.36,z1-.31))
    for zz in (32.47,33.23):
        w.box(STEEL,(7.05,0,zz-.065),(8.61,1.98,zz+.065))
    for y in (.22,.84,1.52):w.box(METAL,(7.05,y,32.47),(8.61,y+.09,33.23))
    for y,z,role in ((.31,32.84,OCHRE),(.93,32.82,CERAM),(1.61,32.84,STEEL)):
        w.box(role,(7.18,y,z-.25),(8.18,y+.36,z+.25))
        w.box(DARK,(7.13,y+.22,z-.13),(7.20,y+.29,z+.13))


def dining(w):
    # Do not repeat furniture. One occupied meal setting and one shared drink
    # station, two neutral tables available for the next shift.
    tray(w,-6.02,.82,32.54,turned=True,filled=True);cup(w,-6.01,.82,33.18)
    tray(w,-5.30,.82,32.96,turned=True,filled=False);cup(w,-5.25,.82,32.42,OCHRE)
    tray(w,-1.84,.82,28.76,turned=True,filled=False)
    vessel(w,-1.22,29.24,.82,1.14,.135,CERAM);vessel(w,-1.22,29.24,1.14,1.20,.145,METAL)
    cup(w,-1.06,.82,28.70)
    # One low-hanging, supported warm table pool. Leave most floor and aisle
    # in the existing cool-neutral shadow rather than a room-filling lamp.
    x,z=-5.65,32.80
    for dx in (-.67,.67):w.box(STEEL,(x+dx-.075,3.98,z-.075),(x+dx+.075,5.25,z+.075))
    w.box(STEEL,(x-.86,3.77,z-.24),(x+.86,4.,z+.24))
    fixture(w,AMBER,(x-.74,3.70,z-.15),(x+.74,3.82,z+.15))
    # A real tray return slot in the existing rear low utility trunk. Tall
    # portions stay within its existing footprint, not in the dining aisle.
    w.box(METAL,(-8.66,.08,34.9),(1.6,.57,35.65))
    w.box(STEEL,(.24,.57,34.90),(1.52,.98,35.65))
    for xx in (.24,1.39):w.box(STEEL,(xx,.98,34.90),(xx+.13,1.39,35.65))
    w.box(DARK,(.37,.98,35.46),(1.39,1.39,35.65))
    w.box(METAL,(.24,1.39,34.89),(1.52,1.52,35.65))
    fixture(w,AMBER,(.63,1.435,34.84),(1.14,1.505,34.91))
    for xx in (.48,1.12):
        w.box(DARK,(xx-.14,.68,34.845),(xx+.14,.86,34.91))
        w.box(METAL,(xx-.08,.77,34.80),(xx+.08,.82,34.86))


def fit_out(w):
    if w.name!='freeport':raise ValueError('mess fit-out belongs to the existing Freeport galley')
    wash(w);hot_line(w);serving(w);stores(w);dining(w)
