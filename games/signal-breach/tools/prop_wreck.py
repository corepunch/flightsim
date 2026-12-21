"""Six-metre salvage walker lying face up in the recovery bay."""


def wreck(m):
    box, tube = m.box, m.tube

    # Fork channels and three transverse saddles leave gaps under the limbs.
    for s in (-1, 1):
        box("Fork channel", "iron", (s*.66, .085, 0), (.28, .17, 6.18), .12)
        box("Outer skid", "orange", (s*1.08, .163, 0), (.17, .24, 6.24), .22)
        for z in (-2.45, .34, 2.45):
            box("Lock", "stripe", (s*1.08, .296, z), (.19, .05, .39))
    for z in (-2.94, -1.6, -.23, 1.99, 2.96):
        box("Saddle", "orange", (0, .185, z), (2.31, .178, .236), .18)
        box("Pad", "rubber", (0, .284, z), (1.55, .058, .213))

    # The wedge helmet projects from the shoulder yoke, tilted off axis.
    tube("Neck", "steel", (0, .645, -2.37), (0, .645, -1.86), .24)
    box("Helmet", "petrol", (-.04, .646, -2.511), (.77, .673, .81), .46, .84, -.13)
    box("Crown", "ivory", (-.055, .917, -2.695), (.75, .275, .416), .38, .77, -.13)
    box("Faceplate", "black", (-.06, .969, -2.386), (.645, .124, .347), .25, .92, -.13)
    box("Monovisor", "amber", (-.06, 1.036, -2.454), (.49, .038, .067), .24, 1, -.13)
    box("Breather", "vent", (-.074, 1.007, -2.225), (.33, .124, .162), .18, .83, -.13)

    box("Shoulder yoke", "iron", (0, .598, -1.719), (2.088, .51, .49), .30)
    box("Hull", "petrol", (0, .665, -1.325), (1.303, .705, 1.438), .41, .85)
    box("Gorget", "ivory", (0, 1.004, -1.852), (1.09, .294, .36), .39, .87)
    for s in (-1, 1):
        box("Pauldron", "orange", (s*.87, .815, -1.721), (.608, .715, .926), .41, .77)
        box("Rank", "ivory", (s*.87, 1.175, -1.813), (.421, .023, .149))
        box("Exhaust", "vent", (s*.87, 1.177, -1.558), (.26, .029, .233))
        box("Pectoral", "ivory", (s*.416, 1.028, -1.335), (.44, .388, 1.072), .38, .77, s*.20)
        box("Lower rib", "steel", (s*.308, .99, -.855), (.47, .24, .336), .25, .84, s*.37)
    for paint, r, bottom, top in (("iron", .379, .986, 1.25), ("ochre", .31, 1.239, 1.28),
                                  ("black", .246, 1.273, 1.292), ("teal", .186, 1.29, 1.306),
                                  ("cyan", .114, 1.302, 1.327)):
        tube("Power cell", paint, (0, bottom, -1.334), (0, top, -1.334), r, 12)

    # Intact arm and a clenched three-finger gripper.
    tube("Left biceps", "steel", (-.89, .641, -1.42), (-.988, .59, -.596), .182)
    box("Upper guard", "petrol", (-.931, .737, -1.014), (.392, .39, .542), .22, .89, -.09)
    tube("Elbow", "iron", (-1.159, .606, -.649), (-.756, .606, -.649), .205)
    box("Forearm", "ivory", (-.91, .635, -.271), (.48, .486, .746), .32, .76, .128)
    box("Cuff", "orange", (-.87, .632, .018), (.452, .478, .142), .24, .90, .128)
    box("Fist", "iron", (-.815, .585, .262), (.416, .364, .39), .33)
    for x in (-.936, -.812, -.688):
        box("Knuckle", "steel", (x, .718, .38), (.102, .16, .263), .18, .81)

    # Uneven piston lengths, open bores and torn hydraulic lines on the right.
    tube("Socket", "rubber", (.888, .669, -1.512), (.888, .669, -1.142), .231)
    for x, end, stop in ((.786, .727, -.355), (1.009, 1.094, -.649)):
        tube("Ram", "steel", (x, .698, -1.19), (x, .638, -.872), .1)
        tube("Piston", "silver", (x, .638, -.885), (end, .598, stop), .061)
        tube("Bore", "black", (end, .598, stop-.018), (end, .598, stop+.011), .044)
    for paint, path in (
        ("red", [(.864,.78,-1.2), (.993,.937,-.848), (.929,.601,-.375), (.73,.33,-.176), (.784,.278,.244)]),
        ("ochre", [(.902,.625,-1.154), (.827,.503,-.806), (1.063,.346,-.274), (1.029,.323,.114)]),
    ):
        for a,b in zip(path,path[1:]):
            tube("Hose", paint, a, b, .036, 6)

    box("Spine", "iron", (0, .638, -.462), (.708, .472, .72), .21)
    for z in (-.668, -.499, -.33):
        box("Belly rib", "steel", (0, .862, z), (.765, .149, .115), .22, .81)
    box("Pelvis", "petrol", (0, .616, .01), (1.144, .59, .599), .32, .87)
    box("Belt", "ochre", (0, .932, -.062), (.666, .148, .327), .31, .76)
    for s in (-1, 1):
        box("Femur", "iron", (s*.345, .644, .645), (.483, .49, 1.08), .29)
        box("Thigh", "ivory", (s*.344, .852, .59), (.58, .469, .82), .32, .78, s*.06)
        box("Thigh flash", "petrol", (s*.353, 1.094, .722), (.389, .022, .112))
        tube("Knee", "steel", (s*.093, .636, 1.173), (s*.679, .636, 1.173), .24)
        box("Kneecap", "orange", (s*.383, .907, 1.15), (.488, .386, .439), .44, .77)
        box("Greave", "petrol", (s*.425, .667, 1.901), (.612, .702, 1.125), .243, .81, s*.061)
        box("Shin plate", "ivory", (s*.426, 1.019, 1.834), (.428, .171, .826), .29, .75, s*.061)
        tube("Actuator", "steel", (s*.711, .738, 1.475), (s*.767, .64, 2.413), .078)
        box("Boot", "iron", (s*.48, .714, 2.642), (.714, .873, .61), .19, .93)
        box("Toe", "ochre", (s*.48, 1.129, 2.645), (.664, .306, .502), .29, .85)
        box("Tread", "rubber", (s*.48, .792, 2.968), (.761, 1.01, .13), .22)
