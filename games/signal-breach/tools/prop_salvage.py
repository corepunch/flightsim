"""Cold Return freight and casualty transport, facing along +X."""


def tug(m):
    """Unmanned yard tractor with a recessed tow pin and armored sensor cab."""
    m.box("Chassis", "iron", (0, .28, 0), (1.51, .32, .85), bevel=.22)
    for s in (-1, 1):
        z = s * .455
        m.box("Crawler", "rubber", (-.025, .188, z), (1.53, .376, .268), bevel=.22)
        for i in range(-3, 4):
            m.box("Grouser", "iron", (i * .218 - .025, .362, z), (.098, .066, .29))
        for x in (-.545, -.025, .495):
            m.tube("Road wheel", "steel", (x, .184, s * .58), (x, .184, s * .61), .14)
        m.box("Fender", "ochre", (-.11, .428, s * .366), (1.19, .097, .185), bevel=.32)
        m.box("Headlamp socket", "iron", (.69, .438, s * .262), (.23, .169, .195))
        m.box("Headlamp", "white", (.817, .455, s * .262), (.036, .081, .142))
        m.box("Tail lamp", "red", (-.757, .447, s * .273), (.046, .075, .13))

    m.box("Dozer bumper", "steel", (.782, .24, 0), (.208, .21, .805), bevel=.23)
    m.box("Warning band", "stripe", (.838, .351, 0), (.082, .024, .592))
    m.box("Power pack", "ochre", (-.48, .485, 0), (.53, .233, .704), bevel=.25, taper=.87)
    m.box("Radiator", "vent", (-.477, .61, 0), (.333, .039, .492))
    m.box("Sloping nose", "ochre", (.429, .498, 0), (.685, .297, .679), bevel=.26, taper=.62)
    m.box("Hood flash", "ivory", (.499, .649, 0), (.222, .012, .112))
    m.box("Cab sill", "iron", (.005, .573, 0), (.598, .28, .718), bevel=.32, taper=.88)
    m.box("Optical band", "glass", (.005, .766, 0), (.548, .18, .616), bevel=.32, taper=.76)
    m.box("Scanner", "cyan", (.254, .764, 0), (.052, .047, .228))
    m.box("Visor", "ochre", (.027, .873, 0), (.517, .089, .582), bevel=.35, taper=.88)
    m.tube("Beacon foot", "iron", (-.094, .912, -.124), (-.094, .946, -.124), .079)
    m.tube("Beacon", "amber", (-.094, .946, -.124), (-.094, .999, -.124), .056, tip=.044)
    for y in (.16, .33):
        m.box("Clevis", "steel", (-.816, y, 0), (.23, .067, .224), bevel=.4)
    m.tube("Hitch pin", "orange", (-.851, .112, 0), (-.851, .404, 0), .052)


def cradle(m):
    """Empty rescue sled with the head shield locked in its raised position."""
    m.box("Undershell", "iron", (0, .194, 0), (1.775, .198, .953), bevel=.26)
    m.box("Rescue belt", "orange", (0, .304, 0), (1.819, .096, .991), bevel=.26)
    m.box("Seat well", "petrol", (.02, .363, 0), (1.571, .093, .727), bevel=.18)
    for x, length in ((-.484, .378), (-.025, .485), (.487, .469)):
        m.box("Cushion", "teal", (x, .42, 0), (length, .104, .604), bevel=.23, taper=.93)
    m.box("Headrest", "ivory", (-.522, .5, 0), (.235, .09, .407), bevel=.36, taper=.8)
    m.box("Foot stop", "ivory", (.816, .441, 0), (.219, .231, .811), bevel=.38, taper=.84)
    m.box("Foot reflector", "orange", (.811, .56, 0), (.101, .014, .434))

    for s in (-1, 1):
        m.box("Runner", "steel", (0, .066, s * .351), (1.686, .132, .146), bevel=.26)
        m.box("Side shell", "ivory", (.015, .425, s * .415), (1.555, .18, .181), bevel=.35)
        for x in (-.304, .391):
            m.box("Rescue band", "orange", (x, .43, s * .415), (.12, .19, .193))
        for x in (-.193, .208):
            m.box("Grip foot", "iron", (x, .418, s * .536), (.061, .07, .104))
        m.tube("Grip", "silver", (-.224, .418, s * .579), (.239, .418, s * .579), .033)
        m.tube("Hinge", "steel", (-.613, .511, s * .348), (-.613, .511, s * .531), .127)
        m.tube("Release", "orange", (-.613, .511, s * .531), (-.613, .511, s * .554), .075)
        m.beam("Canopy arm", "ivory", (-.613, .511, s * .411),
               (-.779, .894, s * .411), .105, .11)

    m.box("Head bulkhead", "ivory", (-.801, .626, 0), (.221, .569, .816), bevel=.31)
    m.box("Canopy lining", "petrol", (-.681, .856, 0), (.396, .084, .806), bevel=.21)
    m.box("Examination light", "white", (-.48, .855, 0), (.022, .051, .444))
    m.box("Head shield", "ivory", (-.68, .935, 0), (.505, .115, .979), bevel=.32, taper=.92)
    m.box("Shield flash", "orange", (-.618, .995, 0), (.11, .009, .771))
    m.box("Telemetry mount", "steel", (.445, .589, -.433), (.104, .166, .094))
    m.box("Monitor", "petrol", (.445, .685, -.433), (.399, .103, .287), bevel=.3)
    m.box("Display", "glass", (.445, .739, -.433), (.317, .018, .211))
    for i, length in enumerate((.149, .085, .238)):
        m.box("Vitals", "cyan", (.317 + length / 2, .75, -.494 + .061 * i),
              (length, .008, .025))

def crew_pod(m):
    """Short four-seat transfer coach: vestibule opens toward +Z, tug at −X."""
    m.box("Chassis","iron",(0,.27,0),(4.20,.40,2.50),bevel=.13)
    for x in (-1.35,1.35):
        for side in (-1,1):
            m.tube("Bogie tire","rubber",(x,.38,side*1.04),(x,.38,side*1.31),.35)
            m.tube("Hub","steel",(x,.38,side*1.30),(x,.38,side*1.35),.16)
    m.box("Passenger floor","slate",(0,.52,0),(4.20,.18,2.58),bevel=.10)
    m.box("Far wall","teal",(0,1.07,-1.16),(3.96,1.06,.20),bevel=.13)
    for x in (-1.73,1.73):
        m.box("Round end","ivory",(x,1.22,0),(.60,1.33,2.45),bevel=.17,taper=.86)
        m.box("Glazed end","glass",(x,1.70,0),(.55,.48,2.18),bevel=.20,taper=.86)
        m.box("Door wing","teal",(x*.73,1.09,1.12),(1.36,1.00,.24),bevel=.10)
        m.box("Cabin port","glass",(x*.73,1.70,1.11),(1.12,.42,.25),bevel=.14)
        m.box("Mask stripe","ochre",(x*.73,.89,1.255),(1.18,.12,.028))
        m.box("Threshold post","steel",(x*.36,1.34,1.14),(.09,1.50,.16))
        for z in (-.70,.30):
            m.box("Bench seat","petrol",(x*.65,.82,z),(.64,.19,.59),bevel=.15)
            m.box("Backrest","steel",(x*.74,1.03,z),(.12,.48,.56),bevel=.14)
    m.box("Boarding step","stripe",(0,.38,1.21),(1.20,.14,.38),bevel=.09)
    m.box("Roof frame","iron",(0,1.99,0),(4.20,.12,2.59),bevel=.14)
    m.box("Arched armour","ivory",(0,2.10,0),(4.07,.22,2.45),bevel=.14,taper=.84)
    m.box("Air exchanger","vent",(-.98,2.25,-.13),(.96,.14,1.28),bevel=.16)
    m.box("Entrance light","cyan",(0,1.95,1.30),(.96,.07,.07))
