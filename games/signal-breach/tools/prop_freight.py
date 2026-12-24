"""Loading bay fittings, local Y up, with legends visible from the tactical camera."""


def winch(m):
    """Twin cheek plates, layered copper cable and a roller fairlead."""
    m.box("Bed", "iron", (0,.075,0), (1.62,.15,1.22), bevel=.22)
    m.box("Isolation pad", "rubber", (0,.17,0), (1.49,.07,1.12), bevel=.16)
    m.tube("Spool", "red", (-.53,.61,-.08), (.53,.61,-.08), .35, 12)
    for i in range(-5,6):
        x=i*.09
        m.tube("Cable", "orange" if i%2 else "ochre", (x-.044,.61,-.08),
               (x+.044,.61,-.08), .372, 12)
    for s in (-1,1):
        m.box("Bearing stand", "petrol", (s*.67,.445,-.08), (.21,.62,.94), .25,.68)
        m.tube("Flange", "ivory", (s*.504,.61,-.08), (s*.576,.61,-.08), .452, 12)
        m.tube("Gearbox", "steel", (s*.57,.61,-.08), (s*.814,.61,-.08), .263)
        m.tube("Axle", "ochre", (s*.81,.61,-.08), (s*.852,.61,-.08), .132, 6)
        m.box("Guide", "steel", (s*.42,.31,.464), (.11,.30,.183), .18)
    m.tube("Feed roller", "silver", (-.43,.373,.47), (.43,.373,.47), .068)
    m.tube("Lead", "orange", (.18,.702,.264), (.18,.318,.455), .046)
    m.box("Latch", "stripe", (0,.19,.592), (.724,.153,.066))


def freight(m):
    """Offset stack of tamper-sealed field cases, held down with webbing."""
    m.box("Pallet", "steel", (0,.07,0), (1.84,.14,1.12), .11)
    for x,z,w,d,y,h,color in ((-.36,0,1.01,1.05,.14,.4,"petrol"),
                              (.53,-.043,.70,.96,.14,.65,"ochre"),
                              (-.393,.018,.90,.86,.54,.32,"ivory")):
        m.box("Case", color, (x,y+h*.47,z), (w,.94*h,d), .14,.96)
        m.box("Seal", "rubber", (x,y+.87*h,z), (w+.017,.04,d+.017), .14)
        m.box("Lid", color, (x,y+.95*h,z), (w,.10*h,d), .13)
        for side in (-1,1):
            t=x+side*w*.32
            m.box("Strap", "iron", (t,y+h*.5,z), (.068,h+.018,d+.031))
            m.box("Buckle", "silver", (t,y+h*.66,z+d*.52), (.112,.084,.032))
        m.box("Stencil", "stripe" if color=="ochre" else "orange",
              (x,y+h+.01,z-.15*d), (.39*w,.02,.22*d))
        m.box("Handle", "rubber", (x,y+h*.50,z+d*.5), (.31*w,.073,.065))


def console(m):
    """Recovery control desk with a recessed radar plot and two lever quadrants."""
    m.box("Foot", "iron", (0,.09,0), (1.70,.18,1.33), .26)
    m.box("Cabinet", "petrol", (0,.51,-.06), (1.45,.81,1.07), .22,.90)
    for side in (-1,1):
        m.box("Heat sink", "vent", (side*.681,.48,-.06), (.089,.48,.60))
        m.box("Lower rail", "ivory", (side*.636,.56,.399), (.114,.71,.097))
        m.box("Screen pillar", "steel", (side*.616,1.04,-.423), (.144,.63,.18))
    m.box("Fascia", "ivory", (0,.93,.174), (1.76,.18,.98), .18,.95)
    m.box("Control recess", "iron", (0,1.029,.208), (1.479,.04,.706), .125)
    m.box("Scope", "glass", (-.214,1.055,.186), (.856,.024,.52), .20)
    for i,length in enumerate((.34,.42,.18,.25,.5)):
        m.box("Trace","cyan",(-.547+length/2,1.073,.028+i*.078),(length,.012,.026))
    for x in (.384,.565):
        m.box("Gate", "black", (x,1.06,.20), (.105,.04,.43))
        m.beam("Lever", "silver", (x,1.07,.204), (x,1.194,.28), .034,.04)
        m.box("Grip", "orange", (x,1.206,.28), (.123,.064,.08))
    m.box("Hood", "steel", (0,1.249,-.434), (1.576,.532,.35), .22,.96)
    m.box("Black glass", "glass", (0,1.255,-.256), (1.32,.379,.039))
    for i in range(10):
        h=.055+.026*((i*3)%8)
        m.box("Levels", "amber" if i>6 else "cyan", (-.547+.121*i,1.117+h/2,-.228), (.078,h,.026))
    m.box("Status strip", "cyan", (0,1.525,-.417), (.916,.025,.049))
