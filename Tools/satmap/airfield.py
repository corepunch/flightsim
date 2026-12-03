"""The drawn airfield: a runway, its taxiways, aprons and buildings.

Everything else in a patch grows out of noise; an airfield is laid out, so it
is drawn as one, larger than the canvas and then reduced so its thin lines
come out soft. Flat fills read as a diagram, so each surface is then weathered
as its material wears: grass dries and goes bare beside the pavement, asphalt
carries rubber where aircraft land, concrete shows its slabs and stains, and
paint fades. Lengths are texels from the centre of the runway, x along it and
y to the south.
"""

from dataclasses import dataclass

import numpy as np
from PIL import Image, ImageDraw, ImageFilter

from .grid import smoothstep

WIDTH, HEIGHT = 780, 300    # the sheet the airfield is drawn on, texels
OVERSAMPLE = 2              # sheet samples per canvas sample

GRASS, MOWN, DIRT = (90, 99, 68), (101, 108, 76), (136, 123, 90)
ASPHALT, SHOULDER, CONCRETE, STAIN = (68, 72, 66), (140, 140, 122), (158, 157, 140), (144, 144, 130)
PAINT, TRACK, SHADOW, FENCE = (208, 208, 198), (148, 146, 124), (44, 50, 40), (70, 79, 54)
AIRCRAFT, TANK = (214, 214, 206), (204, 204, 196)
ROOFS = ((186, 186, 176), (124, 130, 124), (160, 150, 136))
# What each fill is made of, which decides how it weathers. Anything else is built and stays clean.
TURF, TARMAC, PAVING, MARKING, EARTH, BUILT = 1, 2, 3, 4, 5, 6
MATERIAL = {GRASS: TURF, MOWN: TURF, ASPHALT: TARMAC, SHOULDER: PAVING, CONCRETE: PAVING, STAIN: PAVING,
            PAINT: MARKING, TRACK: EARTH}
TURF_COVER = 0.85   # the fields the airfield was laid over still show faintly through its grass
# The boundary steps along what were field edges, as the reference's airfield does.
OUTLINE = ((-352, -40), (-304, -40), (-304, -100), (-92, -100), (-92, -108), (192, -108), (192, -76), (300, -76),
           (300, -40), (354, -40), (354, 44), (284, 44), (284, 84), (-150, 84), (-150, 98), (-292, 98),
           (-292, 44), (-352, 44))


@dataclass
class Airfield:
    colour: np.ndarray      # canvas-sized picture of the airfield
    cover: np.ndarray       # how much of each sample the airfield covers
    ground: np.ndarray      # set inside the airfield's boundary
    clearance: np.ndarray   # 1 over the airfield, falling to 0 where hills may resume


class _Sheet:
    def __init__(self, scale):
        self.scale = scale
        self.image = Image.new("RGBA", (WIDTH * scale, HEIGHT * scale), GRASS + (0,))
        self.material = Image.new("L", self.image.size)
        self.pen, self.marker = ImageDraw.Draw(self.image), ImageDraw.Draw(self.material)

    def _at(self, points):
        return [((x + WIDTH / 2) * self.scale, (y + HEIGHT / 2) * self.scale) for x, y in points]

    def _both(self, colour):
        """The picture's pen with its colour, then the material sheet's with what that colour is made of."""
        return (self.pen, colour), (self.marker, MATERIAL.get(colour, BUILT))

    def box(self, x0, y0, x1, y1, colour):
        for pen, fill in self._both(colour):
            pen.rectangle(self._at(((min(x0, x1), min(y0, y1)), (max(x0, x1), max(y0, y1)))), fill=fill)

    def line(self, points, width, colour):
        for pen, fill in self._both(colour):
            pen.line(self._at(points), fill=fill, width=max(1, round(width * self.scale)), joint="curve")

    def polygon(self, points, colour):
        for pen, fill in self._both(colour):
            pen.polygon(self._at(points), fill=fill)

    def disc(self, x, y, radius, colour):
        for pen, fill in self._both(colour):
            pen.ellipse(self._at(((x - radius, y - radius), (x + radius, y + radius))), fill=fill)

    def oval(self, x, y, rx, ry, width, colour):
        for pen, fill in self._both(colour):
            pen.ellipse(self._at(((x - rx, y - ry), (x + rx, y + ry))), outline=fill,
                        width=max(1, round(width * self.scale)))

    def building(self, x, y, width, depth, roof):
        self.box(x + 1.4, y + 1.4, x + width + 1.4, y + depth + 1.4, SHADOW)
        self.box(x, y, x + width, y + depth, roof)
        self.box(x, y + depth / 2, x + width, y + depth, tuple(int(0.86 * c) for c in roof))


def _layout(sheet, rng):
    sheet.polygon(OUTLINE, GRASS)
    sheet.line(OUTLINE + OUTLINE[:1], 0.7, FENCE)
    for x0, x1 in ((-318, -176), (-134, -6), (6, 134), (176, 318)):
        sheet.box(x0, -23, x1, -11, MOWN)
    sheet.box(-300, 12, 300, 22, MOWN)

    sheet.box(-336, -9, 336, 9, SHOULDER)
    sheet.box(-324, -6.5, 324, 6.5, ASPHALT)
    for y in (-5.9, 5.9):
        sheet.box(-322, y - 0.2, 322, y + 0.2, PAINT)
    for end in (-1, 1):
        for bar in range(8):
            sheet.box(end * 318, -5.0 + 1.35 * bar, end * 306, -4.4 + 1.35 * bar, PAINT)
        sheet.box(end * 262, -4.2, end * 244, -2.2, PAINT)
        sheet.box(end * 262, 2.2, end * 244, 4.2, PAINT)
    for x in range(-292, 292, 16):
        sheet.box(x, -0.35, x + 8, 0.35, PAINT)

    sheet.line(((-324, -26), (324, -26)), 3.4, CONCRETE)
    for start, finish in ((-322, -322), (322, 322), (0, 0), (-176, -140), (176, 140)):
        sheet.line(((start, -6), (finish, -26)), 3.0, CONCRETE)
    sheet.box(-70, -66, 170, -28, CONCRETE)
    sheet.box(-300, -48, -236, -28, CONCRETE)
    for _ in range(14):
        x, y = rng.uniform(-66, 150), rng.uniform(-64, -36)
        sheet.box(x, y, x + rng.uniform(6, 22), y + rng.uniform(2, 6), STAIN)
    for x in range(-52, 160, 26):
        sheet.line(((x, -55), (x, -49.5)), 0.8, AIRCRAFT)
        sheet.line(((x - 2.4, -52.6), (x + 2.4, -52.6)), 0.8, AIRCRAFT)

    x = -62
    for width in (24, 20, 32, 16, 36, 22, 26):
        depth = rng.uniform(10, 17)
        sheet.building(x, -74 - depth + rng.uniform(-3, 1), width, depth, ROOFS[int(rng.integers(len(ROOFS)))])
        x += width + rng.uniform(4, 13)
    sheet.building(180, -62, 5, 5, ROOFS[0])
    for _ in range(16):
        sheet.building(rng.uniform(-214, -112), rng.uniform(-90, -50), rng.uniform(4, 9), rng.uniform(3, 6),
                       ROOFS[int(rng.integers(len(ROOFS)))])
    sheet.line(((-160, -98), (-160, -44), (-100, -44), (-100, -28)), 1.3, TRACK)
    sheet.line(((40, -104), (40, -90)), 1.6, TRACK)

    # Vehicle tracks worn into the grass.
    sheet.line(((-222, 54), (-226, 70), (-218, 88)), 0.9, TRACK)
    sheet.line(((-318, 30), (-200, 33), (-140, 30), (-128, 40)), 0.8, TRACK)
    sheet.line(((108, 66), (150, 80), (196, 92)), 0.9, TRACK)
    sheet.line(((230, -26), (236, -60), (300, -84)), 0.8, TRACK)

    for x, y in ((-262, 62), (-70, 70), (232, 74)):
        sheet.oval(x, y, 15, 10, 0.7, TRACK)

    # The south side: a second taxiway, a dispersal loop and a small apron with shelters.
    sheet.line(((-128, 26), (262, 26)), 3.0, CONCRETE)
    for start, finish in ((262, 262), (196, 176), (-60, -84)):
        sheet.line(((start, 26), (finish, 6)), 2.8, CONCRETE)
    sheet.box(196, 34, 262, 58, CONCRETE)
    for x in (202, 222, 242):
        sheet.building(x, 40, 13, 9, ROOFS[1])
    sheet.oval(60, 54, 48, 15, 2.4, CONCRETE)
    for x in (14, 106):
        sheet.line(((x, 26), (x, 50)), 2.6, CONCRETE)
    sheet.line(((-128, 6), (-128, 40)), 2.4, CONCRETE)
    sheet.disc(-128, 44, 8, CONCRETE)
    for tank in range(4):
        sheet.disc(-236 + 7.5 * tank + 1.2, 51.2, 2.5, SHADOW)
        sheet.disc(-236 + 7.5 * tank, 50, 2.5, TANK)


def _weather(sheet, rng):
    """Wear each surface as its material does, and return the weathered sheet."""
    drawn = np.asarray(sheet.image, np.float32)
    colour, material = drawn[..., :3].copy(), np.asarray(sheet.material)
    rows, columns = material.shape
    x = (np.arange(columns, dtype=np.float32) / sheet.scale - WIDTH / 2)[None, :]
    y = (np.arange(rows, dtype=np.float32) / sheet.scale - HEIGHT / 2)[:, None]

    def cloud(along, across, resample=Image.Resampling.BICUBIC):
        """Noise in -1..1 with features `along` texels long and `across` wide."""
        grid = rng.uniform(-1, 1, (max(2, round(HEIGHT / across)), max(2, round(WIDTH / along)))).astype(np.float32)
        return np.asarray(Image.fromarray(grid).resize((columns, rows), resample))

    def tint(mask, factor):
        colour[mask] *= factor[mask][:, None]

    turf, tarmac, paving = material == TURF, material == TARMAC, material == PAVING
    hard = Image.fromarray(np.uint8(255 * (tarmac | paving)))
    beside = np.asarray(hard.filter(ImageFilter.GaussianBlur(2.2 * sheet.scale)), np.float32) / 255

    # Grass: dry and lush patches, mowing stripes along the runway, bare earth where
    # it is thin and in a worn strip beside every paved edge.
    patches = cloud(90, 60) + 0.7 * cloud(22, 16) + 0.5 * cloud(7, 6) + 0.3 * cloud(3, 3)
    bare = smoothstep(0.1, 0.75, patches + 1.3 * smoothstep(0.08, 0.5, beside) - 0.1)
    grass = colour + patches[..., None] * np.float32((17, 14, 5)) + 1.8 * np.sin(2 * np.pi * y / 3.2)[..., None]
    grass += (np.float32(DIRT) - grass) * (0.9 * bare)[..., None]
    colour[turf] = grass[turf]

    # Asphalt: streaks along the runway, lighter repairs, and rubber where aircraft
    # touch down, heaviest near the centreline.
    landing = smoothstep(150, 205, np.abs(x)) * smoothstep(318, 262, np.abs(x)) * smoothstep(4.6, 1.2, np.abs(y))
    tint(tarmac, (1 + 0.10 * cloud(130, 5) + 0.06 * cloud(9, 7) + 0.14 * smoothstep(0.55, 0.8, cloud(34, 6)))
         * (1 - 0.5 * landing * (0.55 + 0.45 * cloud(46, 1.3))))

    # Concrete: every slab its own tone, a slow drift across the apron, stains, and
    # the dark streaks tyres leave along the way aircraft taxi.
    slabs = cloud(7, 7, Image.Resampling.NEAREST)
    stains = smoothstep(0.3, 0.9, cloud(14, 9) + 0.6 * cloud(4, 3))
    streaks = smoothstep(0.35, 0.8, cloud(70, 2.2))
    tint(paving, (1 + 0.05 * slabs + 0.06 * cloud(80, 50)) * (1 - 0.2 * stains) * (1 - 0.12 * streaks))

    # Paint wears back to the surface it was laid on; earth tracks vary with the ground.
    worn = 0.55 * smoothstep(0.5, -0.6, cloud(26, 3))
    marking = material == MARKING
    colour[marking] += (np.float32(ASPHALT) * 1.25 - colour[marking]) * worn[marking][:, None]
    tint(material == EARTH, 1 + 0.09 * cloud(22, 22))

    alpha = np.where(turf, 255 * TURF_COVER, drawn[..., 3])
    weathered = np.dstack((np.clip(colour, 0, 255), alpha))
    return Image.fromarray(np.uint8(np.rint(weathered)), "RGBA")


def draw(canvas, stamp):
    rng = np.random.default_rng(stamp.seed)
    degrees = float(rng.uniform(-4, 4))
    sheet = _Sheet(canvas.scale * OVERSAMPLE)
    _layout(sheet, rng)
    image = _weather(sheet, rng).rotate(degrees, resample=Image.Resampling.BICUBIC).reduce(OVERSAMPLE)
    drawn = np.asarray(image, dtype=np.float32)

    size = canvas.size
    colour, cover = np.zeros((size, size, 3), np.float32), np.zeros((size, size), np.float32)
    left = round((stamp.x - WIDTH / 2) * canvas.scale)
    top = round((stamp.y - HEIGHT / 2) * canvas.scale)
    if min(left, top) < 0 or left + drawn.shape[1] > size or top + drawn.shape[0] > size:
        raise ValueError("the airfield does not fit inside its patch")
    colour[top:top + drawn.shape[0], left:left + drawn.shape[1]] = drawn[..., :3]
    cover[top:top + drawn.shape[0], left:left + drawn.shape[1]] = drawn[..., 3] / 255

    dx, dy = canvas.offset(stamp.x, stamp.y)
    turn = np.radians(degrees)
    along, across = np.cos(turn) * dx - np.sin(turn) * dy, np.sin(turn) * dx + np.cos(turn) * dy
    outside = np.maximum(np.abs(along) - 380, np.abs(across) - 110)
    return Airfield(colour, cover, (cover > 0).astype(np.float32), smoothstep(60, 0, outside).astype(np.float32))
