"""Factory fragments and motivated emitters for Cold Return's service rooms.

Base geometry sits on a cover footprint, inside a wall base, or above
the locomotion envelope. The plan compiler owns gameplay collision.
"""


COMPRESSOR_CAP=1.12
BUS_LID_HEIGHT=.67


def build_machine(machine, box, pipe, drum, light, mats):
    x,z=machine["at"]
    h=machine["base"]
    warm=machine["warm"]
    kind=machine["kind"]
    lamp="amberWallLamp" if warm else "blueWallLamp"
    strip="warmLamp" if warm else "coolLamp"
    side=machine.get("side",1)
    watts=machine.get("watts",60)
    radius=machine.get("range",10.9)

    def shell(role,u0,v0,u1,v1,y,Y,fit=False):
        a,b=sorted((z+side*v0,z+side*v1))
        box(role,(x+u0,a,x+u1,b),h+y,h+Y,fit=fit)

    def tube(role,p,q,radius):
        def world(t):
            return x+t[0],h+t[1],z+side*t[2]
        pipe(role,world(p),world(q),radius)

    def emit(u,y,v,dir,energy=1.0,actor=False):
        light(mats[lamp],(x+u,h+y,z+side*v),(dir[0],dir[1],side*dir[2]),
              watts*energy,radius,warm,actor)

    if kind=="bus":
        # Cutaway overhead transformer: nested housing, collar plates, two
        # segmented conductors and a visible lens shining directly down.
        w=machine.get("halfWidth",1.24)
        shell("bulkhead",-w,-.57,w,.57,0,.60)
        shell("trim",-w-.09,-.59,w+.09,.59,.56,BUS_LID_HEIGHT)
        for u in (-w+.18,w-.18):
            shell("orange",u-.14,-.70,u+.14,.70,.11,.73)
            tube("trim",(u,.53,-.90),(u,.53,.90),.092)
            tube("rib",(u,.53,.65),(u,.82,.96),.124)
        for u in (-.72,-.36,0,.36,.72):
            shell("rib",u-.055,.58,u+.055,.69,.15,.46)
        shell(lamp,-.76,-.28,.76,.28,-.058,.01,True)
        shell(strip,-.64,.555,.64,.59,.14,.26,True)
        # Exposed load rail travels back to a real support on the room bulkhead.
        if "wallX" in machine:
            o=machine["wallX"]-x
            a,b=sorted((o,-w+.08 if o<0 else w-.08))
            shell("rib",a,-.27,b,.27,.39,.61)
            shell("trim",a,-.16,b,.16,.59,.76)
        emit(0,-.105,0,(0,-.94,.34),actor=machine.get("actor",False))
    elif kind=="compressor":
        # Twin vertical steel pressure vessels with contrasting collars,
        # feeder loops and an actual blue/amber glass front gauge.
        for u in (-.69,.67):
            drum("bulkhead",x+u,z,h,h+.98,.54)
            drum("trim",x+u,z,h+.03,h+.17,.60)
            drum("heatShield",x+u,z,h+.55,h+.68,.57)
            drum("orange",x+u,z,h+.95,h+COMPRESSOR_CAP,.51)
            tube("trim",(u,1.08,-.03),(u,1.32,-.35),.098)
            tube("trim",(u,1.32,-.35),(u,1.32,-.72),.098)
            tube("rib",(u,1.31,-.61),(u,1.31,-.78),.133)
        shell("bulkhead",-1.27,-1.03,1.24,-.67,1.15,1.48)
        shell("rib",-1.08,.41,1.06,.61,.35,.85)
        shell("reactorSlot",-.33,.60,.33,.655,.46,.74,True)
        for u in (-.78,.78):
            shell(lamp,u-.23,.56,u+.23,.68,.46,.79,True)
            emit(u,.42,.76,(u*.44,-.69,.62),.56,actor=u<0 and machine.get("actor",False))
        shell(strip,-1.12,-.78,1.18,-.71,.89,1.02,True)
        emit(0,1.03,-.83,(0,-.56,-.83),.73)
    elif kind=="pallet":
        # Three staggered battery modules on one service skid.
        shell("rib",-1.92,-.78,1.92,.78,0,.24)
        for u,cap in ((-1.30,.65),(0,.91),(1.30,.55)):
            shell("bulkhead",u-.51,-.43,u+.51,.45,.22,cap)
            shell("orange",u-.49,-.41,u+.49,.43,cap,cap+.07)
            for v in (-.32,.32):
                tube("trim",(u-.52,cap+.075,v),(u+.52,cap+.075,v),.042)
            shell(strip,u-.32,.45,u+.32,.53,.27,.39,True)
            emit(u,.30,.55,(0,-.64,.77),.43)
    elif kind=="rack":
        # Wall-side transformer rack, each bay has a long gauge/light tube
        # recessed behind real uprights and an exposed heat sink above.
        for a,b,y,Y,role in ((-1.10,1.10,.0,.16,"rib"),(-1.06,1.06,.16,1.82,"bulkhead"),
                              (-1.20,1.20,1.77,1.94,"trim")):
            shell(role,a,-.31,b,.31,y,Y)
        for u in (-.72,0,.72):
            shell("heatShield",u-.25,.29,u+.25,.38,.28,1.60)
            shell(strip,u-.10,.375,u+.10,.417,.44,1.54,True)
            shell("trim",u-.20,.406,u+.20,.456,1.45,1.53)
        for u in (-1.08,1.08):
            tube("orange",(u,.22,.46),(u,1.65,.46),.090)
            tube("trim",(u,1.65,.46),(u,1.86,.24),.090)
        for u in (-.8,-.4,0,.4,.8):
            shell("rib",u-.05,-.36,u+.05,.38,1.86,2.13)
        shell(lamp,-.45,.41,.45,.52,1.17,1.57,True)
        emit(0,1.32,.60,(0,-.55,.835),actor=machine.get("actor",False))
    else:
        raise ValueError(f"Unknown service machine {kind!r}")
