"""Drift Exchange service-loop plant: original lower machinery and connected BSP pipework."""
FRAME='industrial/zinc'

def fit_out(w):
    """A physical supply/return plant below the original working bridge.

    Shared circulation pressure mains explain the tall room. Work banks hang
    from the existing structural roof ribs; no global exposure/ambient lift.
    All new pipework and brackets are outside the traversable deck envelope.
    """
    from station_program import vessel
    from station_service_structure import beam
    from station_architecture import section
    first=len(w.solids)
    for side in (-1,1):
        px=side*4.4
        # Original plant footprints remain below the bridge, with solid
        # physical bases. The north pressure receivers rise above deck level
        # but their entire envelopes are outside both pedestrian landings.
        for z,mesh,top,depth in ((95.3,'ExchangeCirculator',-1.42,1.12),(104.1,'ExchangeReceiver',2.05,1.12)):
            w.place(mesh,(px,-2.8,z),yaw=0)
            # Player hull preserves the actual equipment footprint. Only
            # the skid and inner pressure core are solid: an opaque invisible
            # outer box would incorrectly shadow every visible curved face.
            w.clip((px-1.60,-2.8,z-depth),(px+1.60,top,z+depth))
            bx=1.44 if mesh=='ExchangeCirculator' else 1.24
            w.clip((px-bx,-2.8,z-1.02),(px+bx,-2.62,z+1.02),kind='solidclip')
            if mesh=='ExchangeReceiver':
                vessel(w,px,z,-1.70,.96,.66,FRAME,collision_only=True)
    WORK='andromeda-lamp/work';SHELL='industrial/oxide'
    w.mood['surface'].setdefault(WORK,8900)
    # Match the existing roof ribs with physically continued wall supports.
    for side in (-1,1):
        inner,outer=sorted((side*13.40,side*13.81))
        for z in (96,104):
            w.box(FRAME,(inner,-2.8,z-.28),(outer,6.78,z+.28))
            rim0,rim1=sorted((side*13.27,side*13.48))
            w.box('andromeda-trim/joint',(rim0,.98,z-.32),(rim1,1.18,z+.32))
    # Supply and return mains are separately authored smooth static pipe
    # models. The real interior core keeps the physics/trace contract but
    # never wraps around and falsely shadows the external curved metal.
    for z,top,header,mesh,branches in ((95.3,-1.42,1.62,'ExchangePumpHeader',(-5.3,3.5)),
                                             (104.1,2.05,3.54,'ExchangeReceiverHeader',(-4.4,4.4))):
        w.place(mesh,(0,-2.8,z));w.props[-1]['mount']='exchange-process-header'
        w.clip((-6.46,header-.145,z-.145),(6.46,header+.145,z+.145),kind='solidclip')
        # The low pump outlet is on its left shoulder rather than the
        # original pit-centre air probe. Keep the actual open void there.
        for x in branches:vessel(w,x,z,top-.045,header,.115,FRAME,collision_only=True)
        for x in (-6.34,6.34):vessel(w,x,z,-2.8,header,.145,FRAME,collision_only=True)
    # Tall bevelled pressure-bank supports give both ends a distinct
    # mechanical silhouette. Small amber/blue indicators mark the two banks,
    # using the existing fixture masks and unchanged global baked strengths.
    for z,normal,role in ((93.2,1,'lights/strip-amber'),(106.8,-1,'lights/strip-cyan')):
        for x in (-7.15,7.15):
            lo,hi=sorted((z,z+normal*.36))
            outline=[(x-.30,-2.8),(x+.30,-2.8),(x+.30,5.82),(x+.16,6.08),(x-.16,6.08),(x-.30,5.82)]
            section(w,outline,lo,hi,FRAME)
            a,c=sorted((z+normal*.35,z+normal*.42))
            w.lamp((x-.095,1.1,a),(x+.095,2.26,c),role,intensity=350)
    # A real small wall-mounted valve panel in the lower bank is service
    # equipment, not decorative text or another runtime UI node.
    w.place('ValvePanel',(0,2.00,93.205),yaw=0)
    w.props[-1]['mount']='exchange-south-wall'
    # The old deck has no depth below the grate. Two actual cross girders
    # give the deck a believable supported edge without touching the rail top.
    for z in (98.18,101.82):
        w.box(SHELL,(-8.1,-.60,z-.11),(8.1,-.27,z+.11))
        w.box(FRAME,(-8.25,-.67,z-.17),(8.25,-.55,z+.17))
        for x in (-6.5,-3.25,0,3.25,6.5):
            beam(w,FRAME,(x-1.2,-.54,z),(x,-.30,z),.11,.16)
    # Compact downward work practicals hang from the original z96/104 roof
    # structure. One front-facing lens bank per process vessel, not floating
    # extra point lights. Distinct cooler steel/teal against warm ochre bands.
    for z,rib in ((94.95,96),(103.1,104)):
        for x in (-4.4,4.4):
            for dx in (-.72,.72):
                w.box(FRAME,(x+dx-.06,4.70,rib-.075),(x+dx+.06,6.58,rib+.075))
                w.box(FRAME,(x+dx-.08,4.70,z-.12),(x+dx+.08,4.88,rib+.075))
            w.box(SHELL,(x-.90,4.64,z-.36),(x+.90,4.88,z+.36))
            w.box(FRAME,(x-.90,4.56,z-.36),(x+.90,4.76,z-.27))
            w.box(FRAME,(x-.90,4.56,z+.27),(x+.90,4.76,z+.36))
            w.lamp((x-.82,4.58,z-.25),(x+.82,4.69,z+.25),WORK,intensity=700)
    # A directly wall-written wayfinding label and a small shielded washer
    # on the very same retained bulkhead. Nothing stands across the bridge.
    # Actual native bridge sightline clears the curved header and the ink
    # stays entirely below the physical washer. The wall is unchanged.
    w.place('Sign',(0,4.8,106.801),sign='PLANT')
    w.box(FRAME,(-1.58,5.25,105.97),(1.58,5.43,106.82))
    w.lamp((-1.43,5.18,106.13),(1.43,5.29,106.63),WORK,intensity=550)
    w.box(SHELL,(-1.59,5.12,105.89),(1.59,5.39,106.01))
    # Angled circular pipe facets use stable authored coordinates across
    # libm implementations; this is far below the Q3 compiler's precision.
    for brush in w.solids[first:]:
        brush['faces']=[[[round(v,9) for v in point] for point in face] for face in brush['faces']]
