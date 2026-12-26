"""Campaign equipment in local metres. +Z faces the player at deployment."""
from math import cos, sin, tau

from prop_pressure import panel_box


def reactor(m):
    """Three-cell reactor with an exposed ceramic crown and six radial clamps."""
    def drum(label, paint, base, top, radius, tip=None):
        m.tube(label, paint, (0,base,0), (0,top,0), radius, 16, tip)

    m.box("Containment pad", "iron", (0,.12,0), (4.28,.24,4.28), .32)
    drum("Containment vessel", "petrol", .22, 1.94, 1.95, 1.69)
    drum("Lower rail", "steel", .31, .49, 2.01)
    drum("Hot jacket", "amber", .79, 1.13, 1.92)
    drum("Upper seal", "iron", 1.76, 2.09, 1.91)
    drum("Ceramic crown", "ivory", 2.09, 2.31, 1.81, 1.63)
    drum("Induction well", "glass", 2.31, 2.35, 1.34)
    drum("Confinement halo", "cyan", 2.35, 2.39, 1.12)
    drum("Core surround", "petrol", 2.39, 2.5, .96, .85)
    drum("Plasma", "cyan", 2.5, 2.55, .66)
    drum("Hot centre", "white", 2.55, 2.57, .41)
    for i in range(6):
        a=tau*i/6
        def at(r,y):
            return sin(a)*r,y,cos(a)*r
        m.box("Shield pier", "iron", at(1.86,1.27), (.57,2.1,.54), .14, .9, a)
        m.box("Ceramic clamp", "ochre", at(1.66,2.34), (.48,.25,.87), .14, .92, a)
        m.box("Witness mark", "stripe", at(1.66,2.47), (.32,.022,.51), yaw=a)
        m.tube("Feed line", "brass", at(2.12,.54), at(2.12,1.89), .09, 6)


def maglev(m):
    """An articulated freight car, with a panoramic cab and two roof coolers."""
    m.box("Skid", "rubber", (0,.24,0), (9.6,.48,2.44), .16)
    for side in (-1,1):
        m.box("Guide rail", "steel", (0,.24,side*1.29), (10.18,.19,.16))
    m.box("Hull", "oxide", (-1.38,1.06,0), (7.36,1.62,2.6), .08)
    m.box("Bellows", "iron", (2.43,1.05,0), (.36,1.48,2.42), .1)
    m.box("Cab", "ochre", (3.84,.83,0), (2.55,1.16,2.62), .39)
    m.box("Wraparound glass", "glass", (3.8,1.48,0), (2.48,.65,2.55), .4, .82)
    m.box("Cab roof", "ivory", (3.8,1.86,0), (2.15,.18,2.2), .36)
    for x in (-3.22,.44):
        panel_box(m,"Cooling pod","steel",(x,1.96,0),(3.43,.25,2.39),.09,top="fan")
        for side in (-1,1):
            m.box("Sliding freight hatch","petrol",(x,1.13,side*1.31),(2.83,1.34,.08),.06)
            m.box("Reflector","stripe",(x,.63,side*1.36),(2.66,.19,.03))
            m.box("Door seam","iron",(x,1.16,side*1.39),(.085,1.27,.045))
    for side in (-1,1):
        m.box("Running light","white",(5.12,.96,side*.44),(.065,.13,.42))


def cutter(m):
    """Broad rescue launch in docking clamps, with two aft thrusters."""
    m.box("Keel","iron",(0,.4,0),(3.81,.8,5.65),.37)
    m.box("Rescue hull","ivory",(0,1.09,-.22),(4.62,1.06,5.36),.61,.91)
    m.box("Pilot glazing","glass",(0,1.85,-.83),(3.29,.85,3.35),.53,.68)
    m.box("Cockpit spine","orange",(0,2.31,-.64),(.32,.14,2.1),.18)
    panel_box(m,"Aft hatch","steel",(0,1.63,1.59),(2.57,.29,1.4),.15,top="rackLid")
    for s in (-1,1):
        x=s*2.71
        m.box("Pylon","iron",(s*2.14,.79,.53),(2.02,.52,3.11),.25)
        m.tube("Nacelle","petrol",(x,1,-1.98),(x,1,2.21),.55,10,.81)
        m.tube("Intake","ochre",(x,1,-2.39),(x,1,-1.83),.31,10,.62)
        m.tube("Nozzle","steel",(x,1,2.21),(x,1,2.7),.81,10,.61)
        m.tube("Nozzle throat","glass",(x,1,2.69),(x,1,2.76),.47,10)
        m.tube("Idle jet","cyan",(x,1,2.76),(x,1,2.79),.31,10)
        m.box("Dock clamp","orange",(x,1.72,.66),(1.51,.34,.58),.21)
        m.box("Warning strip","stripe",(x,1.9,.66),(1.13,.05,.38))
        m.box("Port light","amber" if s<0 else "cyan",(x,1.61,-1.04),(.13,.08,.77))


def filterPair(m):
    m.box("Drain pan","iron",(0,.08,0),(1.45,.16,1.09),.16)
    for x in (-.34,.34):
        m.tube("Filter","teal",(x,.15,0),(x,1.61,0),.32,10)
        for y in (.22,1.37):
            m.tube("Collar","steel",(x,y,0),(x,y+.12,0),.35,10)
        m.tube("Cap","ochre",(x,1.61,0),(x,1.74,0),.3,10,.16)
    m.tube("Balance pipe","brass",(-.34,1.76,0),(.34,1.76,0),.09)
    m.box("Meter","scope",(0,.89,.34),(.39,.29,.12),.12)


def archive(m):
    m.box("Storage spine","iron",(0,.9,0),(1.52,1.8,.93),.09)
    for i in range(3):
        y=.36+i*.51
        panel_box(m,"Media tray","petrol",(0,y,.31),(1.36,.45,.52),.06,front="drawers")
        m.box("Status","cyan" if i else "amber",(-.54,y,.58),(.11,.07,.03))
    panel_box(m,"Reader","ivory",(0,1.82,0),(1.56,.14,1.11),.13,top="rackLid")


def fieldKit(m):
    m.box("Carry case","petrol",(0,.26,0),(1.36,.52,.92),.17)
    m.box("Lid","ivory",(0,.58,0),(1.42,.19,.96),.17)
    for x in (-.53,.53):
        m.box("Buckle","orange",(x,.5,.46),(.13,.32,.08))
    m.box("Emergency band","teal",(0,.68,0),(.47,.02,.94))
    m.box("Pulse","white",(0,.7,0),(.31,.02,.19))


CAMPAIGN_MODELS={f.__name__:f for f in (reactor,maglev,cutter,filterPair,archive,fieldKit)}
