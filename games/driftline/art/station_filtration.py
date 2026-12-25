"""Sluice's paired reclamation filters share a real backwash header.

Station-local metres. The new hardware stands on the two original tank lids;
the shared wall retains its original doors and gains a solid-silled observation
bay. The process main steps up before crossing the operator's walkway and joins the existing
upper east-wall return. Lights are small, shielded, real emitting BSP faces.
"""
from math import cos, sin, tau
from station_program import METAL, STEEL, WHITE, vessel, fixture


def cross_pipe(w, start, end, y, z, radius, material):
    """Octagonal transverse pipe with axial repeats and continuous wrap UVs."""
    from build_interiors import scene_to_map
    ring=[(y+radius*cos(tau*i/8),z+radius*sin(tau*i/8)) for i in range(8)]
    def vertex(x,i,uv):
        py,pz=ring[i%8]
        return [*scene_to_map((x,py,pz)),*uv]
    faces=[[vertex(x,i,((py-y)/2,(pz-z)/2)) for i,(py,pz) in enumerate(ring)] for x in (start,end)]
    side=2*radius*sin(tau/16)
    for i in range(8):
        faces.append([vertex(x,j,(x/2,j*side/2)) for x,j in ((start,i),(end,i),(end,i+1),(start,i+1))])
    w.solids.append({'material':material,'detail':True,'faces':faces})


def shared_wall_openings(floor):
    """Both adjacent room recipes cut the same scene-space sill and lintel."""
    return ((-6,3.4,3.30-floor),(0,6.50,2.22-floor,1.04-floor),(6,3.4,3.30-floor))


def observation_slot(w):
    # The exchange and filter hall already share atmosphere through two
    # open doors. A pair of narrow mullions and an overhanging steel sill
    # divide a real open sightline into three service observation bays.
    # The original full-height piers and a 1.04 m solid sill remain; the
    # player cannot cross into the pit through a decorative camera trick.
    for x in (-3.22,-1.11,1.11,3.22):
        w.box(METAL,(x-.052,1.045,25.79),(x+.052,2.215,26.21))
    for y,h in ((1.045,.060),(2.16,.060)):
        w.box(METAL,(-3.29,y,25.73),(3.29,y+h,26.27))
    # The original exchange stencil sits on a dark bulkhead. Make the
    # inspection hood a real wall-washer: the small lamp is set off the
    # wall, a full hood shields the ceiling and the operator side, and its
    # exposed underside lights the lettering and sill. No ambient lift.
    for side in (-1,1):
        def span(a,b):return sorted((26+side*a,26+side*b))
        near,far=span(.18,.88)
        w.box(STEEL,(-2.20,4.90,near),(2.20,5.04,far))
        near,far=span(.52,.77)
        fixture(w,WHITE,(-1.92,4.84,near),(1.92,4.92,far))
        near,far=span(.80,.89)
        w.box(METAL,(-2.21,4.77,near),(2.21,4.98,far))


def fit_out(w):
    # The marker faces the operators on the bridge; FILTER DECK already
    # labels the opposite face for passengers approaching from the exchange.
    w.place('Sign',(0,3.09,26.20),sign='WATER RECLAIM')
    observation_slot(w)
    center_z=29.8
    west,east=-2.35,2.35
    wall_return=9.25
    header_y=3.58
    for x in (west,east):
        # Dimension the clip from the manufactured base and operator face,
        # not from the diameter of the much wider underground storage tank.
        w.place('FilterSeparator',(x,.08,center_z),clip=(.89,2.37,.93))
        # The filter's original mesh includes the raised outlet union.
        vessel(w,x,center_z,2.43,header_y,.092,METAL)
        vessel(w,x,center_z,2.56,2.62,.14,STEEL)
        vessel(w,x,center_z,3.32,3.40,.15,STEEL)
    cross_pipe(w,west-.16,wall_return+.14,header_y,center_z,.175,METAL)
    # Real connection to the north/south return; never terminate a pipe in
    # mid-air. Bolted couplings and roof straps frame the human-scale passage.
    vessel(w,wall_return,center_z,2.33,header_y,.16,METAL)
    vessel(w,wall_return,center_z,2.69,2.80,.22,STEEL)
    for x in (west,east,6.35,wall_return):
        cross_pipe(w,x-.07,x+.07,header_y,center_z,.235,STEEL)
    for x in (west+.28,5.75):
        w.box(STEEL,(x-.065,header_y+.10,center_z-.075),(x+.065,6.62,center_z+.075))
        w.box(METAL,(x-.24,6.42,center_z-.20),(x+.24,6.62,center_z+.20))
    # Facing the normal operator approach, not the empty far wall. These
    # shielded lenses actually illuminate the housings, valves and service pit.
    for x in (west,east):
        w.box(STEEL,(x-.06,3.47,center_z),(x+.06,3.58,center_z+1.12))
        w.box(STEEL,(x-.60,3.38,center_z+.91),(x+.60,3.52,center_z+1.28))
        fixture(w,WHITE,(x-.49,3.335,center_z+.97),(x+.49,3.40,center_z+1.22))
