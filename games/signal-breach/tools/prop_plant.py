"""Cold Return air handling and cryogenic service equipment, in metres."""

from math import cos, sin, tau


def turbine(m):
    """A stopped impeller exposed under two raised guard rails."""
    m.box("Floor shoe", "iron", (0, .055, 0), (1.24, .11, 1.24), bevel=.16)
    m.box("Plenum", "petrol", (0, .26, 0), (1.18, .32, 1.18), bevel=.24, taper=.94)
    m.box("Flange", "steel", (0, .445, 0), (1.22, .08, 1.22), bevel=.14)
    for side in (-1, 1):
        m.box("Exhaust", "vent", (0, .26, side*.58), (.77, .20, .04))
        m.box("Access panel", "ochre", (side*.58, .25, 0), (.04, .18, .57))
        for end in (-1, 1):
            m.tube("Anchor", "iron", (side*.49, .48, end*.49),
                   (side*.49, .53, end*.49), .057, 6)
    m.tube("Bell mouth", "orange", (0, .48, 0), (0, .58, 0), .60, 16, tip=.57)
    m.tube("Fan well", "black", (0, .57, 0), (0, .59, 0), .513, 16)

    # Pitch increases towards the trailing edge. The two halves overlap at the bend.
    def radial(r, y, angle):
        return r*cos(angle), y, r*sin(angle)

    for blade in range(7):
        a = tau*blade/7
        m.beam("Blade root", "steel", radial(.10, .616, a),
               radial(.315, .642, a+.18), .093, .045)
        m.beam("Swept vane", "silver", radial(.256, .642, a+.15),
               radial(.446, .694, a+.42), .137, .042)
    m.tube("Rotor", "orange", (0, .585, 0), (0, .738, 0), .155, 10, tip=.113)
    m.tube("Spindle", "iron", (0, .735, 0), (0, .764, 0), .068, 6)
    for side in (-1, 1):
        z = side*.275
        for end in (-1, 1):
            x = end*.552
            m.box("Guard foot", "orange", (x, .607, z), (.083, .26, .10))
            m.beam("Bent guard", "steel", (x, .706, z), (end*.445, .825, z), .055, .052)
        m.box("Guard rail", "steel", (0, .825, z), (.91, .048, .052))
        m.box("Warning sleeve", "stripe", (side*.25, .825, z), (.27, .057, .065))


def dewar(m):
    """Paired insulated cylinders with a protected return line and pressure dial."""
    for side in (-1, 1):
        m.box("Skid", "iron", (side*.365, .05, 0), (.17, .10, .94))
    m.box("Pallet", "steel", (0, .132, 0), (1.22, .086, .84), bevel=.19)
    m.box("Warning lip", "stripe", (0, .132, .424), (.75, .075, .024))

    for side, enamel, valve in ((-1, "teal", "red"), (1, "ivory", "cyan")):
        x = side*.263

        def ring(name, finish, low, high, bottom, top):
            m.tube(name, finish, (x, low, 0), (x, high, 0), bottom, 10, tip=top)

        ring("Socket", "rubber", .17, .243, .25, .226)
        ring("Vacuum jacket", enamel, .24, .676, .225, .225)
        ring("Retention belt", "iron", .321, .381, .233, .233)
        ring("Shoulder", enamel, .676, .773, .225, .183)
        ring("Dome", enamel, .773, .823, .183, .092)
        ring("Neck", "steel", .82, .927, .076, .056)
        ring("Handwheel", valve, .918, .97, .119, .119)
        m.box("Belt clasp", "silver", (x, .35, .23), (.105, .08, .036))
        m.box("Fill indicator", "glass", (x, .525, .222), (.081, .211, .022))
        m.box("Level", "cyan", (x, .48, .235), (.039, .095, .01))
        m.beam("Roll bar", "steel", (side*.56, .17, -.18),
               (side*.56, .886, -.18), .071, .071)
        m.beam("Roll bar bend", "steel", (side*.56, .863, -.18),
               (side*.39, 1.047, -.18), .071, .071)
    m.box("Lift rail", "ochre", (0, 1.045, -.18), (.815, .071, .071))
    m.box("Grip", "rubber", (0, 1.045, -.18), (.33, .086, .086))

    line = [(-.263, .865, 0), (-.263, .869, .214), (-.14, .805, .31),
            (.14, .805, .31), (.263, .869, .214), (.263, .865, 0)]
    for start, end in zip(line, line[1:]):
        m.tube("Return line", "orange", start, end, .032, 6)
    m.tube("Gauge bezel", "iron", (0, .77, .277), (0, .85, .37), .117, 10)
    m.tube("Dial", "ivory", (0, .848, .368), (0, .855, .376), .093, 10)
    m.beam("Needle", "red", (0, .861, .382), (.049, .896, .352), .017, .017)
