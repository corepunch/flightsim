"""Static service pipes for the Cold Return and Drift Station world cooks.

One three metre panel, in metres with +Y up, +Z into the room. Keep the
collars and brace silhouette from the study at tactical viewing distance.
The receiving mesh supplies its own finishes, UV charts and lighting.
"""


def lower_bank(m):
    m.box("Back plate", "rubber", (0, .45, .02), (3, .90, .04))
    m.box("Kick rail", "iron", (0, .038, .239), (3, .076, .478))
    m.box("Head rail", "steel", (0, .872, .088), (3, .056, .176))
    runs = ((.183, .324, .104, "steel"), (.394, .260, .098, "oxide"),
            (.597, .196, .090, "iron"), (.773, .134, .069, "steel"))
    for y, z, radius, finish in runs:
        m.tube("Pressure line", finish, (-1.50, y, z), (1.50, y, z), radius, 10)
        for side in (-1, 1):
            def sleeve(name, material, start, end, extra):
                m.tube(name, material, (side*start, y, z), (side*end, y, z), radius+extra, 8)
            sleeve("Flange", "iron", 1.204, 1.343, .025)
            sleeve("Collar", "silver", 1.161, 1.208, .018)
            sleeve("Gasket", "rubber", 1.112, 1.164, .009)
    for x in (-1.275, 1.275):
        m.box("Anchor", "iron", (x, .44, .103), (.176, .80, .18), .018)
        m.box("Heel", "steel", (x, .104, .256), (.182, .128, .428), .018)
        m.box("Cap", "steel", (x, .824, .142), (.172, .122, .222), .015)
        m.tube("Retaining strap", "silver", (x, .123, .440), (x, .846, .210), .040, 8)
        for y, z in ((.108, .466), (.827, .250)):
            m.tube("Stud", "iron", (x, y, z), (x, y, z+.014), .033, 6)
