"""Installed freight receiving equipment at Drift's first cargo hall.

Station-local metres: the intake line occupies the south service strip, not
its pedestrian aisle. The pallets, rack, roller bed, gantry, scan head and
its power/services form one process. Everything is authored solid geometry;
all lamps are actual emissive surfaces using the shared clean material kit.
"""
from math import hypot
from station_architecture import section
from station_program import duct, fixture

STEEL = 'industrial/oxide'
ZINC = 'industrial/zinc'
DARK = 'masonry/basalt'
CAST = 'industrial/foundry'
OCHRE = 'industrial/ochre'
HAZARD = 'industrial/hazard'
GRATE = 'industrial/grate'
TRIM = 'andromeda-trim/edge'
AMBER = 'andromeda-lamp/guide-amber'
TASK = 'andromeda-lamp/work'


def sweep_x(w, outline, x0, x1, role):
    """Convex YZ cross section, extruded along the longitudinal rail axis."""
    from build_interiors import scene_to_map
    a = [scene_to_map((x0, y, z)) for y, z in outline]
    b = [scene_to_map((x1, y, z)) for y, z in outline]
    faces = [a, b] + [[a[i], a[(i+1) % len(a)], b[(i+1) % len(a)], b[i]] for i in range(len(a))]
    def uv(p, k):
        if k < 2:
            return (-p[1]/4, p[2]/4)
        q, r = outline[k-2], outline[(k-1) % len(outline)]
        dy, dz = r[0]-q[0], r[1]-q[1]
        return (p[0]/4, (p[2]*dy-p[1]*dz)/hypot(dy,dz)/4)
    w.solids.append({'material': role, 'detail': True,
                     'faces': [[[*p, *uv(p,k)] for p in face] for k,face in enumerate(faces)]})


def case(w, x, y, z, width, height, depth, role=OCHRE):
    """Stackable transit cassette, with bevels, skids and reinforced end strips."""
    a, b = x-width/2, x+width/2
    c, d = z-depth/2, z+depth/2
    r = .11
    for u in (a+.23, b-.23):
        w.box(DARK, (u-.085,y,c+.025),(u+.085,y+.12,d-.025))
    bottom, top = y+.12, y+height
    section(w, [(a+r,bottom),(b-r,bottom),(b,bottom+r),(b,top-r),
                (b-r,top),(a+r,top),(a,top-r),(a,bottom+r)],c,d,role)
    for u in (a+.18,b-.18):
        w.box(ZINC,(u-.07,bottom+.08,c-.025),(u+.07,top-.08,d+.055))
    w.box(DARK,(x-.24,top-.31,d),(x+.24,top-.20,d+.055))


def storage(w):
    # Standard pallet bays. Individual load heights and a deliberately empty
    # middle slot read as usable storage, not a row of identical floor crates.
    x0,x1,z0,z1=-26.55,-21.45,50.57,52.46
    for x in (x0,-23.95,x1):
        for z in (z0,z1):
            w.box(STEEL,(x-.085,0,z-.085),(x+.085,3.98,z+.085))
            w.box(HAZARD,(x-.115,0,z-.115),(x+.115,.21,z+.115))
    for level in (.18,1.49,2.77):
        # Stop at the lip. The trim owns its full underside.
        w.box(ZINC,(x0,level-.12,z0),(x1,level,z1-.065))
        w.box(TRIM,(x0,level-.12,z1-.065),(x1,level+.025,z1+.065))
    # Cross-bracing is attached to the wall-side uprights, behind the cargo.
    for left,right in ((x0,-23.95),(-23.95,x1)):
        section(w,[(left,1.53),(left+.12,1.53),(right,2.7),(right-.12,2.7)],z0-.02,z0+.10,STEEL)
    for x,y,z,width,height,depth,role in (
        (-25.24,.18,51.57,1.72,1.12,1.49,OCHRE),
        (-22.74,.18,51.57,1.65,.88,1.38,STEEL),
        (-25.25,1.49,51.62,1.70,1.04,1.40,STEEL),
        (-25.25,2.77,51.61,1.74,.81,1.38,OCHRE),
        (-22.76,2.77,51.61,1.42,.66,1.18,ZINC),
    ):
        case(w,x,y,z,width,height,depth,role)
    # Only the empty rack position is marked by a small, shaded loading lamp.
    w.box(STEEL,(-23.62,2.51,52.12),(-22.07,2.66,52.39))
    fixture(w,TASK,(-23.46,2.50,52.19),(-22.23,2.57,52.31))
    # Deep top cross-member carries an asymmetric loading luminaire over
    # the front edge. Its light catches the faces of the stored cassettes.
    w.box(STEEL,(x0,3.88,z1-.19),(x1,4.05,z1+.18))
    fixture(w,TASK,(-26.04,3.81,52.36),(-23.89,3.91,52.52))


def roller_bed(w):
    # Raised intake deck, spaced feet, bearings and sixteen tapered-profile
    # rollers. The dark inter-roller clearance is real negative space.
    z0,z1=50.82,52.23
    x0,x1=-20.2,-7.15
    for x in (-19.95,-16.3,-12.7,-8.25):
        for z in (z0+.14,z1-.14):
            w.box(STEEL,(x-.13,0,z-.14),(x+.13,.72,z+.14))
            # The pad owns the lower 6 cm, including the shared front face.
            w.box(ZINC,(x-.24,.06,z-.21),(x+.24,.10,z+.21))
        w.box(STEEL,(x-.11,.28,z0+.14),(x+.11,.41,z1-.14))
    for z in (z0,z1):
        w.box(STEEL,(x0,.57,z-.075),(x1,.95,z+.075))
        w.box(TRIM,(x0,.94,z-.085),(x1,1.015,z+.085))
    # Both roller runs feed the shielded scanner. Bars pivot around +Z.
    for i in range(23):
        x=x0+.25+i*.55
        duct(w,x,.88,z0+.07,z1-.07,.118,ZINC if i%4 else CAST)
    for x in (x0,x1-.26):
        w.box(HAZARD,(x,.60,z0-.085),(x+.26,.94,z1+.085))
    # Loaded pallet at the outbound end, clear space under the scanning throat.
    case(w,-8.65,1.0,51.53,1.86,.94,1.22,STEEL)


def scanner(w):
    # Open, bevelled scanner throat above its own bed. Its massive rear cheek
    # is also the power column; the operator can stand outside the mechanism.
    x0,x1=-13.6,-10.65
    sweep_x(w,[(.72,50.39),(.72,50.86),(2.58,51.20),(3.25,51.20),
               (3.25,50.67),(2.94,50.39)],x0,x1,STEEL)
    sweep_x(w,[(2.26,50.86),(2.26,52.07),(2.53,52.48),(2.90,52.48),
               (3.32,51.92),(3.32,51.20)],x0,x1,OCHRE)
    # Short forward return, leaving the ∼1.3m pallet aperture open below.
    sweep_x(w,[(2.08,52.07),(2.08,52.33),(2.53,52.48),
               (2.53,52.07)],x0+.08,x1-.08,STEEL)
    for x in (x0+.10,x1-.10):
        w.box(HAZARD,(x-.09,2.26,52.36),(x+.09,2.88,52.505))
    # Glass slit is a real radiating material, inset in a dark gasket above
    # the operator's line of sight. A separate shielded task lens reaches bed.
    w.box(DARK,(x0+.38,2.57,52.472),(x1-.38,2.78,52.53))
    fixture(w,AMBER,(x0+.51,2.615,52.515),(x1-.51,2.735,52.57))
    w.box(DARK,(x0+.45,2.205,51.16),(x1-.45,2.31,51.74))
    fixture(w,TASK,(x0+.57,2.17,51.33),(x1-.57,2.235,51.59))
    # Processor cabinets, dark service grille and roof power return.
    for x in (-12.85,-11.45):
        w.box(CAST,(x-.53,3.15,50.48),(x+.53,4.23,51.19))
        w.box(GRATE,(x-.38,3.42,51.18),(x+.38,4.04,51.24))
        w.box(ZINC,(x-.12,4.23,50.70),(x+.12,5.60,50.92))
    # Angled operator face, connected to the base beside the roller line.
    w.box(STEEL,(-15.53,0,52.29),(-14.18,1.13,52.83))
    sweep_x(w,[(1.13,52.26),(1.13,52.94),(1.62,52.61),(1.62,52.26)],-15.58,-14.13,ZINC)
    w.box(DARK,(-15.42,1.35,52.64),(-14.30,1.57,52.75))
    fixture(w,AMBER,(-15.30,1.415,52.74),(-14.42,1.515,52.80))


def gantry(w):
    # Wall-hung loading beam traverses rack and infeed; each support reaches
    # actual wall/ceiling steel. The hanging cassette is held by two jaws.
    x0,x1=-26.64,-15.92
    z=51.53
    for x in (-26.5,-21.85,-16.12):
        sweep_x(w,[(4.30,50.18),(4.30,51.73),(4.56,51.73),
                   (5.15,50.66),(5.15,50.18)],x-.16,x+.16,STEEL)
    w.box(STEEL,(x0,4.23,z-.12),(x1,4.72,z+.12))
    for y in (4.22,4.64):
        w.box(ZINC,(x0,y,z-.24),(x1,y+.10,z+.24))
    for x in (x0,x1-.18):
        w.box(HAZARD,(x,4.18,z-.27),(x+.18,4.74,z+.27))
    x=-18.3
    w.box(OCHRE,(x-.47,3.94,z-.38),(x+.47,4.55,z+.38))
    for side in (-1,1):
        duct(w,x+side*.30,4.27,z-.40,z+.40,.135,DARK)
    w.box(ZINC,(x-.055,2.69,z-.055),(x+.055,4.00,z+.055))
    w.box(CAST,(x-.76,2.56,z-.10),(x+.76,2.73,z+.10))
    for side in (-1,1):
        xx=x+side*.76
        w.box(OCHRE,(xx-.083,1.94,z-.18),(xx+.083,2.69,z+.18))
        w.box(OCHRE,(min(xx,xx-side*.25)-.083,1.86,z-.18),(max(xx,xx-side*.25)+.083,2.04,z+.18))
    # Leave only a real, small suspended load at the infeed, with a guide lens
    # over it. The entire suspended envelope remains above the machine bed.
    case(w,x,2.0,z,1.44,.55,.88,OCHRE)
    fixture(w,AMBER,(x-.31,4.01,z+.37),(x+.31,4.12,z+.42))
    # Fixed work luminaire on a projecting arm, not on the moving trolley.
    # The arm has a continuous load path back to the gantry flange and the
    # neutral lens is aimed at the infeed pallet, not the entire hall.
    for xx in (-19.88,-16.77):
        w.box(STEEL,(xx-.08,3.83,z-.09),(xx+.08,4.28,z+.69))
    w.box(STEEL,(-19.96,3.68,z+.46),(-16.69,3.88,z+.79))
    fixture(w,TASK,(-19.78,3.61,z+.52),(-16.87,3.72,z+.71))


def dress_receiving(w):
    """24m × 10m receiving hall; keep the two walking lines z54.8/57.2 open."""
    if w.name != 'drift':
        raise ValueError('receiving fixtures belong to Drift freight hall')
    # Reinforced inset under the loaded machinery: unlike the aisle grate,
    # its deck is solid and survives concentrated pallet loads. The walk
    # lanes retain their original unraised grate and the original stair/doors.
    w.box('andromeda-floor/work-pad',(-26.68,-.06,50.2),(-7.09,.06,52.30))
    storage(w)
    roller_bed(w)
    scanner(w)
    gantry(w)
