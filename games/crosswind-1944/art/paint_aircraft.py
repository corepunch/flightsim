"""Paint Crosswind airframes on padded, mirrored UV charts like Signal Breach's marines."""

from math import cos, sin, tau
import struct
import subprocess

from PIL import Image, ImageChops, ImageDraw, ImageFilter


# Rectangles include two units of bleed on each edge. Paint at 4x, ship at 2x.
CHARTS = {
    "wing": (0, 0, 156, 100), "under": (156, 0, 100, 100),
    "hull": (0, 100, 204, 54), "fin": (204, 100, 52, 54),
    "engine": (0, 154, 118, 40), "canopy": (118, 154, 80, 40),
    "tank": (198, 154, 58, 30), "spinner": (198, 184, 36, 28),
    "tail": (0, 194, 88, 60), "tail_under": (88, 194, 88, 60),
    "aft_spinner": (198, 212, 36, 28),
    "turret": (176, 194, 22, 31), "ball": (176, 225, 22, 31),
}
# Stars and bars on opposite faces of the port and starboard wings need
# independent UVs. Both pairs still fit inside the original wing allocation.
ASYMMETRIC_WINGS = {
    "wing": (0, 0, 128, 58), "wing_plain": (128, 0, 128, 58),
    "under": (0, 58, 128, 42), "under_plain": (128, 58, 128, 42),
}
SCALE = 4
SIZE = 256 * SCALE


def livery(base, shadow, belly, accent, code, marking, *, silver=False, stars=False,
           stripes=False, cowling=None, rudder=False, bomber=False):
    return dict(base=base, shadow=shadow, belly=belly, accent=accent, code=code,
                marking=marking, silver=silver, stars=stars, stripes=stripes,
                cowling=cowling, rudder=rudder, bomber=bomber, trim=(243, 241, 220),
                glass=(49, 122, 154), ink=(20, 29, 37))


# Insignia centres (x, z) and radii are in OBJ metres.
SCHEMES = {
    "P38Lightning": livery((191, 210, 218), (76, 104, 115), (149, 169, 180), (42, 116, 179),
                           "", (6.02, .25, .53), silver=True, stars=True, stripes=True),
    "P51Mustang": livery((212, 220, 227), (102, 122, 136), (174, 191, 202), (208, 43, 42),
                         "11", (3.66, -.03, .57), silver=True, stars=True, rudder=True),
    "P47Thunderbolt": livery((136, 143, 91), (80, 90, 60), (177, 190, 185), (249, 189, 42),
                             "8", (4.22, -.04, .66), stars=True, cowling="checks"),
    "B17Fortress": livery((185, 199, 205), (85, 100, 111), (150, 165, 174), (230, 75, 43),
                          "", (11.57, -.17, 1.04), silver=True, stars=True, bomber=True),
    "Bf109G6": livery((135, 155, 151), (63, 83, 87), (178, 204, 216), (252, 189, 35),
                      "1", (3.89, -.01, .50), cowling="solid"),
    "Fw190Wurger": livery((131, 146, 111), (64, 82, 71), (164, 186, 196), (213, 59, 40),
                          "11", (3.74, -.02, .53), cowling="ring"),
    "Me262Schwalbe": livery((117, 146, 137), (49, 77, 75), (170, 192, 201), (235, 222, 179),
                            "8", (4.69, -.30, .49), cowling="mottle"),
    "Do335Pfeil": livery((117, 137, 101), (54, 74, 67), (177, 200, 202), (255, 190, 39),
                         "11", (5.41, .10, .63)),
    "He162Salamander": livery((157, 156, 104), (68, 96, 76), (189, 209, 213), (226, 73, 43),
                              "8", (2.35, -.62, .40)),
    "Ho229": livery((105, 139, 143), (45, 70, 87), (165, 190, 198), (241, 172, 49),
                    "", (6.10, -1.32, .51)),
    "Me163Komet": livery((207, 72, 54), (130, 37, 39), (199, 205, 196), (255, 215, 144),
                         "1", (3.66, -1.23, .36)),
    "P80ShootingStar": livery((200, 214, 225), (93, 118, 144), (156, 173, 189), (255, 184, 23),
                              "00", (3.76, -.15, .55), silver=True),
}


def mix(first, second, amount):
    return tuple(round(a + (b - a) * amount) for a, b in zip(first, second))


def paint_wing(tile, part, scheme, stations, marked):
    """Trace the leading edge, control surfaces and paint in the wing's projection."""
    draw = ImageDraw.Draw(tile)
    w, h = tile.size
    base, shadow, accent, trim, ink = (scheme[k] for k in ("base", "shadow", "accent", "trim", "ink"))
    if part in ("under", "tail_under"):
        base = scheme["belly"]
        shadow = mix(base, shadow, .44)
    silver = scheme["silver"]
    root, tip = stations[0][0], stations[-1][0]
    nose = max(s[2] for s in stations)
    aft = min(s[2]-s[3] for s in stations)

    def xy(x, z):
        return round((x-root)/(tip-root)*(w-1)), round((nose-z)/(nose-aft)*(h-1))

    def point(u, v):
        if part in ("tail", "tail_under"):
            return round(u*(w-1)), round(v*(h-1))
        x = root + u*(tip-root)
        for a, b in zip(stations, stations[1:]):
            if x <= b[0]:
                break
        t = (x-a[0])/(b[0]-a[0])
        return xy(x, (a[2]-v*a[3])*(1-t) + (b[2]-v*b[3])*t)

    def span(a, b, v):
        knots = [(s[0]-root)/(tip-root) for s in stations]
        return [point(u, v) for u in [a, *(u for u in knots if a < u < b), b]]

    def band(a, b, start, end, color):
        draw.polygon(span(a, b, start) + span(a, b, end)[::-1], fill=color)

    def stroke(points, color, weight):
        draw.line(points, fill=color, width=max(1, round(weight*SCALE)), joint="curve")

    draw.rectangle((0, 0, w, h), fill=base)
    if not silver and part not in ("under", "tail_under"):
        for polygon, shade in [
            ([(0,-.2),(.26,-.2),(.36,.34),(.21,.60),(0,.39)], .75),
            ([(.18,1.3),(.38,.47),(.59,.66),(.62,1.3)], .58),
            ([(.43,-.3),(.78,-.3),(.68,.57),(.54,.42)], .90),
            ([(.79,.32),(1,.54),(1,1.3),(.66,1.3)], .69),
        ]:
            draw.polygon([point(*p) for p in polygon], fill=mix(base, shadow, shade))
    else:
        for a, b, shade in [(.07,.24,.14),(.32,.54,.07),(.65,.82,.16)]:
            band(a, b, -.06, 1.04, mix(base, shadow, shade))
    band(.01, 1, -.06, .058, mix(base, trim, .24))
    band(.09, .49, .78, 1.05, mix(base, shadow, .23))
    band(.50, .93, .76, 1.05, mix(base, shadow, .48))
    if scheme["stripes"] and part in ("wing", "under"):
        for i, tone in enumerate((trim, ink, trim, ink, trim)):
            band(.397+i*.041, .397+(i+1)*.041, -.1, 1.1, tone)
    band(.90, 1, -.1, 1.1, accent)
    band(.886, .90, -.1, 1.1, (28, 54, 91) if silver else ink)
    seam = mix(shadow, ink, .43)
    light = mix(base, trim, .41)
    for u in (.09,.28,.49,.64,.86,.93):
        stroke([point(u, .055), point(u, 1)], seam, .50)
        stroke([point(u+.006, .06), point(u+.006, .76)], light, .34)
    for a, b, v in [(0,1,.06), (.02,.90,.30), (.09,.49,.78), (.49,.93,.76)]:
        stroke(span(a, b, v), seam, .65 if v > .5 else .40)
        stroke(span(a, b, v+.014), light, .32)
    for u in (.14,.32,.54,.79):
        band(u, u+.024, .735, .81, seam)
        band(u+.004, u+.020, .76, .79, light)
    if part in ("tail", "tail_under"):
        return
    hatches = [(.16,.36,.065), (.34,.51,.092), (.55,.14,.040)]
    if scheme["bomber"]:
        hatches = [(.16,.36,.043), (.36,.51,.051), (.435,.51,.051), (.64,.22,.031)]
    elif scheme["stripes"]:
        hatches = [(.16,.36,.065), (.65,.24,.046)]
    for u, v, width in hatches:
        outline = [point(u+width*du,v+.115*dv) for du,dv in
                   [(0,.2),(.12,0),(.88,0),(1,.2),(1,.8),(.88,1),(.12,1),(0,.8)]]
        draw.polygon(outline, fill=mix(base, shadow, .36))
        stroke(outline+outline[:1], seam, .64)
        stroke(outline[1:3], light, .5)
    if not marked:
        return
    x, z, radius = scheme["marking"]

    def mark(u, v):
        return xy(x + u*radius, z + v*radius)

    if silver or scheme["stars"]:
        navy = (22, 46, 85)
        for length, height, color in [(1.76,.39,navy), (1.64,.27,trim)]:
            draw.rectangle((mark(-length,height), mark(length,-height)), fill=color)
        draw.ellipse((mark(-1,1), mark(1,-1)), fill=navy)
        draw.polygon([mark(r*sin(i*tau/10), r*cos(i*tau/10))
                      for i in range(10) for r in [.92 if i%2 == 0 else .36]], fill=trim)
    else:
        for length, width, color in [(1,.38,ink), (.956,.338,trim), (.952,.19,ink)]:
            draw.rectangle((mark(-length,width), mark(length,-width)), fill=color)
            draw.rectangle((mark(-width,length), mark(width,-length)), fill=color)


def paint_hull(tile, scheme):
    """Paint a nose-to-tail fuselage half, from top seam to belly seam."""
    draw = ImageDraw.Draw(tile)
    width, height = tile.size
    scale = width / 200
    base, shadow, belly, accent, trim, ink = (
        scheme[key] for key in ("base", "shadow", "belly", "accent", "trim", "ink")
    )

    def point(x, y):
        return round(x * (width - 1)), round(y * (height - 1))

    def fill(points, color):
        draw.polygon([point(*p) for p in points], fill=color)

    def line(points, color, weight=.75):
        draw.line([point(*p) for p in points], fill=color, width=max(1, round(scale * weight)))

    def stripe(a, b, color):
        draw.rectangle((point(a, 0), point(b, 1)), fill=color)

    def rivet(x, y):
        cx, cy = point(x, y)
        radius = max(1, round(scale * .41))
        draw.ellipse((cx-radius, cy-radius, cx+radius, cy+radius), fill=mix(shadow, ink, .35))
        draw.point((cx, cy-radius), fill=mix(base, trim, .48))

    def hatch(x, y, w, h):
        corners = [(x+.008,y), (x+w-.008,y), (x+w,y+.035), (x+w,y+h-.035),
                   (x+w-.008,y+h), (x+.008,y+h), (x,y+h-.035), (x,y+.035)]
        fill(corners, mix(base, shadow, .46))
        line(corners + corners[:1], mix(shadow,ink,.50))
        line(corners[:2], mix(base,trim,.55), .60)
        rivet(x+.013, y+h/2)
        rivet(x+w-.013, y+h/2)

    silver = scheme["silver"]
    for row in range(height):
        y = row / (height - 1)
        if silver:
            highlight = max(0, 1 - abs(y-.27)/.31)
            tone = mix(base, trim, highlight * .57)
            tone = mix(tone, shadow, max(0, y-.39) * .68)
            tone = mix(tone, belly, max(0, y-.70) * 1.6)
            tone = mix(tone, trim if row % 7 < 2 else shadow, ((row*17) % 13) * .005)
        else:
            tone = mix(base, shadow, y * .50)
            tone = mix(tone, belly, min(1, max(0, (y-.53)/.22)))
        draw.line(((0,row), (width-1,row)), fill=tone)

    if silver:
        fill([(0,0), (.35,0), (.31,.18), (.23,.255), (.055,.23), (0,.145)], (37,52,66))
        line([(0,.145), (.055,.23), (.23,.255), (.31,.18)], mix(ink,shadow,.45), .7)
        for a,b,y in ((.09,.24,.68), (.29,.47,.27), (.48,.69,.76), (.73,.92,.35)):
            line([(a,y), (b,y)], mix(base,trim,.42), .53)
    else:
        for shape, color in [
            ([(.02,0),(.27,0),(.33,.22),(.25,.36),(.19,.62),(.13,.5),(.074,.36)], mix(base,shadow,.68)),
            ([(.39,0),(.53,0),(.57,.20),(.49,.34),(.44,.62),(.36,.44),(.42,.26)], mix(base,trim,.14)),
            ([(.57,0),(.80,0),(.84,.24),(.77,.52),(.67,.62),(.71,.38),(.63,.29)], mix(base,shadow,.75)),
            ([(.87,0),(1,0),(1,.49),(.93,.60),(.90,.37),(.84,.23)], mix(base,trim,.12)),
        ]:
            fill(shape, color)
        line([(0,.71), (.20,.74), (.44,.70), (.71,.73), (1,.71)], mix(belly,shadow,.22), .8)

    if scheme["cowling"] == "checks":
        stripe(0, .105, accent)
        for i in range(3):
            for j in range(i % 2, 8, 2):
                draw.rectangle((point(.035*i, j/8), point(.035*(i+1), (j+1)/8)), fill=ink)
    elif scheme["cowling"] == "solid":
        stripe(0, .159, accent)
        stripe(.152, .159, ink)
    elif scheme["cowling"] == "ring":
        stripe(0, .047, accent)
        stripe(.047, .064, ink)
    elif scheme["cowling"] == "mottle":
        for i in range(49):
            x = .04 + ((i*29) % 53)/58
            y = .37 + ((i*17) % 19)/60
            draw.ellipse((point(x,y),point(x+.012+(i%3)*.006,y+.057)),
                         fill=mix(shadow, base, .15*(i%4)))
    stripe(.815, .871, accent)
    stripe(.819, .828, mix(accent,trim,.17))
    stripe(.863, .871, mix(accent,shadow,.28))
    for x in (.064, .185, .386, .552, .737, .881, .944):
        line([(x,0),(x+.002,.40),(x,1)], mix(shadow,ink,.36), .62)
        line([(x+.004,.10),(x+.006,.39),(x+.004,.81)], mix(base,trim,.29), .59)
        for y in (.16,.35,.59,.78):
            rivet(x+.009, y)
    if not scheme["bomber"]:
        hatch(.112,.435,.048,.125)
        hatch(.436,.57,.082,.14)
        hatch(.889,.32,.045,.18)
        fill([(.239,.36), (.315,.36), (.310,.50), (.234,.50)], mix(shadow,ink,.60))
        for x in (.246,.256,.266,.276,.286,.296,.306):
            line([(x,.374),(x-.004,.486)], mix(base,trim,.33), .64)

    if scheme["bomber"]:
        for x, y, w in [(.039,.44,.032), (.105,.35,.026), (.138,.35,.026),
                        (.171,.35,.026), (.605,.36,.047), (.74,.41,.026)]:
            draw.rectangle((point(x,y), point(x+w,y+.206)), fill=ink)
            draw.rectangle((point(x+.004,y+.019), point(x+w-.004,y+.18)), fill=scheme["glass"])
            line([(x+.004,y+.02), (x+w-.004,y+.02)], trim, .55)
        stripe(.882, .922, accent)
    # Symmetric stencils read the same way on both mirrored sides.
    numerals = {"0": ("111","101","101","101","111"), "1": ("010",)*5,
                "8": ("111","101","111","101","111")}
    for digit, number in enumerate(scheme["code"]):
        for row, pattern in enumerate(numerals[number]):
            for col, bit in enumerate(pattern):
                if bit == "1":
                    x, y = .604 + .037 * digit + .009 * col, .346 + .068 * row
                    draw.rectangle((point(x+.002, y+.014), point(x+.011, y+.082)), fill=ink)
                    draw.rectangle((point(x,y), point(x+.009, y+.068)), fill=mix(trim,belly,.23))


def paint_details(tile, part, scheme):
    """Paint an aircraft detail tile in its established UV orientation."""
    draw = ImageDraw.Draw(tile)
    width, height = tile.size
    base, shadow, belly, accent, trim, glass, ink = (
        scheme[key] for key in ("base", "shadow", "belly", "accent", "trim", "glass", "ink")
    )

    def point(x, y):
        return round(x * (width - 1)), round(y * (height - 1))

    def fill(points, color):
        draw.polygon([point(*p) for p in points], fill=color)

    def stripe(a, b, color):
        draw.rectangle((point(a, 0), point(b, 1)), fill=color)

    def line(points, color, weight=.8):
        draw.line([point(*p) for p in points], fill=color, width=max(1, round(SCALE * weight)))

    def seam(points, weight=.7):
        line(points, mix(shadow, ink, .41), weight)

    def rivet(x, y):
        cx, cy = point(x, y)
        draw.ellipse((cx - 2, cy - 2, cx + 2, cy + 2), fill=mix(shadow, ink, .60))
        draw.point((cx, cy - 1), fill=mix(base, trim, .48))

    def hatch(x, y, w, h):
        cut = min(.018, w / 4)
        corners = [(x+cut,y), (x+w-cut,y), (x+w,y+cut), (x+w,y+h-cut),
                   (x+w-cut,y+h), (x+cut,y+h), (x,y+h-cut), (x,y+cut)]
        fill(corners, mix(base, shadow, .38))
        seam(corners + corners[:1], .58)
        line(corners[:2], mix(base, trim, .29), .7)
        rivet(x + .027, y + h/2)
        rivet(x + w - .027, y + h/2)

    for row in range(height):
        y = row / (height - 1)
        if part == "fin":
            tone = mix(base, shadow, y * .21)
        else:
            tone = mix(base, shadow, min(1, y * 1.36) * .70)
            tone = mix(tone, belly, max(0, (y - .48) / .52))
        draw.line(((0, row), (width - 1, row)), fill=tone)

    if part in ("nose", "turret", "ball"):
        # The B-17's glazed nose and rotating turrets wrap all the way underneath.
        for y in range(height):
            tone = mix(glass, trim, .40*(1-y/height)**3)
            draw.line(((0,y),(width-1,y)), fill=tone)
        for x in (.12, .53, .9):
            line([(x,0),(x,1)], ink, 1.45)
            line([(x,0),(x,1)], base, .9)
        for y in (.32,.66):
            line([(0,y),(1,y)], ink, 1.45)
            line([(0,y),(1,y)], base, .9)
        stripe(.93, 1, base)
    elif part == "canopy":
        glazing = [(0.01,0), (.98,0), (.95,.30), (.85,.51), (.69,.60), (.29,.60), (.12,.49)]
        fill(glazing, mix(shadow, ink, .40))
        field = [(.048,0), (.947,0), (.92,.28), (.827,.48), (.675,.555), (.306,.555), (.147,.46)]
        fill(field, glass)
        fill([(.048,0), (.947,0), (.925,.237), (.78,.29), (.57,.23), (.31,.23), (.124,.35)],
             mix(glass, trim, .32))
        fill([(.148,.46), (.306,.555), (.675,.555), (.827,.48), (.854,.42), (.61,.48), (.26,.48)],
             mix(glass, ink, .27))
        for bar in [[(.205,0), (.265,0), (.319,.565), (.276,.565)],
                    [(.726,0), (.777,0), (.733,.565), (.687,.565)]]:
            fill(bar, base)
            line((bar[0], bar[-1]), mix(trim, base, .47), .78)
        line(field[1:] + field[:1], mix(base, trim, .34), .72)
        seam([(.112,.61), (.29,.665), (.68,.665), (.86,.60)], .64)
        if scheme["bomber"]:
            for u in (.39, .59):
                line([(u,0),(u-.045,.56)], base, 1.8)
        for x in (.31, .49, .67):
            rivet(x, .64)
    elif part == "engine" and scheme["stripes"]:
        # P-38 twin booms carry the invasion stripes aft of the wing.
        fill([(0,0),(.32,0),(.29,.19),(.03,.24)], (55, 69, 60))
        for x in (.035, .20, .33, .50, .74, .91):
            seam([(x,0),(x,1)], .55)
        hatch(.075,.29,.098,.23)
        for i, tone in enumerate((trim, ink, trim, ink, trim)):
            stripe(.53+i*.036, .53+(i+1)*.036, tone)
    elif part == "engine" and scheme["bomber"]:
        # Paint the cowling lip and cooling flaps around the four radials.
        stripe(0, .089, accent)
        fill([(.09,0),(.46,0),(.32,.23),(.09,.26)], (64, 78, 70))
        for u in (.09,.28,.35,.65):
            seam([(u,0),(u,1)])
        for i in range(13):
            line([(.28,i/12),(.35,i/12)], ink, .6)
        hatch(.43,.33,.15,.23)
    elif part == "engine":
        for start, end, color in [
            (0,.021,ink), (.021,.045,mix(base,trim,.59)), (.045,.082,mix(base,shadow,.30)),
            (.84,.895,mix(shadow,ink,.18)), (.895,.944,mix(trim,shadow,.46)),
            (.944,.961,mix(shadow,ink,.38)), (.961,.987,mix(trim,shadow,.34)), (.987,1,ink),
        ]:
            stripe(start, end, color)
        for x in (.088, .31, .74, .837):
            seam([(x,0), (x,1)])
        for y in (.16, .43, .73):
            line([(.76,y), (.838,y)], mix(shadow,ink,.30), .62)
            line([(.849,y), (.935,y)], mix(shadow,ink,.48), .66)
        hatch(.39, .31, .25, .28)
        for x in (.103, .325, .726):
            for y in (.22, .61, .82):
                rivet(x, y)
    elif part == "radiator":
        stripe(0, 1, belly)
        for x in (.12, .18, .24, .30, .36):
            line([(x,.35),(x,.91)], shadow, 1)
    elif part == "blister":
        seam([(.18,0),(.18,1)])
    elif part == "tank":
        for x in (.15, .41, .70, .87):
            seam([(x,0), (x,1)], .62)
        line([(0,.47), (1,.47)], mix(base,shadow,.62), .65)
        hatch(.49, .15, .16, .24)
        line([(.22,.12), (.39,.12)], mix(base,trim,.27), .73)
        line([(.73,.12), (.83,.12)], mix(base,trim,.27), .73)
    elif part == "spinner":
        stripe(0, .39, mix(accent, base, .24))
        stripe(.89, 1, mix(shadow, ink, .19))
        line([(.39,0), (.39,1)], mix(base,shadow,.70), .77)
        seam([(.86,0), (.86,1)])
        line([(.9,0), (.9,1)], mix(trim,base,.38), .63)
        for y in (.19, .54, .86):
            rivet(.93, y)
    elif part == "fin":
        fill([(0,.16), (.37,.09), (.54,.37), (.41,.62), (.47,1), (0,1)], mix(base,shadow,.34))
        fill([(.74,0), (1,0), (1,1), (.75,1), (.79,.58)], mix(base,shadow,.53))
        if scheme["rudder"]:
            stripe(.70, 1, accent)
        if scheme["bomber"]:
            fill([(0,.37),(1,.37),(1,.6),(0,.6)], accent)
            fill([(.27,.29),(.47,.055),(.68,.29)], ink)
            fill([(.34,.26),(.47,.115),(.60,.26)], trim)
        stripe_color = accent if not scheme["silver"] or scheme["stars"] else (32, 61, 98)
        draw.rectangle((point(0,0), point(1,.13)), fill=stripe_color)
        seam([(.75,0), (.79,.58), (.75,1)], .86)
        line([(.78,0), (.82,.58), (.78,1)], mix(base,trim,.20), .68)
        seam([(0,.85), (.77,.85)])
        hatch(.28, .62, .18, .16)
        for y in (.22, .46, .71):
            rivet(.84, y)


def paste_padded(atlas, tile, x, y):
    """Extend boundary texels through the margin before downsampling."""
    pad = 2*SCALE
    w, h = tile.size
    padded = Image.new("RGB", (w+2*pad, h+2*pad))
    padded.paste(tile, (pad, pad))
    for src, dst in [(0, 0), (w-1, w+pad)]:
        edge = tile.crop((src, 0, src+1, h))
        padded.paste(edge.resize((pad, h)), (dst, pad))
    for src, dst in [(pad, 0), (h+pad-1, h+pad)]:
        edge = padded.crop((0, src, w+2*pad, src+1))
        padded.paste(edge.resize((w+2*pad, pad)), (0, dst))
    atlas.paste(padded, (x*SCALE, y*SCALE))


def occlusion(baker, mesh, uvs):
    """Trace against every triangle, but shade only the unwrapped surfaces."""
    data = bytearray(struct.pack("=I", len(uvs)))
    for face, coords in uvs.items():
        for i, (u, v) in zip(face, coords):
            xy = (u*256, (1-v)*256) if face in mesh.charts else (0, 0)
            data.extend(struct.pack("=5f", *mesh.points[i], *xy))
    result = subprocess.run([baker], input=data, stdout=subprocess.PIPE, check=True)
    mask = Image.frombytes("L", (256, 256), result.stdout)
    return mask.filter(ImageFilter.GaussianBlur(.82)).resize((SIZE, SIZE), Image.Resampling.BICUBIC)


def paint_skin(stem, mesh, triangles, palette, guides, baker):
    scheme = SCHEMES[stem.name]
    atlas = Image.new("RGB", (SIZE, SIZE), scheme["ink"])
    # Mutually exclusive fittings reuse the same space on different aircraft.
    layout = dict(CHARTS, nose=CHARTS["tank"], radiator=CHARTS["engine"],
                  blister=CHARTS["aft_spinner"])
    charts = mesh.charts.copy()
    if scheme["stars"]:
        layout.update(ASYMMETRIC_WINGS)
        for face, part in mesh.charts.items():
            span = sum(mesh.points[i][0] for i in face)
            if (part == "wing" and span < 0) or (part == "under" and span > 0):
                charts[face] += "_plain"
    occupied = set()
    for chart in sorted(set(charts.values())):
        x, y, w, h = layout[chart]
        if (x, y) in occupied:
            raise ValueError(f"{stem.name}: shared texture space for {chart}")
        occupied.add((x, y))
        part = chart.removesuffix("_plain")
        tile = Image.new("RGB", ((w-4)*SCALE, (h-4)*SCALE))
        if part in ("wing", "under", "tail", "tail_under"):
            paint_wing(tile, part, scheme, mesh.plan, chart == part)
        elif part == "aft_spinner":
            paint_details(tile, "spinner", scheme)
            tile = tile.transpose(Image.Transpose.FLIP_LEFT_RIGHT)
        elif part == "hull":
            paint_hull(tile, scheme)
        else:
            paint_details(tile, part, scheme)
        paste_padded(atlas, tile, x, y)

    # Small hardware and end caps sample solid swatches in the same material.
    swatches = {}
    for i, (name, rgb) in enumerate(palette.items()):
        x, y = 236 + (i % 2)*10, 184 + (i // 2)*10
        color = tuple(round(v*255) for v in rgb)
        atlas.paste(color, (x*SCALE, y*SCALE, (x+10)*SCALE, (y+10)*SCALE))
        swatches[name] = (x, y, 10, 10)

    uvs = {}
    for face, material in triangles.items():
        chart = charts.get(face)
        if chart:
            x, y, w, h = layout[chart]
            coords = [mesh.uv[i] for i in face]
        else:
            x, y, w, h = swatches[material]
            coords = [(.3,.3), (.7,.3), (.5,.7)]
        uvs[face] = [((x+2.25+u*(w-4.5))/256, 1-(y+2.25+v*(h-4.5))/256) for u, v in coords]
    ao = occlusion(baker, mesh, uvs)
    if guides:
        guides.mkdir(parents=True, exist_ok=True)
        ao.save(guides / f"{stem.name}-ao.png")
        atlas.save(guides / f"{stem.name}-paint.png")
        guide = Image.new("RGBA", atlas.size)
        draw = ImageDraw.Draw(guide)
        for coords in uvs.values():
            draw.line([(round(u*SIZE), round((1-v)*SIZE)) for u, v in coords+coords[:1]],
                      fill=(255, 115, 64, 230), width=2)
        guide.save(guides / f"{stem.name}-uv.png")
    atlas = ImageChops.multiply(atlas, ao.convert("RGB"))
    atlas.resize((512, 512), Image.Resampling.LANCZOS).save(stem.with_suffix(".png"))
    return uvs
