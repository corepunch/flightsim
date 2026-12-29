"""Original external communications cradle for Drift's pressure promenade.

A warm sector vista with physical foreground structure, not an image pasted
on glass. Exterior machinery is fixed BSP-only, no simulated EVA access.
"""
from math import atan2
from station_service_structure import beam,external_platform,guard_segment,STEEL,IRON

def departure_exterior(w,deck):
    low=.55;upper=5.45
    # Distinct two-sided cantilever banks leave the centre vista genuinely
    # open to sector space. Exterior floor levels do not meet the indoor
    # floor or an accessible door: sealed pressure panes remain.
    for q in ((41.1,50.4,60.1,64.5,low),(41.1,53.0,72.3,77.4,low),
              (40.7,45.6,60.4,63.4,upper),(40.7,46.7,73.2,76.9,upper)):
        external_platform(w,*q)
    # Physical attachment at the actual opaque floor/header bands, not the
    # window opening. Four diagonal banks engaged with the pressure hull,
    # separate vertical crossbraces and small bolted anchor pads.
    # Outboard X-frames are offset toward the far sides of each cantilever.
    # The primary inner anchors still engage exactly the same solid bands;
    # they splay sideways in plan, leaving the working dish/wing silhouette
    # visible through the central panes rather than buried behind a black X.
    for inner,outer in ((62.15,60.65),(73.85,76.50)):
        beam(w,IRON,(35.95,1.03,inner),(41.18,low-.32,outer),.36,.40)
        beam(w,STEEL,(35.33,5.16,inner),(40.95,upper-.25,outer),.32,.34)
        # Diagonals engage the two outboard primary beams, never pass into
        # the glass opening. Interpolate the actual 3D junction precisely.
        join=37.75
        li=(join-35.95)/(41.18-35.95);hi=(join-35.33)/(40.95-35.33)
        low_join=(join,1.03+(low-.32-1.03)*li,inner+(outer-inner)*li)
        high_join=(join,5.16+(upper-.25-5.16)*hi,inner+(outer-inner)*hi)
        beam(w,STEEL,low_join,(40.95,upper-.25,outer),.24,.27)
        beam(w,IRON,high_join,(41.18,low-.32,outer),.24,.27)
        for x in (41.35,44.95):beam(w,STEEL,(x,low-.38,outer),(x,upper+.05,outer),.31,.31)
        beam(w,STEEL,(41.35,low-.37,outer),(44.95,upper-.31,outer),.19,.21)
        beam(w,IRON,(44.95,low-.37,outer),(41.35,upper-.31,outer),.19,.23)
    # Measured roof engagement at the outboard communication/radiator deck.
    for x,z0,z1 in ((42.0,60.1,64.5),(42.0,72.3,77.4),(45.55,60.4,63.4),(46.65,73.2,76.9)):
        y=low if x==42.0 else upper
        guard_segment(w,(x,z0),(x,z1),y)
    # Outboard work lights flank the actual dish reflectors and radiator.
    # Same original WIP luminous pixels, distinct physical exterior role so
    # no room ambient/other fixture intensity changes. Vertical service
    # pylons remain at the outside silhouette, light aimed diagonally inward.
    role='andromeda-lamp/observation-exterior'
    w.mood['surface'][role]=22500
    from station_observation import extrude
    from math import sqrt,hypot
    def flood(pos,target,width,height):
        x,y,z=pos;dx,dy,dz=(a-b for a,b in zip(target,pos));L=sqrt(dx*dx+dy*dy+dz*dz)
        n=(dx/L,dy/L,dz/L);H=hypot(n[0],n[2]);u=(-n[2]/H,0,n[0]/H)
        v=(n[1]*u[2]-n[2]*u[1],n[2]*u[0]-n[0]*u[2],n[0]*u[1]-n[1]*u[0])
        def fixture(material,depth0,depth1,halfwidth,halfheight,fit=False):
            def ring(depth):
                return [tuple(pos[i]+n[i]*depth+u[i]*a+v[i]*b for i in range(3))
                        for a,b in ((-halfwidth,-halfheight),(halfwidth,-halfheight),(halfwidth,halfheight),(-halfwidth,halfheight))]
            extrude(w,material,ring(depth0),ring(depth1),fit=fit)
        fixture(STEEL,-.24,.18,width+.095,height+.12)
        fixture(IRON,.18,.31,width+.065,height+.08)
        fixture(role,.31,.37,width,height,fit=True)
    for z,tx,tz,ty in ((60.65,47.7,61.6,2.95),(76.50,48.8,74.4,4.0)):
        flood((44.95,2.85,z),(tx,ty,tz),.295,.49)
    # Compact second real aiming light on the lower communication deck,
    # improving the bowl's front highlight from a different physical angle.
    # The base and solid stand physically meet the existing outboard deck.
    x,z=46.55,72.8
    w.box(IRON,(x-.28,low,z-.25),(x+.28,low+.10,z+.25))
    w.box(STEEL,(x-.13,low+.08,z-.13),(x+.13,1.58,z+.13))
    w.box(IRON,(x-.19,1.45,z-.19),(x+.19,1.74,z+.19))
    flood((x,1.7,z),(48.8,4.0,74.4),.25,.25)
    # Existing real original Andromeda blue/cyan strips and amber markers,
    # only physically mounted on visible service banks.
    for x,z in ((42.6,61.9),(43.7,74.9)):
        y=upper-.22
        w.recess((x-.65,y-.29,z-.28),(x+.65,y,z+.28),material=STEEL)
        w.lamp((x-.49,y-.25,z-.15),(x+.49,y-.10,z+.15),'lights/strip-cyan')
    for x,z in ((41.4,64.35),(41.4,72.45)):
        w.box(IRON,(x-.14,low+.02,z-.10),(x+.14,low+.20,z+.10))
        w.box('andromeda-lamp/guide-amber',(x-.09,low+.10,z-.15),(x+.09,low+.18,z-.095))


def place_departure_hardware(w):
    # Existing terminal/service inventory and crew placements are appended
    # first. Two genuine original canonical Scener exterior models from the
    # same reusable orbital kit are seated on actual compiled platforms.
    w.place('OrbitalDish',(48.8,.55,74.4),yaw=-1.95)
    w.props[-1]['mount']='departure-exterior-dish-platform'
    w.place('RadiatorWing',(47.7,.55,61.6),yaw=-1.35)
    w.props[-1]['mount']='departure-exterior-radiator-platform'


def dress_departure_furniture(w):
    # Rename only after the existing mug/urn placements have attached to
    # the original counter. New variants fit its exact 1.14m support height
    # and old clip envelope, preserve old seats and all actual NPC posts.
    for row in w.props:
        if row['mesh']=='BarCounter' and tuple(row['pos'])==(28.6,1.2,71.2):
            row['mesh']='ObservationCounter'
        elif row['mesh']=='Seat' and row['pos'][1]==1.2 and row['pos'][2]==68:
            row['mesh']='ObservationSeat'
    # Two small paired viewing-seat groups outside the existing crew
    # circulation and the clear radial walkway. Their collision is real and
    # deliberately the same tested seat envelope, not nonblocking scenery.
    for x,z in ((33.0,63.55),(34.45,64.70),(33.15,72.15),(34.50,70.95)):
        angle=atan2(x-30.3,z-68)
        w.place('ObservationSeat',(x,1.2,z),yaw=angle,clip=(.53,1.13,.53))


def dress_viewing_bays(w,deck):
    """Two genuine warm recessed sill strips and existing shared wall ink.

    This is local seating illumination and station identity. No duplicate
    hidden point lamp, no room-wide ambient gain, no new unique label raster.
    Warm steel lenses sit against the actual opaque lower pressure shell,
    below the window opening and close to its inner surface for foot clearance.
    """
    from station_observation import OBSERVATION_WARM
    for i in (3,10):
        a,b=deck.angles[i:i+2]
        deck.section(w,STEEL,a,b,1.76,2.025,-.155,.045,tile=1.2)
        deck.section(w,IRON,a+.018,b-.018,1.80,1.985,-.190,-.04,tile=1.2)
        deck.section(w,OBSERVATION_WARM,a+.028,b-.028,1.827,1.958,-.218,-.170,fit=True)


def place_viewing_ink(w):
    # Reuse actual station and lounge stencil textures, no backing panel or
    # separate sign object. Mounted to the clear north opaque wall below its
    # already physically attached wall-washer. Original routing stencils stay.
    w.place('Sign',(25.8,4.52,75.8008),sign='DRIFT STATION')
    w.place('Sign',(25.8,3.72,75.8008),sign='LOUNGE')
