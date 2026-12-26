"""Cook the original Signal Breach campaign surface textures."""

from pathlib import Path
from random import Random

from PIL import Image, ImageChops, ImageDraw

from pressure_surface_guide import REGIONS, SIZE


# Midtone RGB for painted metal, with a matching rail stripe for each sector.
THEMES = (
    ((87, 108, 132), (65, 182, 199)),    # Blue slate and cyan
    ((125, 97, 77), (220, 147, 60)),     # Oxide and amber
    ((89, 113, 143), (143, 206, 232)),   # Cold blue and ice
    ((104, 114, 81), (198, 180, 77)),    # Olive and mustard
    ((108, 98, 91), (222, 113, 54)),     # Charcoal and orange
    ((74, 113, 109), (81, 194, 157)),    # Petrol and mint
    ((109, 91, 124), (171, 130, 205)),   # Plum and violet
    ((119, 89, 76), (213, 91, 70)),      # Umber and red
    ((72, 92, 130), (71, 140, 230)),     # Navy and electric blue
    ((121, 127, 134), (198, 218, 227)),   # Graphite and frost
)

LEAF_LENSES = ((40, 97, 68, 401), (40, 622, 68, 932), (448, 481, 496, 542))


def tint_paint(paint, metal):
    """Shift the slate enamel while retaining lamps, orange paint and chips."""
    gray = paint.convert("L")
    red, green, blue = paint.split()
    warm = ImageChops.subtract(red, blue).point(lambda value: min(255, value * 7))
    bright = ImageChops.lighter(green, blue).point(
        lambda value: max(0, min(255, (value - 148) * 4))
    )
    recolor = Image.merge("RGB", tuple(
        gray.point(lambda value: min(255, value * channel / 110))
        for channel in metal
    ))
    return Image.composite(paint, recolor, ImageChops.lighter(warm, bright))


def grain(image):
    """Add fine abrasion to an authored surface without dimming the highlights."""
    random = Random(21)
    flecks = Image.new("L", image.size)
    flecks.putdata([random.randrange(115, 141) for _ in range(image.width * image.height)])
    return ImageChops.add(image, flecks.convert("RGB"), offset=-128)


def rail(accent=None):
    image = Image.new("RGB", (256, 64), (29, 34, 41))
    draw = ImageDraw.Draw(image)
    draw.rectangle((0, 3, 255, 60), fill=(52, 61, 69))
    draw.line((0, 4, 255, 4), fill=(106, 118, 128))
    draw.rectangle((0, 15, 255, 48), fill=(16, 20, 25))
    draw.rectangle((0, 18, 255, 44), fill=(42, 48, 56))
    draw.line((0, 46, 255, 46), fill=(81, 93, 104))
    if accent:
        shade = tuple(channel * 3 // 5 for channel in accent)
        for x in (4, 68, 132, 196):
            draw.rounded_rectangle((x, 21, x + 55, 41), radius=3, fill=shade)
            draw.rectangle((x + 3, 23, x + 51, 35), fill=accent)
    for x in range(16, 256, 32):
        for y in (10, 54):
            draw.ellipse((x - 3, y - 3, x + 3, y + 3), fill=(24, 28, 33))
            draw.line((x - 1, y - 1, x + 1, y + 1), fill=(124, 134, 141))
    return grain(image)


def lamp(size, color, *, vertical=False):
    """Beveled neutral housing and separate emission for a segmented lens."""
    width, height = (size[1], size[0]) if vertical else size
    image = Image.new("RGB", (width, height), (31, 31, 31))
    emission = Image.new("RGB", image.size)
    draw = ImageDraw.Draw(image)
    draw_emit = ImageDraw.Draw(emission)

    draw.rounded_rectangle((2, 2, width - 3, height - 3), radius=6, fill=(96, 96, 96))
    draw.rounded_rectangle((5, 5, width - 6, height - 6), radius=5, fill=(53, 53, 53))
    draw.rounded_rectangle((12, 8, width - 13, height - 9), radius=5, fill=(13, 13, 13))
    draw.rounded_rectangle((16, 11, width - 17, height - 12), radius=4, fill=color)
    draw_emit.rounded_rectangle((16, 11, width - 17, height - 12), radius=4, fill=color)

    shade = tuple(channel * 2 // 5 for channel in color)
    highlight = tuple(min(255, channel + 17) for channel in color)
    for x in range(20, width - 17, 8):
        draw.line((x, 12, x, height - 13), shade)
        draw.line((x + 1, 13, x + 1, height - 14), highlight)
        draw_emit.line((x, 12, x, height - 13), shade)
    for x in (8, width - 9):
        for y in (10, height - 11):
            draw.ellipse((x - 2, y - 2, x + 2, y + 2), fill=(20, 20, 20))
            draw.point((x, y - 1), fill=(136, 136, 136))

    image = grain(image)
    if vertical:
        return image.transpose(Image.Transpose.ROTATE_90), emission.transpose(Image.Transpose.ROTATE_90)
    return image, emission


def grate():
    image = Image.new("RGB", (256, 256), (21, 26, 30))
    draw = ImageDraw.Draw(image)
    draw.rectangle((2, 2, 253, 253), outline=(74, 85, 92), width=3)
    draw.rectangle((6, 6, 249, 249), outline=(42, 50, 56), width=3)
    for x in range(12, 245, 8):
        draw.rectangle((x, 10, x + 3, 245), fill=(66, 75, 81))
        draw.line((x, 10, x, 245), fill=(103, 113, 118))
    for y in (10, 69, 125, 183, 241):
        draw.rectangle((9, y, 246, y + 4), fill=(39, 49, 55))
        draw.line((9, y, 246, y), fill=(90, 101, 108))
    return grain(image)


def hazard(deck):
    image = deck.copy()
    draw = ImageDraw.Draw(image)
    for y in (19, 209):
        draw.rectangle((0, y, 255, y + 27), fill=(28, 30, 30))
        for x in range(-32, 256, 32):
            draw.polygon(
                ((x, y), (x + 14, y), (x + 41, y + 27), (x + 27, y + 27)),
                fill=(198, 137, 46),
            )
        draw.line((0, y, 255, y), fill=(95, 78, 51))
        draw.line((0, y + 27, 255, y + 27), fill=(52, 48, 40))
    return grain(image)


def build_materials(directory: Path):
    """Write PNGs to the campaign staging directory and return their role map."""
    directory.mkdir(parents=True, exist_ok=True)
    mapping = {}

    def write(role, image):
        filename = role.replace("/", "-") + ".png"
        image.save(directory / filename)
        mapping[role] = filename

    source = Path(__file__).resolve().parents[1] / "art" / "PressureSurfacesPaint.png"
    with Image.open(source) as master:
        if master.size != SIZE:
            raise ValueError(f"{source.name} must align with the {SIZE} UV guide")
        master = master.convert("RGB")
    wall = master.crop(REGIONS["wall"]).resize((512, 256), Image.Resampling.LANCZOS)
    deck = master.crop(REGIONS["deck"]).resize((256, 256), Image.Resampling.LANCZOS)
    pad = master.crop(REGIONS["pad"]).resize((256, 256), Image.Resampling.LANCZOS)
    for index, (metal, accent) in enumerate(THEMES):
        write(f"hull/{index}", tint_paint(wall, metal))
        write(f"deck/{index}", tint_paint(deck, tuple(channel * 8 // 9 for channel in metal)))
        write(f"pad/{index}", tint_paint(pad, metal))
        write(f"trim/{index}", rail(accent))

    leaf_size = (256, 512)
    write("pressure/leaf", master.crop(REGIONS["leaf"]).resize(leaf_size, Image.Resampling.LANCZOS))
    leaf_light = Image.new("RGB", (REGIONS["leaf"][2], REGIONS["leaf"][3]))
    for lens in LEAF_LENSES:
        leaf_light.paste(master.crop(lens), lens)
    leaf_light = leaf_light.resize(leaf_size, Image.Resampling.LANCZOS)
    mask = leaf_light.convert("L").point(lambda value: max(0, min(255, (value - 112) * 2)))
    write("pressure/leaf-emit", ImageChops.multiply(leaf_light, mask.convert("RGB")))

    for role, size, color, vertical in (
        ("lights/jamb", (64, 256), (36, 155, 242), True),
        ("lights/strip", (256, 64), (173, 246, 255), False),
        ("lights/warm", (256, 64), (255, 173, 77), False),
    ):
        diffuse, emission = lamp(size, color, vertical=vertical)
        write(role, diffuse)
        write(f"{role}-emit", emission)

    write("industrial/grate", grate())
    write("industrial/hazard", hazard(tint_paint(deck, (92, 98, 102))))
    write("industrial/rib", rail())
    return mapping
