"""Cold Return deck computers. The screen tips up toward the overhead camera."""
from math import cos, radians, sin
from enemy_mesh import section, transform


def terminal(m,base=0):
    """Field computer with a hooded CRT, data drive and detachable keyboard."""
    def box(name,finish,center,*args,**kwargs):
        x,y,z=center
        m.box(name,finish,(x,y+base,z),*args,**kwargs)

    box("Instrument tray","iron",(0,.05,0),(1.54,.10,1.08),.14)
    box("Desktop","steel",(0,.109,0),(1.56,.04,1.10),.12)
    box("Monitor foot","petrol",(-.124,.195,-.128),(.94,.162,.52),.18,.85)
    # The casing, bezel and phosphor surface share one sloping local frame.
    angle=radians(39)
    up=(0,cos(angle),-sin(angle))
    front=(0,sin(angle),cos(angle))
    frame=transform((-.124,base+.56,-.114),(1,0,0),up,front)
    def housing(name,finish,*profiles):
        rings=[section(w,h,z,bevel=.13) for w,h,z in profiles]
        m.part(name,finish,rings,frame)

    housing("CRT","petrol",(.373,.214,-.343),(.547,.337,-.058))
    housing("Bezel","ivory",(.557,.343,-.061),(.557,.343,.066),(.53,.317,.108))
    housing("Inner lip","iron",(.478,.282,.107),(.459,.264,.127))
    housing("Phosphor","scope",(.444,.247,.126),(.444,.247,.132))
    box("Drive","petrol",(.584,.327,-.143),(.30,.402,.70),.15)
    box("Service door","ivory",(.584,.534,-.143),(.292,.052,.673),.14)
    box("Fan grille","vent",(.584,.568,-.237),(.224,.018,.344))
    box("Disk slot","black",(.584,.416,.216),(.242,.052,.03))
    box("Disk activity","amber",(.632,.32,.217),(.102,.035,.032))
    box("Power","cyan",(.584,.57,.082),(.128,.022,.044))
    box("Keyboard","ivory",(-.12,.166,.338),(1.08,.085,.36),.13,.97)
    box("Key well","black",(-.12,.21,.338),(.997,.026,.29))
    for row in range(3):
        for key in range(10):
            color="orange" if key==9 else "steel"
            box("Key",color,(-.553+key*.096,.233,.231+row*.069),(.080,.035,.053),taper=.85)
    box("Space bar","ivory",(-.137,.234,.445),(.48,.037,.053))
    box("Tracker","iron",(.587,.165,.373),(.287,.086,.30),.22,.93)
    m.tube("Trackball","orange",(.587,base+.205,.384),(.587,base+.279,.384),.093,10,tip=.052)


def workstation(m):
    """The same field computer on a bolted floor-standing service pedestal."""
    m.box("Base","iron",(0,.076,0),(1.46,.152,.98),.16)
    m.box("Tower","petrol",(0,.42,-.043),(1.22,.56,.81),.14,.91)
    m.box("Cooling","vent",(0,.41,.35),(.78,.32,.048))
    for side in (-1,1):
        m.box("Stanchion","ochre",(side*.56,.423,-.138),(.105,.572,.548))
    terminal(m,base=.70)
