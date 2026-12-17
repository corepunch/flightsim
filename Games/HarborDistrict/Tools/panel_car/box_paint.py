"""One clamped body atlas per finish, shared by both box-car detail levels."""
from functools import lru_cache
import math
from pathlib import Path

from PIL import Image, ImageChops, ImageDraw, ImageOps

from panel_car_lamps import FACES
from .box_detail import details
from .layout import ARCH_RADIUS, RADIUS
from .vectors import cross, dot, sub, unit

# The four patches have two texels of bleed on each side.
SIZE = 256
TILES = {"side": (2, 2, 254, 94), "top": (2, 98, 254, 158),
         "front": (2, 162, 126, 254), "rear": (130, 162, 254, 254)}
SCALE = 2
PAINTS = ("407786", "733E45", "898273", "445C6E", "667454", "BF4B39",
          "D6CAAC", "267B78", "D58B32", "35415B", "343338", "A7B4B8",
          "22658B", "BE352B", "FFCA12", "254E3E")
TOOLS = Path(__file__).resolve().parents[1]


def lights(style):
    source = TOOLS.parent / "Data/Vehicles"
    with Image.open(source / "harbor-panel-sedan.jpg") as atlas:
        rear = atlas.crop((4, 52, 252, 92))
        half = atlas.crop((4, 4, 252, 44))
    if style.front != "standard":
        with Image.open(source / "Lineup/harbor-fronts.jpg") as sheet:
            y = 4 + FACES.index(style.front)*48
            half = sheet.crop((4, y, 252, y+40))
    front = Image.new("RGB", (496, 40))
    front.paste(ImageOps.mirror(half))
    front.paste(half, (248, 0))
    return front, rear


@lru_cache(maxsize=1)
def generated():
    """Keep the full side plate and the shared upper paint and lamp strips."""
    source = TOOLS / "VehicleSource/PanelMaterials"
    with Image.open(source/"BoxFinish.png") as sheet:
        top = sheet.crop((8, 322, 1246, 470)).convert("L")
        lamps = sheet.crop((2, 703, 1252, 866)), sheet.crop((2, 1000, 1252, 1227))
    with Image.open(source/"BoxSide.png") as sheet:
        side = sheet.convert("RGB")
    return side, top, lamps


def project(name, point):
    """Project to a surface in metres, independent of resolution and paint."""
    x, y, z = point
    panel = name.split(".")[0]
    if panel in ("front", "rear", "frontBumper", "rearBumper"):
        return panel.removesuffix("Bumper"), (x if panel.startswith("rear") else -x, y)
    if panel in ("hood", "roof", "deck", "windshield", "backlight"):
        return "top", (z, -abs(x))
    return "side", (z, y)


def pack(atlas, tile, source):
    a, b, c, d = TILES[tile]
    small = source.resize((c-a, d-b), Image.Resampling.LANCZOS)
    atlas.paste(small, (a, b))
    for x, dest in ((0, a-2), (small.width-1, c)):
        atlas.paste(small.crop((x, 0, x+1, small.height)).resize((2, d-b)), (dest, b))
    for y, dest in ((b, b-2), (d-1, d)):
        atlas.paste(atlas.crop((a-2, y, c+2, y+1)).resize((c-a+4, 2)), (a-2, dest))


class Paint:
    def __init__(self, style, vertices, faces):
        self.style = style
        self.lamps = lights(style)
        self.loops = {name: [project(name, vertices[i])[1] for i in loop]
                      for (name, side), loop in faces.items() if side > 0}
        nose, tail = (min(p[2] for p in vertices), max(p[2] for p in vertices))
        floor, roof = min(p[1] for p in vertices), max(p[1] for p in vertices)
        self.belt = style.fit((0, .965, style.cuts[0]))[1]
        w = style.width/2
        self.bounds = {"side": (nose, tail, floor, roof), "top": (nose, tail, -w, 0)}
        for end in ("front", "rear"):
            high = max(y for name, loop in self.loops.items() if name.startswith(end+".")
                       for _, y in loop)
            self.bounds[end] = (-w, w, floor, high)
        self.relief = {tile: self.bake_relief(tile) for tile in TILES}
        self.frames = self.bake_relief("frames")
        self.side = self.fit_side()
        self.top = generated()[1].resize(self.relief["top"].size, Image.Resampling.LANCZOS)
        self.ends = {k: self.end_plate(k) for k in ("front", "rear")}

    def pixel(self, tile, x, y):
        left, right, bottom, top = self.bounds[tile]
        a, b, c, d = TILES[tile]
        return (SCALE*(.5+(x-left)/(right-left)*(c-a-1)),
                SCALE*(.5+(top-y)/(top-bottom)*(d-b-1)))

    def uv(self, name, point):
        tile, (x, y) = project(name, point)
        if "Bumper." in name:
            # Wrap the blade around the corner using distance from the axle.
            axle = self.style.wheels()[0][0 if tile == "front" else 2][2]
            x = self.style.width*.5*math.atan2(x, abs(point[2]-axle))/1.32
        a, b, _, _ = TILES[tile]
        u, v = self.pixel(tile, x, y)
        return ((a+u/SCALE)/SIZE, (b+v/SCALE)/SIZE)

    def bake_relief(self, tile):
        """Bake the bevel normals once. The relief never enters a driving mesh."""
        surface = "side" if tile == "frames" else tile
        a, b, c, d = TILES[surface]
        layer = Image.new("RGBA", ((c-a)*SCALE, (d-b)*SCALE))
        draw = ImageDraw.Draw(layer)
        for color, polygons in details(self, tile):
            for face in polygons:
                p, q, r = face[:3]
                normal = unit(cross(sub(q, p), sub(r, p)))
                gain = .88 + dot(normal, (-.24, .67, .12))
                rgb = bytes.fromhex(color[1:])
                shade = tuple(min(255, round(k*gain)) for k in rgb)
                draw.polygon([self.pixel(surface, x, y) for x, y, _ in face], shade)
        return layer

    def fit_side(self):
        """Match both wheel openings before sampling the continuous side plate."""
        size = self.relief["side"].size
        width, height = (n*3 for n in size)
        left, right, floor, roof = self.bounds["side"]
        r = self.style.tire_radius
        opening = r*ARCH_RADIUS/RADIUS
        a, b = [p[2] for p in self.style.wheels()[0][1::2]]
        stations = [(left, 0), (a-self.style.overhang, 35), (a-opening, 188),
                    (a, 375), (a+opening, 562), (b-opening, 1575), (b, 1753),
                    (b+opening, 1934), (b+self.style.overhang, 2130), (right, 2171)]
        joint = self.style.longitudinal(self.style.cuts[1])
        if self.style.doors == 4 and a+opening < joint < b-opening:
            stations.insert(5, (joint, 1196))
        levels = [(floor, 684), (r, 630), (r+opening, 435), (self.belt, 293), (roof, 23)]
        mesh = []
        for (z, u), (q, v) in zip(stations, stations[1:]):
            if z == q:
                continue
            for (low, bottom), (high, top) in zip(levels, levels[1:]):
                x0 = round(width*(z-left)/(right-left))
                x1 = round(width*(q-left)/(right-left))
                y0 = round(height*(roof-high)/(roof-floor))
                y1 = round(height*(roof-low)/(roof-floor))
                if x0 < x1 and y0 < y1:
                    mesh.append(((x0, y0, x1, y1), (u, top, u, bottom, v, bottom, v, top)))
        source = generated()[0]
        if self.style.doors == 2:
            # Stretch the front door above the rubbing strip, keeping the
            # quarter and rear wheel opening in place below the window.
            source = source.copy()
            source.paste(source.crop((652, 290, 1206, 398)).resize((1048, 108)), (652, 290))
        plate = source.transform((width, height), Image.Transform.MESH, mesh,
                                 Image.Resampling.BICUBIC)
        # Keep the source seams intact. The actual glass openings and pillars
        # have their own fitted frames above the belt.
        neutral = Image.new("RGB", plate.size, (198, 202, 205))
        mask = plate.convert("L").point(lambda k: min(255, k*48))
        header = (0, 0, width, round(height*(roof-self.belt)/(roof-floor)))
        upper = plate.crop(header).convert("L").point(lambda k: (k-146)*3)
        mask.paste(upper, header)
        plate = Image.composite(plate, neutral, mask).resize(size, Image.Resampling.LANCZOS)
        red, _, blue = plate.split()
        gray = plate.convert("L")
        markers = ImageChops.subtract(red, blue).point(lambda k: (k-30)*8)
        return plate, gray, markers

    def end_plate(self, tile):
        """The diffuse follows the same blade, lamp and lower apron as the mesh."""
        size = self.relief[tile].size
        mask = Image.new("L", size)
        draw = ImageDraw.Draw(mask)
        _, _, floor, top = self.bounds[tile]
        levels = [(0, 98), (.076, 176), (.09, 90), (.11, 233), (.128, 178),
                  (.139, 43), (.191, 30), (.201, 88), (.211, 221), (.23, 151),
                  (.25, 82), (.285, 194), (top-floor, 236)]
        for (y, a), (q, b) in zip(levels, levels[1:]):
            i, j = (round(self.pixel(tile, 0, floor+h)[1]) for h in (y, q))
            for k in range(j, i):
                draw.line((0, k, size[0], k), round(b+(a-b)*(k-j)/(i-j)))
        return mask

    def bake(self, rgb, imagegen):
        atlas = Image.new("RGB", (SIZE, SIZE))
        lamps = generated()[2] if imagegen else self.lamps
        def tint(gray):
            return Image.merge("RGB", [gray.point(lambda k: k*channel/205 + max(0,k-212)*.65)
                                       for channel in bytes.fromhex(rgb)])

        for tile, relief in self.relief.items():
            source = Image.new("RGB", relief.size, "#"+rgb)
            if tile == "side" and imagegen:
                plate, gray, mask = self.side
                source = Image.composite(plate, tint(gray), mask)
                source.paste(self.frames, (0, 0), self.frames)
            elif tile == "top" and imagegen:
                source = tint(self.top)
            elif tile in self.ends:
                rear = tile == "rear"
                _, _, floor, top = self.bounds[tile]
                shade = self.ends[tile]
                source = tint(shade)
                def row(y):
                    return round(self.pixel(tile, 0, y)[1])
                y0, y1 = row(floor+.238), row(floor+.09)
                metal = ImageOps.colorize(shade, "#06080a", "#fbfcff")
                source.paste(metal.crop((0, y0, source.width, y1)), (0, y0))
                height = self.style.taillamp_height if rear else self.style.headlamp_height
                strip = row(top-.078-height)-row(top-.078)
                inset = round(source.width*.09)
                lamp = lamps[rear].resize((source.width-2*inset, strip), Image.Resampling.LANCZOS)
                source.paste(lamp, (inset, row(top-.078)))
            if tile == "top" and rgb == "733E45":
                # A single broad stripe follows the mirror seam over all three crowns.
                edge = round(self.pixel(tile, 0, -.215)[1])
                stripe = ImageOps.colorize(self.top, "#544e44", "#faf5e8")
                source.paste(stripe.crop((0, 0, source.width, edge)), (0, 0))
            if tile == "top" or (tile == "side" and not imagegen):
                source.paste(relief, (0, 0), relief)
            pack(atlas, tile, source)
        return atlas
