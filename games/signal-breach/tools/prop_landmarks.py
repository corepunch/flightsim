"""Large pieces of derelict machinery that identify Cold Return's switchbacks."""


def substation(m):
    """Oil-cooled transformer with an isolated three-phase bus on a spill tray."""
    box, tube = m.box, m.tube
    box("Spill tray", "iron", (0,.075,0), (5.9,.15,2.44), .10)
    box("Oil sump", "rubber", (0,.15,0), (5.62,.04,2.17), .08)
    box("Tank", "petrol", (-.24,.57,0), (3.99,.84,1.52), .13)
    box("Lid seam", "rubber", (-.24,.973,0), (4.05,.065,1.57), .13)
    box("Lid", "steel", (-.24,1.014,0), (4.08,.055,1.62), .13)
    box("Recess", "iron", (-.24,1.047,0), (3.77,.029,1.32), .09)

    for side in (-1,1):
        z=side*.884
        box("Lip", "steel", (0,.173,side*1.175), (5.29,.135,.079))
        box("Cooling manifold", "iron", (-.25,.573,z), (3.71,.544,.244))
        for i in range(16):
            x=-1.98+i*.23
            box("Cooling vane", "steel", (x,.58,z), (.068,.70,.41))
        for y in (.254,.902):
            tube("Header", "petrol", (-2.23,y,z), (1.75,y,z), .078, 6)
        for x in (-2.18,1.69):
            box("Anchor", "ochre", (x,.283,z), (.161,.24,.346), .21)

    # Three porcelain stacks with a raised busbar behind the live terminals.
    box("Cable trunk", "iron", (-.23,1.171,-.54), (3.66,.25,.24), .18)
    for x,paint in ((-1.42,"red"),(-.24,"ochre"),(.94,"steel")):
        z=.233
        tube("Socket", "iron", (x,1.05,z), (x,1.34,z), .41, 10,tip=.325)
        tube("Porcelain", "teal", (x,1.31,z), (x,2.77,z), .239,10,tip=.142)
        for i in range(6):
            y=1.38+i*.213
            r=.401-i*.021
            tube("Weather shed", "slate", (x,y,z), (x,y+.108,z), r,10,tip=r*.64)
        tube("Phase band", paint, (x,2.63,z), (x,2.78,z), .219, 10)
        tube("Terminal", "brass", (x,2.78,z), (x,3.01,z), .136)
        line=[(x,2.92,z),(x,2.92,-.27),(x+.18,2.67,-.54),(x+.18,1.22,-.54)]
        for start,end in zip(line,line[1:]):
            m.beam("Bent bus", "iron", start, end, .156,.096)
        box("Clamp", "steel", (x,3.018,z), (.269,.127,.26), .21)
    for x in (-1.88,1.435):
        box("Insulated post","petrol",(x,2.158,-.68),(.17,2.18,.19),.20)
        box("High voltage band","stripe",(x,2.95,-.68),(.192,.181,.212))
    box("Busbar","brass",(-.222,3.201,-.68),(3.692,.122,.18),.13)
    for x in (-1.24,-.06,1.12):
        box("Bus drop","steel",(x,2.911,-.61),(.105,.57,.134))

    # The expansion vessel and control cabinet make opposite ends distinct.
    tube("Conservator", "petrol", (-2.548,.773,-.925), (-2.548,.773,.925), .351, 12)
    for z in (-.624,.624):
        box("Saddle", "iron", (-2.548,.326,z), (.478,.332,.181))
        tube("Band", "steel", (-2.548,.773,z-.058), (-2.548,.773,z+.058), .379, 12)
    tube("Filler", "iron", (-2.548,1.086,.16), (-2.548,1.212,.16), .118)
    box("Switchgear", "iron", (2.32,.68,0), (1.058,1.04,1.725), .17)
    box("Breaker panel", "petrol", (2.32,1.212,0), (.97,.064,1.605), .13)
    box("Louvres", "vent", (2.32,1.25,-.256), (.736,.038,.697))
    box("Disconnect", "rubber", (2.32,1.26,.403), (.54,.066,.31))
    box("Lever", "red", (2.32,1.32,.338), (.336,.105,.094))
    box("Telltale", "amber", (2.32,1.26,.657), (.133,.044,.059))


def accelerator(m):
    """A vertical induction column, flanked by low banks of storage cells."""
    box,tube=m.box,m.tube
    box("Base", "iron", (0,.112,0), (8.86,.224,2.84),.16)
    box("Recess", "vent", (0,.229,0), (2.60,.045,2.57),.22)
    for side in (-1,1):
        x=side*2.83
        box("Capacitor bank", "petrol", (x,.444,0), (2.866,.511,2.27), .18,.95)
        for i in range(4):
            u=side*(1.864+.638*i)
            box("Cell", "slate", (u,.718,0), (.542,.282,1.91),.22,.91)
            box("Cooling grille", "vent", (u,.87,.06), (.368,.04,1.04))
            box("Charge meter", "cyan", (u,.871,.744), (.26,.04,.074))
        for end in (-1,1):
            z=end*1.08
            tube("Power bus", "brass", (side*.59,.661,z), (side*4.238,.661,z), .073)
            box("Corner cleat", "oxide", (side*4.121,.548,z), (.334,.704,.34), .18)
            box("Guard", "stripe", (side*4.121,.916,z), (.264,.041,.262))
            m.beam("Conduit", "brass", (side*.59,.661,z), (side*.452,.698,end*.81), .136,.136)

    # Decreasing ring diameters leave the glowing gaps legible from above.
    def ring(name,paint,y,Y,r,tip=None):
        tube(name,paint,(0,y,0),(0,Y,0),r,16,tip=tip)

    ring("Pedestal","iron",.23,.54,1.196,1.083)
    ring("Generator","petrol",.53,1.14,1.015,.87)
    ring("Socket","steel",1.097,1.31,.993,.891)
    ring("Plasma column","cyan",1.303,3.308,.604,.426)
    for i in range(5):
        h=1.36+i*.371
        r=.853-i*.066
        ring("Magnet","iron",h,h+.255,r,r-.04)
        ring("Winding","oxide",h+.048,h+.19,r+.021)
    ring("Crown","steel",3.257,3.539,.577,.764)
    ring("Shield rim","ochre",3.522,3.683,.79,.717)
    ring("Dark aperture","black",3.675,3.695,.602)
    ring("Lens","teal",3.692,3.721,.402)
    ring("Pilot","cyan",3.716,3.74,.212)
    for side in (-1,1):
        x=side*1.027
        box("Column foot","steel",(x,.651,0),(.46,.812,.687),.28,.74)
        box("Support","petrol",(x,1.958,0),(.258,2.26,.352),.19)
        box("Service ladder","vent",(x,1.963,.183),(.174,1.507,.035))
        m.beam("Shoulder","steel",(x,3.02,0),(side*.633,3.49,0),.228,.294)
        box("Latch","ochre",(x,2.938,0),(.308,.214,.395),.18)


def press(m):
    """Upright H-frame salvage press fed by an open conveyor."""
    box, tube = m.box, m.tube

    # Two low rails carry scrap to the fixed anvil beneath the gantry.
    box("Oil catch pan", "iron", (0,.09,0), (2.38,.18,6.34), .09)
    box("Drain mesh", "vent", (0,.189,1.66), (1.59,.034,2.25))
    for side in (-1,1):
        x=side*.971
        box("Frame", "petrol", (x,.273,0), (.338,.32,6.22), .18)
        box("Wear strip", "steel", (x,.449,1.29), (.191,.043,3.33))
        for z in (-2.77,-.88,2.77):
            box("Mounting lug", "slate", (x,.26,z), (.455,.28,.46), .32)
            tube("Anchor nut", "iron", (side*1.092,.393,z), (side*1.092,.49,z), .078,6)
        for z in (-.03,2.26):
            box("Foot warning", "stripe", (x,.48,z), (.24,.04,.45))
    # Load-bearing frame and bolted crown.
    z=-1.38
    box("Anvil block", "iron", (0,.396,z), (2.12,.42,1.34), .18)
    box("Anvil face", "slate", (0,.626,z), (1.45,.12,1.20), .13)
    for side in (-1,1):
        x=.899*side
        box("Column foot", "oxide", (x,.573,z), (.512,.502,1.33), .16,.81)
        box("Column", "petrol", (x,1.723,z), (.354,2.185,.845), .18)
        for dz in (-.442,.442):
            box("Column flange", "steel", (x,1.711,z+dz), (.396,1.906,.096))
        box("Runner", "silver", (.725*side,1.68,z), (.081,1.855,.296))
        box("Upright warning", "stripe", (x,1.037,z+.496), (.367,.315,.038))
        box("Bearing seat", "oxide", (x,2.537,z), (.392,.241,1.027), .16)
    box("Crown", "oxide", (0,2.802,z), (2.20,.416,1.135), .105)
    box("Crown inset", "iron", (0,2.82,z+.567), (1.32,.206,.034))
    box("Capacity plate", "ochre", (0,2.82,z+.593), (.65,.133,.029))
    for x in (-.897,.897):
        for dz in (-.338,.338):
            tube("Tie nut", "steel", (x,3.0,z+dz),(x,3.105,z+dz),.093,6)

    # A bright piston remains visible in the gap between cylinder and platen.
    for name,color,y,Y,r in (
        ("Reservoir", "petrol", 2.98,3.251,.412),
        ("Cap", "brass", 3.238,3.35,.355),
        ("Cylinder", "petrol", 2.115,2.66,.362),
        ("Gland", "brass", 2.045,2.188,.387),
        ("Seal", "rubber", 1.998,2.07,.277),
        ("Ram", "silver", 1.477,2.035,.195),
        ("Collar", "steel", 1.405,1.539,.315)):
        tube(name,color,(0,y,z),(0,Y,z),r,12)
    box("Platen", "ochre", (0,1.313,z), (1.414,.237,1.08), .13)
    box("Pinch warning", "stripe", (0,1.307,z+.548), (1.283,.182,.033))
    box("Crushing die", "iron", (0,1.143,z), (1.308,.143,.982), .11)
    for i in range(-3,4):
        box("Die tooth", "slate", (i*.172,1.047,z), (.084,.102,.946))

    # Power pack behind the uprights. Two hoses rise up the back of the frame.
    box("Pump enclosure", "slate", (0,.52,-2.62), (1.628,.655,.87), .14,.94)
    box("Cooling grille", "vent", (-.19,.852,-2.612), (.882,.04,.631))
    for side in (-1,1):
        x=.572*side
        path=[(x,.828,-2.518),(x,.986,-2.489),(x,1.033,-2.038),
              (x,2.685,-2.038),(x,3.154,-1.815),(x,3.154,z),(.32*side,3.154,z)]
        for a,b in zip(path,path[1:]):
            tube("Feed hose", "rubber" if side<0 else "brass", a,b,.056,6)
    box("Valve bank", "iron", (-.896,1.769,z+.55), (.38,.663,.192),.15)
    for name,color,d,r in (("Pressure gauge","steel",.67,.147),("Dial","ivory",.696,.119)):
        tube(name,color,(-.896,1.881,z+.633),(-.896,1.881,z+d),r,12)
    m.beam("Pointer", "red", (-.896,1.881,z+.707),(-.827,1.93,z+.707),.018,.018)
    tube("Stop button","red",(-.896,1.568,z+.626),(-.896,1.568,z+.74),.079)
    box("Ready lamp", "amber", (.899,2.106,z+.51), (.157,.063,.056))

    for i in range(11):
        t=-.57+i*.308
        tube("Feed roller", "steel" if i%2 else "slate", (-.87,.519,t), (.87,.519,t), .134,10)
    for side in (-1,1):
        box("Guide rail", "petrol", (side*.932,.574,1.077), (.186,.263,3.64),.09)
        box("Feed warning", "stripe", (side*.932,.714,2.397), (.152,.032,.712))
    box("Feed lip", "oxide", (0,.493,2.921), (1.997,.236,.273),.14)
