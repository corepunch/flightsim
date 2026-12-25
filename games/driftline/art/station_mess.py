"""Freeport mess fit-out: wash, hot line, serving and tray return.

Use the existing public mess, two entrances and steward working aisle.
Counter surfaces, openings, storage structure and practical lamps are solid
BSP. Small equipment and visible appliance hardware use separate models.
"""
from station_architecture import section
from station_program import METAL, STEEL, CERAM, WHITE, AMBER, fixture

DARK='masonry/basalt'; CAST='industrial/foundry'; GRATE='industrial/grate'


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
    # The drain, rounded faucet, cabinet fronts and dish cradle are separate
    # fitted model assemblies. The basin, counter, rear supply and lamp remain BSP.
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
    # Separate oven facing and two proper lidded stock pots, supported by
    # the real dark induction worktop. Preserve the independently baked lens.
    fixture(w,AMBER,(5.42,.755,z-.28),(5.48,.817,z+.28))
    w.box(DARK,(5.55,.99,z-.78),(6.83,1.05,z+.78))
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
    # The shelf, canopy and posts remain physical; meal trays, mug stacks,
    # and the existing separate beverage urn are configured model instances.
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
    # Original chiller structural case (including tapered top) and its real
    # readiness lens stay; separate removable door, seal, latch and motor grille.
    fixture(w,AMBER,(6.98,2.28,z0+.31),(7.04,2.36,z1-.31))
    # Each outer face has one material owner. Cut the boards to the inside
    # faces of the uprights, keeping the complete physical pantry envelope.
    # Extending them into the posts leaves coplanar zinc and oxide end faces.
    left, right, half_post = 32.47, 33.23, .065
    for z in (left, right):
        w.box(STEEL,(7.05,0,z-half_post),(8.61,1.98,z+half_post))
    for y in (.22,.84,1.52):
        w.box(METAL,(7.05,y,left+half_post),(8.61,y+.09,right-half_post))
    # Pantry contents are independent utensils and sealed meal storage props.


def dining_furniture(w):
    # Standard Q3 invisible SOLID collision proxy; unlike playerclip it also
    # preserves the original camera/world hit contents. Every bound below is
    # the exact pre-existing physical dining brush. The visible faces are
    # separately authored, detailed model elements, not coincident BSP cubes.
    for x,z in ((-5.65,29),(-5.65,32.8),(-1.5,29),(-1.5,32.8)):
        w.clip((x-.12,0,z-.53),(x+.12,.73,z+.53),'solidclip')
        w.clip((x-.78,.73,z-.9),(x+.78,.82,z+.9),'solidclip')
        w.place('MessTable',(x,0,z))
        for side in (-1,1):
            sx=x+side*1.14
            w.clip((sx-.21,.19,z-.75),(sx+.21,.47,z+.75),'solidclip')
            w.clip((sx-.18,.43,z-.74),(sx+.18,.53,z+.74),'solidclip')
            w.clip((sx-.1,0,z-.13),(sx+.1,.21,z+.13),'solidclip')
            w.place('MessBench',(sx,0,z))


def dining(w):
    # Table settings are actual separate reusable models on the original
    # physical table surfaces; two tables are left clear for the next shift.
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
    # The separate return-slot fascia and operating label do not fill its opening.


def fit_out(w):
    if w.name!='freeport':raise ValueError('mess fit-out belongs to the existing Freeport galley')
    wash(w);hot_line(w);serving(w);stores(w);dining(w)
