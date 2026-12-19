"""Create the Signal Breach marine studies with the robot USDZ pipeline.

Run python3 marines.py OUTPUT [SUIT ...] with Pillow and the Xcode USD tools.
"""
import math
import sys
from dataclasses import dataclass
from pathlib import Path

from PIL import Image, ImageDraw

sys.path.insert(0, str(Path(__file__).resolve().parents[2] / "Tools"))
from enemy_mesh import EnemyMesh, Island, Layout, package_model, rigid, section


@dataclass(frozen=True)
class Suit:
    name: str
    enamel: str
    panel: str
    rim: str
    light: str
    mask: str
    shoulder: str
    pack: str
    bulk: float


SUITS = [
    Suit("Bulwark", "22616b", "f09922", "b3c9c4", "42faff", "split", "bell", "stack", 1.04),
    Suit("Relay", "ebede3", "2354ad", "ff6930", "ff5815", "blade", "layered", "aerial", .91),
    Suit("Foundry", "b92c19", "373e46", "ffad28", "ffb316", "grille", "mantle", "smokestack", 1.12),
    Suit("Mantis", "687643", "292f2a", "ddfb58", "beff28", "scope", "layered", "radio", .94),
    Suit("Riptide", "254ca1", "c0dfe0", "ffbf49", "42dbff", "bubble", "bell", "turbine", .99),
    Suit("Warden", "313342", "ddd5bd", "b03428", "ff2b13", "spine", "mantle", "fins", 1.06),
]

(HELM, CHEST, NUMBER, SIGNAL, TOP, SIDE, JOINT, BELLY,
 THIGH, SHIN, BOOT, HAND, HIP, PACK, PORT, CUFF) = range(16)


def color(code):
    return tuple(bytes.fromhex(code))


def shade(c, scale):
    return tuple(max(0, min(255, round(v*scale))) for v in c)


def paint(suit):
    """Four by four shared 60-texel panels with two texels of bleed on each edge."""
    a, b, t, glow = map(color, (suit.enamel, suit.panel, suit.rim, suit.light))
    dark, iron, steel, white = map(color, ("101824", "354150", "8ca0aa", "fffae5"))
    atlas = Image.new("RGB", (256, 256))

    def panel(x, y, w, h, fill, cut=3):
        cut = min(cut, w//2, h//2)
        r, f = x+w-1, y+h-1
        draw.polygon([(x+cut, y), (r-cut, y), (r, y+cut), (r, f-cut),
                      (r-cut, f), (x+cut, f), (x, f-cut), (x, y+cut)], fill)
        draw.line((x+cut, y, r-cut, y), shade(fill, 1.42))
        draw.line((x+cut, f, r-cut, f), shade(fill, .48))

    def rivet(x, y):
        draw.ellipse((x-1, y-1, x+1, y+1), dark)
        draw.point((x, y), steel)

    def grille(x, y, w, count):
        panel(x, y, w, count*4+3, dark)
        for i in range(count):
            draw.line((x+3, y+2+i*4, x+w-4, y+2+i*4), steel)
            draw.line((x+3, y+3+i*4, x+w-4, y+3+i*4), iron)

    def optic(x, y, r):
        for size, ink in [(r+4, dark), (r+3, steel), (r+2, dark), (r, glow), (r//2, white)]:
            draw.ellipse((x-size, y-size, x+size, y+size), ink)

    def mirror(points, ink):
        for s in (-1, 1):
            draw.polygon([(30+s*x, y) for x, y in points], ink)

    for index in range(16):
        base = {SIGNAL: b, JOINT: dark, BELLY: dark, HIP: iron, HAND: dark, PORT: iron}.get(index, a)
        tile = Image.new("RGB", (60, 60), base)
        draw = ImageDraw.Draw(tile)
        if index == HELM:
            panel(2, 14, 56, 44, iron, 9)
            panel(5, 15, 50, 37, dark, 9)
            mirror([(0, 0), (28, 0), (28, 12), (0, 20)], shade(a, 1.32))
            mirror([(0, 20), (27, 12), (23, 16), (0, 22)], steel)
            mirror([(9, 41), (28, 27), (28, 55), (11, 58)], b)
            for x in (8, 46):
                grille(x, 38, 9, 3)
            if suit.mask == "scope":
                optic(22, 27, 8)
                optic(40, 23, 4)
                optic(40, 36, 3)
                grille(20, 42, 18, 3)
            elif suit.mask == "spine":
                mirror([(4, 9), (24, 2), (25, 30), (10, 52), (4, 51)], b)
                panel(26, 5, 9, 48, dark)
                panel(29, 11, 3, 32, glow)
                draw.line((30, 13, 30, 35), white)
            elif suit.mask == "bubble":
                panel(4, 12, 52, 33, dark, 10)
                panel(7, 15, 46, 26, shade(glow, .44), 8)
                panel(9, 17, 42, 15, glow, 6)
                draw.line((14, 19, 34, 19), white, 2)
                grille(21, 44, 18, 2)
            else:
                mirror([(1, 25), (22, 19), (19, 28), (3, 31)], glow)
                mirror([(3, 26), (20, 21), (18, 23), (3, 28)], white)
                if suit.mask == "grille":
                    panel(16, 33, 29, 24, dark)
                    for x in range(19, 44, 4):
                        draw.line((x, 36, x, 53), steel, 2)
                elif suit.mask == "blade":
                    mirror([(0, 38), (20, 30), (6, 55), (0, 58)], b)
                    mirror([(0, 38), (18, 32), (0, 41)], steel)
                else:
                    panel(20, 33, 21, 25, a, 6)
                    grille(22, 37, 17, 4)
                    panel(27, 0, 7, 12, b)
        elif index == CHEST:
            panel(0, 0, 60, 60, shade(a, .65), 7)
            mirror([(0, 15), (29, 5), (29, 36), (0, 48)], dark)
            mirror([(0, 12), (29, 2), (29, 30), (0, 44)], a)
            mirror([(0, 10), (29, 0), (28, 4), (0, 13)], shade(a, 1.65))
            mirror([(0, 35), (29, 23), (29, 31), (0, 44)], b)
            mirror([(0, 43), (29, 30), (29, 32), (0, 45)], steel)
            for x in (10, 46):
                for i in range(3):
                    draw.line((x+i*2, 13, x+i*2-2, 20), dark)
            if suit.shoulder == "mantle":
                panel(21, 10, 19, 37, dark)
                grille(22, 23, 17, 4)
                panel(25, 16, 11, 4, glow)
            elif suit.shoulder == "layered":
                panel(15, 21, 31, 12, dark)
                for x in (19, 27, 35):
                    panel(x, 24, 5, 6, glow)
            else:
                for r, ink in [(12, dark), (9, steel), (7, dark), (5, glow), (2, white)]:
                    draw.polygon([(30-r, 28), (30, 28-r), (30+r, 28), (30, 28+r)], ink)
            grille(19, 47, 22, 2)
        elif index in (NUMBER, SIGNAL):
            ink = dark if sum(base) > 475 else white
            panel(0, 43, 60, 17, dark)
            panel(0, 45, 60, 11, b if index == NUMBER else a)
            draw.line((0, 56, 59, 56), steel, 2)
            if index == NUMBER:
                for y, row in enumerate(["1110111", "1010001", "1010010", "1010010", "1110010"]):
                    for x, ch in enumerate(row):
                        if ch == "1":
                            draw.rectangle((16+x*4, 15+y*4, 19+x*4, 18+y*4), ink)
                draw.line((12, 24, 46, 24), base)
            else:
                for y in [12, 23]:
                    mirror([(0, y), (15, y+6), (15, y+13), (0, y+7)], ink)
            for x in (8, 51):
                rivet(x, 39)
                rivet(x, 49)
        elif index == TOP:
            panel(4, 4, 52, 52, shade(a, .6), 11)
            panel(5, 5, 50, 49, a, 10)
            panel(24, 0, 12, 60, b)
            panel(37, 0, 3, 60, t)
            for x in (13, 46):
                for y in (13, 46):
                    rivet(x, y)
        elif index == SIDE:
            panel(4, 2, 52, 55, shade(a, .68), 7)
            panel(6, 3, 48, 51, a, 7)
            grille(14, 11, 32, 4)
            panel(0, 39, 60, 10, b)
            for x in (11, 48):
                rivet(x, 34)
        elif index == JOINT:
            for y in range(2, 60, 8):
                panel(0, y, 60, 6, iron)
        elif index == BELLY:
            for y in range(0, 60, 15):
                panel(0, y, 60, 12, iron)
                panel(13, y, 34, 15, a)
                for x in (17, 42):
                    rivet(x, y+5)
        elif index in (THIGH, SHIN, CUFF):
            panel(0, 0, 60, 60, iron)
            panel(2, 1, 56, 53, shade(a, .66), 7)
            panel(5, 3, 50, 50, a, 8)
            panel(0, 51, 60, 7, dark)
            panel(0, 55, 60, 4, steel)
            if index == THIGH:
                panel(0, 3, 60, 9, b)
                mirror([(12, 13), (15, 13), (21, 48), (18, 48)], shade(a, .52))
            elif index == SHIN:
                panel(8, 0, 44, 24, dark, 7)
                panel(10, 0, 40, 21, b, 7)
                mirror([(0, 15), (10, 9), (10, 13), (0, 18)], t)
                grille(20, 39, 20, 2)
            else:
                panel(0, 2, 60, 13, b)
                grille(16, 19, 28, 3)
                panel(21, 37, 18, 5, glow)
            for x in (11, 48):
                rivet(x, 44)
        elif index == BOOT:
            panel(0, 0, 60, 15, b)
            panel(0, 15, 60, 30, a)
            panel(0, 45, 60, 15, dark)
            for x in range(0, 60, 10):
                panel(x, 49, 8, 11, iron)
        elif index == HAND:
            panel(4, 0, 52, 27, a, 6)
            for x in range(2, 59, 15):
                panel(x, 27, 12, 26, iron)
                panel(x+1, 28, 10, 10, steel)
                draw.line((x, 44, x+12, 44), dark, 2)
        elif index == HIP:
            panel(0, 0, 60, 60, dark)
            panel(0, 1, 60, 26, iron)
            for x in (1, 13, 37, 49):
                panel(x, 3, 10, 18, a)
                rivet(x+5, 14)
            panel(21, 2, 18, 23, steel)
            panel(23, 5, 14, 17, dark)
            panel(26, 8, 8, 11, b)
            panel(17, 27, 26, 30, a, 8)
        elif index == PACK:
            panel(2, 1, 56, 58, shade(a, .52))
            panel(5, 2, 50, 54, a)
            panel(10, 5, 40, 12, b)
            panel(17, 9, 26, 4, glow)
            grille(12, 19, 36, 6)
            for x in (10, 49):
                rivet(x, 48)
        else:
            for r, ink in [(29, b), (25, steel), (22, dark)]:
                draw.ellipse((30-r, 30-r, 30+r, 30+r), ink)
            for i in range(12):
                theta = i*math.tau/12
                draw.line((30+7*math.sin(theta), 30+7*math.cos(theta),
                           30+19*math.sin(theta+.29), 30+19*math.cos(theta+.29)), iron, 3)
            optic(30, 30, 4)

        # Broad shading keeps the panels readable without speckling at game scale.
        for y in range(60):
            for x in range(60):
                ink = tile.getpixel((x, y))
                if ink in (glow, white):
                    continue
                edge = min(x, 59-x, y, 59-y)
                light = 1.12-.24*y/60 + .13*math.cos((x-30)*.088)
                tile.putpixel((x, y), shade(ink, light * min(1, .65+edge*.1)))
        for y in range(64):
            for x in range(64):
                atlas.putpixel((64*(index%4)+x, 64*(index//4)+y),
                               tile.getpixel((min(59, max(0, x-2)), min(59, max(0, y-2)))))
    return atlas


def world(point):
    """The modeler uses Z up and looks toward -Y. Robot assets face +Z with Y up."""
    x, y, z = point
    return x, z, -y


class Marine:
    def __init__(self, suit):
        self.mesh = EnemyMesh(suit.name, "Pelvis", world((0, 0, 1.14)))
        self.tiles = [self.mesh.chart(str(i), "armor") for i in range(16)]

    def joint(self, name, point):
        return self.mesh.joint(name, world(point))

    def shell(self, bone, origin, rings, front, sides=8, flank=SIDE, rear=SIDE, top=TOP,
              angles=(0, 0, 0), bevel=.34, front_range=(0, 1)):
        """Wrap a panel continuously across the corner facets of each armor piece."""
        pitch, roll, yaw = map(math.radians, angles)

        def rotate(x, y, angle):
            c, s = math.cos(angle), math.sin(angle)
            return c*x-s*y, s*x+c*y

        def place(x, y, z):
            y, z = rotate(y, z, pitch)
            z, x = rotate(z, x, roll)
            x, y = rotate(x, y, yaw)
            return world((x+origin[0], y+origin[1], z+origin[2]))

        def emit(tile, points, uv, center):
            self.tiles[tile].extend(points, [rigid(bone)]*len(points),
                                    [(59*x, 59*y) for x, y in uv], center)

        if sides == 12:
            # A broad central facet carries the visor. The corners follow the dome.
            f = 1-bevel
            arc = [(-f, -1), (f, -1), (.755, -.755)]
            outline = []
            for _ in range(4):
                outline.extend(arc)
                arc = [(-y, x) for x, y in arc]
        else:
            outline = [(x, y) for x, y, _ in section(1, 1, 0, bevel, sides=sides)]
        rows, centers, heights = [], [], []
        for z, w, d, *offset in rings:
            y = offset[0] if offset else 0
            rows.append([place(w*x, d*v+y, z) for x, v in outline])
            centers.append(place(0, y, z))
            heights.append((rings[-1][0]-z)/(rings[-1][0]-rings[0][0]))
        for row in range(len(rows)-1):
            center = tuple((a+b)*.5 for a, b in zip(centers[row], centers[row+1]))
            for i in range(sides):
                j = (i+1) % sides
                # Every pair of opposite panels shares the same proportions.
                tile = front if i == 0 else rear if i == sides//2 else flank
                u, v = 0, 1
                if sides == 6 and i % 3:
                    u = .5 if i % 3 == 2 else 0
                    v = u + .5
                if sides == 8 and i % 4 != 2:
                    tile = front if i in (7, 0, 1) else rear
                    u, v = {3: (0, .18), 0: (.18, .82), 1: (.82, 1)}[i % 4]
                if sides == 12:
                    tile = (front, flank, rear, flank)[((i+1)//3) % 4]
                    u, v = {2: (0, .28), 0: (.28, .72), 1: (.72, 1)}[i % 3]
                low, high = heights[row], heights[row+1]
                if tile == front:
                    start, end = front_range
                    low, high = start+(end-start)*low, start+(end-start)*high
                emit(tile, [rows[row][i], rows[row][j], rows[row+1][j], rows[row+1][i]],
                     [(u, low), (v, low), (v, high), (u, high)], center)
        cap = [(.5+x*.5, .5+y*.5) for x, y in outline]
        emit(JOINT, rows[0], cap, centers[-1])
        emit(top, rows[-1], cap, centers[0])

    def export(self, output, suit):
        for tile in self.tiles:
            tile.bounds = (0, 0, 59, 59)
        islands = tuple(Island(64*(i%4)+2.5, 64*(i//4)+2.5) for i in range(16))
        atlas = paint(suit)
        atlas.save(output / (suit.name+".png"), optimize=True)
        package_model(self.mesh, Layout(1, islands), output / (suit.name+".usdz"), atlas)


def power_pack(m, suit, chest):
    m.shell(chest, (0, .31, 1.72), [(-.32, .21, .134), (.254, .239, .155),
            (.355, .183, .122)], SIDE, rear=PACK)
    for s in (-1, 1):
        p = (s*.262, .323, 1.983)
        if suit.pack in ("turbine", "stack"):
            r = .167 if suit.pack == "turbine" else .13
            m.shell(chest, p, [(-.19, r*.78, r*.78), (-.143, r, r), (.193, r, r)], CUFF, 12,
                    top=PORT, angles=(-71, 0, -s*14), bevel=.72)
        elif suit.pack in ("aerial", "radio"):
            h = .416 if suit.pack == "aerial" else .455 if s > 0 else .19
            w = .045 if suit.pack == "aerial" else .024
            m.shell(chest, p, [(-.35, .092, .137), (.068, .101, .129),
                    (.125, w*1.35, .074), (h, w, .054)], THIGH, 8, rear=CUFF, angles=(-7, s*14, 0))
        else:
            width, height = (.12, .286) if suit.pack == "smokestack" else (.064, .334)
            m.shell(chest, p, [(-.389, .093, .125), (.05, width, .141),
                    (height-.041, width, .142), (height, width*.76, .12)], CUFF,
                    8, rear=PACK, top=PORT, angles=(-8, s*7, 0))


def limbs(m, suit, s, suffix):
    k = suit.bulk
    hip, knee = (s*.182, 0, 1.132), (s*.274, -.084*s, .696)
    foot = (s*.344, -.084*s, 0)
    thigh = m.joint("Thigh"+suffix, hip)
    shin = m.joint("Shin"+suffix, knee)
    ankle = m.joint("Foot"+suffix, (foot[0], foot[1], .171))
    m.shell(thigh, hip, [(-.461, .129, .135), (-.189, .179*k, .184), (.036, .152*k, .151)],
            THIGH, angles=(-11*s, -12*s, s*9), rear=JOINT)
    m.shell(shin, knee, [(-.55, .17*k, .175), (-.507, .191*k, .205),
            (-.157, .163*k, .183), (.054, .131*k, .145)], SHIN, angles=(0, -8*s, s*9),
            rear=JOINT, front_range=(.4, 1))
    m.shell(shin, (knee[0], knee[1]-.162, knee[2]), [(-.13, .106, .052), (.108, .146, .071)],
            SHIN, 6, flank=JOINT, top=JOINT, angles=(0, 0, s*9), front_range=(0, .4))
    m.shell(ankle, foot, [(0, .169*k, .257, -.067), (.12, .17*k, .249, -.067),
            (.166, .16*k, .221, -.058),
            (.234, .135*k, .151)], BOOT, 8, flank=BOOT, rear=BOOT, angles=(0, 0, 14*s))

    shoulder = (s*.442*k, 0, 1.826)
    elbow = (s*(.442*k+.124), .037, 1.45)
    wrist = (elbow[0]+s*.03, -.143, 1.134)
    upper = m.joint("UpperArm"+suffix, shoulder)
    lower = m.joint("Forearm"+suffix, elbow)
    hand = m.joint("Wrist"+suffix, wrist)
    m.shell(upper, shoulder, [(-.427, .129, .135), (-.237, .155*k, .157), (.046, .14*k, .14)], JOINT,
            flank=JOINT, rear=JOINT, angles=(6, -s*18, 0))
    profiles = {
        "bell": [(-.19, .229, .241), (-.156, .26, .269), (.065, .243, .256),
                 (.176, .188, .194), (.228, .105, .112)],
        "layered": [(-.203, .264, .247), (-.156, .283, .257), (-.055, .221, .224),
                    (.01, .253, .234), (.178, .139, .149)],
        "mantle": [(-.198, .235, .239), (-.159, .262, .27), (.14, .246, .253),
                   (.213, .213, .214), (.248, .167, .17)],
    }
    m.shell(upper, shoulder, [(z, w*k, d*k) for z, w, d in profiles[suit.shoulder]],
            NUMBER if s > 0 else SIGNAL, 12, angles=(0, -s*12, s*26), bevel=.68)
    m.shell(lower, elbow, [(-.39, .115, .121), (-.114, .161*k, .16), (.014, .135, .138)],
            CUFF, angles=(-30, -s*4, s*10), rear=JOINT)
    m.shell(hand, wrist, [(-.203, .092, .097), (-.104, .114, .12), (.015, .099, .107)],
            HAND, 6, flank=JOINT, rear=HAND, angles=(-18, s*6, s*24))


def model(suit, output):
    m = Marine(suit)
    chest = m.joint("Chest", (0, 0, 1.36))
    helmet = m.joint("Helmet", (0, -.063, 1.89))
    m.shell(0, (0, 0, 1.18), [(-.173, .192, .161), (.032, .334, .21), (.161, .325, .208)],
            HIP, flank=JOINT, rear=BELLY)
    m.shell(chest, (0, 0, 1.4), [(-.13, .247, .197), (.006, .242, .187), (.177, .312, .237)], BELLY,
            flank=JOINT, rear=BELLY)
    m.shell(chest, (0, 0, 1.695), [(-.207, .263, .212), (-.13, .332, .26),
            (.047, .413*suit.bulk, .32, -.027), (.166, .395*suit.bulk, .282, -.018),
            (.237, .326*suit.bulk, .237)], CHEST)
    m.shell(chest, (0, -.034, 1.935), [(-.03, .254, .218), (.037, .229, .213)],
            JOINT, flank=JOINT, rear=JOINT, top=JOINT)
    wide = suit.mask in ("bubble", "grille")
    dome = .135 if wide else .093
    m.shell(helmet, (0, -.093, 1.907), [(0, .114, .148), (.087, .154, .188, -.03),
            (.146, .174, .209, -.018), (.232, .177, .201), (.303, .161 if wide else .139, .164),
            (.347, dome, .118, .009)], HELM, 12, angles=(0, 0, 8), bevel=.67)
    power_pack(m, suit, chest)
    for side, suffix in [(-1, "_R"), (1, "_L")]:
        limbs(m, suit, side, suffix)
    m.export(output, suit)


if __name__ == "__main__":
    directory = Path(sys.argv[1]).resolve()
    directory.mkdir(parents=True, exist_ok=True)
    for design in SUITS:
        if len(sys.argv) < 3 or design.name in sys.argv[2:]:
            print(design.name, end=" ")
            model(design, directory)
