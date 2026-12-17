"""One clamped body atlas per finish, shared by both box-car detail levels."""
from functools import lru_cache
from pathlib import Path

from PIL import Image, ImageChops, ImageDraw, ImageOps

from panel_car_lamps import FACES
from .box_detail import details
from .layout import ARCH_RADIUS, RADIUS
from .vectors import cross, dot, sub, unit

# The four patches have two texels of bleed on each side.
TILES = {"side": (2, 2, 126, 50), "top": (2, 54, 126, 82),
         "front": (2, 86, 62, 126), "rear": (66, 86, 126, 126)}
SCALE = 4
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
    """Sample material swatches only. The source door seams would fit one sedan."""
    source = TOOLS / "VehicleSource/PanelMaterials"
    with Image.open(source/"BoxFinish.png") as sheet:
        side = sheet.crop((8, 8, 1246, 307)).convert("L")
        top = sheet.crop((8, 322, 1246, 470)).convert("L")
        lamps = sheet.crop((2, 703, 1252, 866)), sheet.crop((2, 1000, 1252, 1227))
    with Image.open(source/"BoxWear.png") as sheet:
        sill = sheet.crop((706, 565, 1165, 689))
        arch = sheet.crop((157, 375, 593, 640))
    return {"side": side, "top": top}, lamps, sill, arch


def project(name, point):
    """Project to a surface in metres, independent of resolution and paint."""
    x, y, z = point
    panel = name.split(".")[0]
    if panel in ("front", "rear"):
        return panel, (x if panel == "rear" else -x, y)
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
        nose, tail = (vertices[faces[name, 1][0]][2] for name in ("front", "rear"))
        floor, roof = min(p[1] for p in vertices), max(p[1] for p in vertices)
        self.belt = style.fit((0, .965, style.cuts[0]))[1]
        w = style.width/2
        self.bounds = {"side": (nose, tail, floor, roof), "top": (nose, tail, -w, 0)}
        for end in ("front", "rear"):
            self.bounds[end] = (-w, w, floor, max(y for x, y in self.loops[end]))
        self.relief = {tile: self.bake_relief(tile) for tile in TILES}
        self.worn = self.wear()
        self.grain = {tile: patch.resize(self.relief[tile].size, Image.Resampling.LANCZOS)
                      for tile, patch in generated()[0].items()}

    def pixel(self, tile, x, y):
        left, right, bottom, top = self.bounds[tile]
        a, b, c, d = TILES[tile]
        return (SCALE*(.5+(x-left)/(right-left)*(c-a-1)),
                SCALE*(.5+(top-y)/(top-bottom)*(d-b-1)))

    def uv(self, name, point):
        tile, (x, y) = project(name, point)
        a, b, _, _ = TILES[tile]
        u, v = self.pixel(tile, x, y)
        return ((a+u/SCALE)/128, (b+v/SCALE)/128)

    def bake_relief(self, tile):
        """Bake the bevel normals once. The relief never enters a driving mesh."""
        a, b, c, d = TILES[tile]
        layer = Image.new("RGBA", ((c-a)*SCALE, (d-b)*SCALE))
        draw = ImageDraw.Draw(layer)
        for color, polygons in details(self, tile):
            for face in polygons:
                p, q, r = face[:3]
                normal = unit(cross(sub(q, p), sub(r, p)))
                gain = .88 + dot(normal, (-.24, .67, .12))
                rgb = bytes.fromhex(color[1:])
                shade = tuple(min(255, round(k*gain)) for k in rgb)
                draw.polygon([self.pixel(tile, x, y) for x, y, _ in face], shade)
        return layer

    def wear(self):
        source = Image.new("RGBA", self.relief["side"].size)
        _, _, sill, arch = generated()
        left, right, floor, _ = self.bounds["side"]

        def stamp(sample, x0, x1, y0, y1):
            a, b = map(round, self.pixel("side", x0, y1))
            c, d = map(round, self.pixel("side", x1, y0))
            patch = sample.resize((c-a, d-b), Image.Resampling.LANCZOS)
            red, _, blue = patch.split()
            # Rust survives the red-blue difference. Neutral paint and black
            # wheel openings leave the fitted metal below them unchanged.
            mask = ImageChops.subtract(red, blue).point(lambda k: (k-7)*3.7)
            patch.putalpha(mask)
            source.alpha_composite(patch, (a, b))

        stamp(sill, left, right, floor, floor+.22)
        centers, _ = self.style.wheels()
        for _, radius, axle in centers[1::2]:
            r = radius * ARCH_RADIUS / RADIUS
            stamp(arch, axle-1.11*r, axle+1.11*r, radius-.05*r, radius+1.30*r)
        return source

    def bake(self, rgb, imagegen):
        atlas = Image.new("RGB", (128, 128))
        lamps = generated()[1] if imagegen else self.lamps
        for tile, relief in self.relief.items():
            source = Image.new("RGB", relief.size, "#"+rgb)
            if imagegen and tile in self.grain:
                gray = self.grain[tile]
                source = Image.merge("RGB", [gray.point(lambda k: k*channel/205)
                                              for channel in bytes.fromhex(rgb)])
            if tile in ("front", "rear"):
                rear = tile == "rear"
                height = self.style.taillamp_height if rear else self.style.headlamp_height
                _, _, floor, top = self.bounds[tile]
                strip = round(source.height*height/(top-floor))
                lamp = lamps[rear].resize((source.width, strip), Image.Resampling.LANCZOS)
                source.paste(lamp, (0, round(source.height*.05)))
            source.paste(relief, (0, 0), relief)
            if tile == "side" and imagegen:
                opacity = (.28, .5, .76, 1)[PAINTS.index(rgb)//4]
                source.paste(self.worn, (0, 0), self.worn.getchannel("A").point(lambda k: k*opacity))
            pack(atlas, tile, source)
        return atlas
