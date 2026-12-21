"""Service-deck isolation valve with an overhead handwheel and pressure dial."""

from math import cos, sin, tau


def valve(m):
    """The two flanged pipe ends seat directly on the host machine."""
    for side in (-1, 1):
        x = side*.607
        m.tube("Deck flange", "steel", (x, 0, 0), (x, .078, 0), .188, 8)
        m.tube("Riser", "petrol", (x, .068, 0), (x, .264, 0), .123)
        m.tube("Elbow", "petrol", (x, .20, 0), (side*.488, .319, 0), .128)
        m.tube("Inlet", "petrol", (side*.572, .287, 0), (side*.132, .287, 0), .123)
        m.tube("Union", "ochre", (side*.351, .287, 0), (side*.266, .287, 0), .184, 8)
        m.tube("Gasket", "iron", (side*.296, .287, 0), (side*.317, .287, 0), .19, 8)
    m.tube("Gate body", "steel", (0, .107, 0), (0, .423, 0), .151, 8, tip=.219)
    m.tube("Bonnet", "ivory", (0, .418, 0), (0, .554, 0), .226, 8, tip=.125)
    m.tube("Stem", "silver", (0, .54, 0), (0, .786, 0), .057)

    def rim(i):
        angle = tau*i/18
        return .406*cos(angle), .769, .406*sin(angle)

    for i in range(18):
        # Extend each grip past the joint to close the outside of the bend.
        a, b = rim(i), rim(i+1)
        p = tuple(u+.08*(u-v) for u, v in zip(a, b))
        q = tuple(v+.08*(v-u) for u, v in zip(a, b))
        m.tube("Handwheel", "red", p, q, .056, 6)
        if i%3 == 0:
            m.beam("Spoke", "red", (0, .728, 0), a, .058, .053)
    m.tube("Boss", "red", (0, .682, 0), (0, .794, 0), .113)
    m.tube("Lock nut", "ivory", (0, .79, 0), (0, .848, 0), .067, 6)

    # Offset the dial beyond the rim so the needle reads from above.
    m.tube("Gauge tap", "silver", (.523, .29, 0), (.599, .494, .257), .044)
    m.tube("Bezel", "iron", (.599, .488, .257), (.599, .587, .257), .176, 12)
    m.tube("Dial", "ivory", (.599, .583, .257), (.599, .596, .257), .147, 12)
    m.beam("Needle", "black", (.57, .605, .286), (.683, .605, .173), .021, .014)
    m.tube("Pivot", "orange", (.599, .596, .257), (.599, .624, .257), .032, 6)
