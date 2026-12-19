#!/usr/bin/env python3
"""Prepare original procedural Signal Breach material swatches."""

import argparse
import fcntl
import hashlib
import io
import math
import os
import random
import tempfile
from pathlib import Path


SIZE = 256
TAU = math.tau


def save_texture(image, folder, name):
    png = io.BytesIO()
    image.save(png, format="PNG", optimize=True)
    # Keep alpha and emission masks exact. Flat colour often compresses better as PNG.
    if image.mode == "RGB" and not name.endswith("-emit"):
        jpeg = io.BytesIO()
        image.save(jpeg, format="JPEG", quality=88, optimize=True)
        if jpeg.tell() < png.tell():
            (folder / f"{name}.jpg").write_bytes(jpeg.getvalue())
            return
    (folder / f"{name}.png").write_bytes(png.getvalue())


def mix(a, b, t):
    return a + (b - a) * t


def clamp(a, lo=0.0, hi=1.0):
    return max(lo, min(hi, a))


def ease(x):
    return x * x * (3 - 2 * x)


def noise(rng, width, height):
    """Toroidal cubic value noise, sampled at pixel centers."""
    lattice = [[rng.random() * 2 - 1 for _ in range(width)] for _ in range(height)]

    def axis(count):
        for p in range(SIZE):
            v = (p + .5) * count / SIZE
            i = int(v)
            yield i, (i + 1) % count, ease(v - i)

    xx, yy = list(axis(width)), list(axis(height))
    return [
        mix(mix(lattice[j][i], lattice[j][ii], fx),
            mix(lattice[jj][i], lattice[jj][ii], fx), fy)
        for j, jj, fy in yy
        for i, ii, fx in xx
    ]


def cell(x, y, cols, rows, stagger=0):
    fy = y * rows
    row = int(fy)
    fx = (x * cols + row * stagger) % cols
    col = int(fx)
    u, v = fx - col, fy - row
    return col, row, u, v


def bevel(u, v, width, grit):
    """Concave joints and bevel lighting, lit from above-left."""
    u += grit * width * .09
    v += grit * width * .09
    d = min(u, v, 1 - u, 1 - v)
    if d < width * .49:
        return -31 + grit * 9
    if d < width * 1.65:
        h = 1 - (d - width * .49) / (width * 1.16)
        return (21 if d == min(u, v) else -15) * h
    return -6 * math.exp(-d * 12)


def fastener(u, v, inset, radius):
    """Paired fixings near panel corners; fixed light on recessed heads."""
    dx = u - inset if u < .5 else u - (1 - inset)
    dy = v - inset if v < .5 else v - (1 - inset)
    r = math.hypot(dx, dy) / radius
    if r > 1.26:
        return 0
    if r > .84:
        return -20 * clamp((1.26 - r) / .42)
    if abs(dx + dy * .58) < radius * .12:
        return -22
    return 17 - 19 * (dx + dy) / radius


def spall(n, f, multiplier=1):
    """Rare tight mineral chips under broader mottling."""
    chips = max(0, abs(f) * .75 + n * .5 - .58)
    return multiplier * chips * (37 if f > 0 else -52)


def two_colors(a, b, t):
    return tuple(mix(va, vb, t) for va, vb in zip(a, b))


def paving(s):
    x, y, a, b, c, f, streak = s
    col, row, u, v = cell(x, y, 2, 2)
    palette = ((102, 99, 86), (114, 110, 97), (111, 105, 88), (96, 101, 96))
    pigment = palette[row * 2 + col]
    edge = bevel(u, v, .016, c)
    # Narrow diagonal chips wander with the aggregate; confined to individual slabs.
    crack_line = u * .73 + v + .025 * b + .012 * c
    crack_band = abs(crack_line - (.72 + col * .26 + row * .12))
    crack = -14 * clamp(1 - crack_band / .016) * ease(clamp((.55 + b - u * .6) * 2))
    grime = -12 * max(0, a - .16) * max(0, .7 + b)
    return pigment, 13 * a + 10 * b + 8 * c + 6 * f + edge + crack + grime + spall(b, f)


def basalt(s):
    x, y, a, b, c, f, streak = s
    col, row, u, v = cell(x, y, 4, 6, .5)
    tint = ((col * 7 + row * 11) % 9 - 4) * 1.8
    crease = abs(u + .87 * v + .06 * c - .84)
    gouge = -18 * clamp(1 - crease / .039) * max(0, b + .45)
    return ((62, 65, 66), 15 * a + 9 * b + 14 * c + 8 * f + tint
            + bevel(u, v, .045, c) + gouge + spall(b, f, 1.4))


def grate(s):
    x, y, a, b, c, f, streak = s
    _, _, u, v = cell(x, y, 1, 1)
    frame = min(u, v, 1 - u, 1 - v)
    if frame < .048:
        return (69, 74, 73), bevel(u, v, .024, c) + 9 * b + 6 * f
    _, _, h, k = cell(x, y, 16, 8)
    rib = min(h, 1 - h)
    rail = min(k, 1 - k)
    steel = two_colors((61, 70, 72), (103, 80, 57), clamp(a + .28) * .52)
    # Bevelled bars cast a short, directionally consistent shadow into the recess.
    if rib < .13:
        return steel, 8 * b + 8 * f + (16 if h < .13 else -8) + (1 - rib / .13) * 12
    if rail < .13:
        return steel, 11 * b + 7 * f + (14 if k < .13 else -9)
    occlusion = min(rib - .13, rail - .13)
    return (22, 27, 29), min(7, occlusion * 29) + 4 * c + 3 * f


def hazard(s):
    x, y, a, b, c, f, streak = s
    u, v = (x * 4 + y * 2 + .009 * c) % 1, y
    fleet = ease(clamp((abs(u - .5) - .235) * 42))
    # Scratches remove paint down to umber/steel, especially on the lips.
    exposed = clamp((f * .57 + b * .38 + c * .39 - .42) * 5)
    metal = two_colors((41, 43, 41), (121, 106, 76), clamp(exposed * 1.08))
    ochre = two_colors((185, 140, 62), (81, 74, 59), exposed * .79)
    return two_colors(ochre, metal, fleet), 12 * a + 10 * b + 10 * c + 6 * f + spall(b, f)


def brick(s):
    x, y, a, b, c, f, streak = s
    col, row, u, v = cell(x, y, 5, 10, .5)
    var = ((col * 13 + row * 17) % 11 - 5) / 5
    pigment = two_colors((100, 70, 59), (51, 49, 48), clamp(.26 + a * .65 + var * .29))
    mortar = min(u * 1.55, v, (1 - u) * 1.55, 1 - v)
    m = clamp((.063 - mortar + c * .019) * 57)
    if m > 0:
        pigment = two_colors(pigment, (54, 53, 49), m)
    return pigment, 10 * a + 12 * b + 9 * c + 7 * f + bevel(u, v, .037, c) * (1 - m) + spall(c, f)


def coolant(s):
    x, y, a, b, c, f, streak = s
    warp = .44 * math.sin(TAU * x) + .36 * math.sin(TAU * (2 * x + y))
    lines = math.sin(TAU * (8 * y + x + warp + b * .27))
    large = math.sin(TAU * (3 * y - 2 * x + .21 * c))
    sparkle = clamp(lines * .71 + large * .44 - .51) ** 2 * 65
    pigment = two_colors((30, 55, 53), (52, 94, 80), ease(clamp(.5 + a * .41 + streak * .29)))
    return pigment, 8 * b + 5 * c + 2 * f + 6 * lines + 4 * large + sparkle


def ceramic(s):
    x, y, a, b, c, f, streak = s
    _, row, u, v = cell(x, y, 4, 2)
    stain = clamp(.25 + .64 * a + .46 * streak)
    pigment = two_colors((164, 151, 110), (111, 95, 73), stain)
    band = ease(clamp((.14 - min(v, 1 - v)) * 27))
    pigment = two_colors(pigment, (87, 67, 45), band * (.68 if row else .43))
    return pigment, 9 * b + 7 * c + 5 * f + bevel(u, v, .021, c) + spall(streak, f, .7)


def zinc(s):
    x, y, a, b, c, f, streak = s
    _, _, u, v = cell(x, y, 2, 2, .5)
    oxidation = clamp(.4 + .45 * a + .2 * streak)
    pigment = two_colors((72, 81, 83), (108, 108, 91), oxidation)
    return pigment, 7 * b + 5 * c + 4 * f + bevel(u, v, .016, c) + fastener(u, v, .052, .013)


def skirting(s):
    x, y, a, b, c, f, streak = s
    _, _, u, v = cell(x, y, 4, 1)
    paint = two_colors((49, 42, 40), (105, 78, 60), clamp(.43 + a * .57 + streak * .29))
    joint = -27 * clamp(1 - min(u, 1 - u) / .025)
    return paint, joint + 8 * b + 7 * c + 4 * f + spall(streak, f, 1.7)


def ochre(s):
    x, y, a, b, c, f, streak = s
    pigment = two_colors((166, 120, 55), (198, 155, 78), clamp(.5 + a * .55))
    scratch = clamp((streak * .76 + c * .4 + f * .13 - .63) * 5)
    return two_colors(pigment, (91, 83, 68), scratch), 7 * b + 5 * c + 4 * f


def canal(s):
    x, y, a, b, c, f, streak = s
    wet = ease(clamp(.51 + a * .61 + streak * .38))
    pigment = two_colors((96, 101, 79), (50, 79, 63), wet)
    _, _, u, v = cell(x, y, 1, 2)
    joint = bevel(u, v, .009, c) * .55
    # Mineral runs follow the flow rather than reading as square speckle.
    damp = -21 * max(0, streak + b * .27 - .22) + 10 * max(0, -streak - .31)
    return pigment, 14 * b + 9 * c + 7 * f + joint + damp + spall(a, f, .6)


def oxide(s):
    x, y, a, b, c, f, streak = s
    col, row, u, v = cell(x, y, 2, 2)
    rim = math.exp(-min(u, v, 1 - u, 1 - v) * 12)
    rust = ease(clamp(.04 + a * .7 + b * .48 + rim * .43 + streak * .24))
    steel = two_colors((68, 109, 113), (126, 91, 67), rust)
    joint = bevel(u, v, .027, c)
    rivets = fastener(u, v, .078, .019)
    scratch = 7 * max(0, streak + f * .37 - .32)
    return steel, (col - row) * 4 + 13 * b + 6 * c + 5 * f + joint + rivets + scratch + spall(a, f)


def foundry(s):
    x, y, a, b, c, f, streak = s
    col, row, u, v = cell(x, y, 4, 2)
    warm = ((col * 17 + row * 3) % 7) / 6
    pigment = two_colors((82, 71, 62), (115, 93, 73), .22 + warm * .64)
    soot = ease(clamp(.5 + a * .9 + b * .56)) * -18
    grooves = ((u * 10 + c * .025) % 1) < .17
    wear = math.exp(-abs(v - .49) * 7) * (.6 + a)
    return pigment, 9 * a + 10 * b + 7 * c + 6 * f + soot - grooves * 7 + wear * 10 + bevel(u, v, .034, c) + fastener(u, v, .11, .022)


def deck(s):
    x, y, a, b, c, f, streak = s
    col, row, u, v = cell(x, y, 2, 2)
    wear = clamp(.45 + a * .72 + streak * .23)
    pigment = two_colors((49, 62, 72), (88, 98, 102), wear)
    rung = abs((v * 8) % 1 - .5)
    inset = ease(clamp((min(u, 1 - u) - .12) * 12))
    tread = 12 * inset * clamp(1 - rung * 8)
    joint = bevel(u, v, .031, c) + fastener(u, v, .105, .021)
    return pigment, ((col + row) % 2 - .5) * 10 + joint + tread + 8 * b + 5 * c + 5 * f


def generate(name, surface, seed, output):
    rng = random.Random(seed)
    coarse = noise(rng, 6, 6)
    broader = noise(rng, 15, 17)
    aggregate = noise(rng, 59, 57)
    runs = noise(rng, 25, 4)
    packed = bytearray(SIZE * SIZE * 3)
    for i, (a, b, c, streak) in enumerate(zip(coarse, broader, aggregate, runs)):
        y, x = divmod(i, SIZE)
        hue, shade = surface(((x + .5) / SIZE, (y + .5) / SIZE, a, b, c, rng.uniform(-1, 1), streak))
        for channel in range(3):
            packed[3 * i + channel] = round(clamp(hue[channel] + shade, 0, 255))
    save_texture(Image.frombytes("RGB", (SIZE, SIZE), bytes(packed)), output, name)


def edge_wear(output):
    """Two pigment masks in a four-metre strip, centered on the physical rim."""
    rng = random.Random(70421)
    long, grain = noise(rng, 9, 6), noise(rng, 55, 37)
    height = 16
    pixels = []
    for y in range(height):
        distance = abs(y + .5 - height / 2)
        for x in range(SIZE):
            i = y * SIZE + x
            fleck = rng.uniform(-1, 1)
            width = max(0, 2.0 + 4.1 * long[i] + 1.7 * grain[i])
            tarnish = clamp(width + 1 + .9 * fleck - distance)
            chip = clamp((width - distance - .6 + 1.3 * fleck) * 1.6)
            pixels.append((round(240 * chip), round(214 * tarnish), 0))
    image = Image.new("RGB", (SIZE, height))
    image.putdata(pixels)
    save_texture(image, output, "edge-wear")


def rail_wear(output):
    """Layer rubbed zinc, oxidized margins and individual impacts along 32 m of rail."""
    rng = random.Random(21763)
    length, height = 2048, 16
    pixels = bytearray(length * height * 3)

    def scuff(center, span, depth, strength):
        peak = rng.uniform(.15, .85)
        phase = rng.uniform(0, TAU)
        for column in range(math.ceil(span)):
            u = (column + .5) / span
            taper = ease(clamp(min(u / peak, (1 - u) / (1 - peak))))
            irregularity = .78 + .22 * math.sin(column * .19 + phase) + rng.uniform(-.17, .17)
            reach = depth * taper * irregularity
            opacity = strength * math.sqrt(taper) * (.8 + .2 * math.sin(column * .09 + phase))
            x = (center + column - int(span / 2)) % length
            for y in range(1, height - 1):
                distance = abs(y + .5 - height / 2)
                grit = rng.uniform(-.75, .75)
                exposed = opacity * ease(clamp((reach - distance + grit + .8) / 1.5))
                tarnish = opacity * .68 * ease(clamp((reach * 1.2 - distance + grit + 1.5) / 2))
                i = 3 * (y * length + x)
                pixels[i] = max(pixels[i], round(255 * exposed))
                pixels[i + 1] = max(pixels[i + 1], round(255 * tarnish))

    # Long handling marks fade into the paint. Short impacts vary independently
    # in depth and brightness, and cluster where the rim was struck repeatedly.
    for _ in range(38):
        scuff(rng.randrange(length), rng.uniform(28, 220), rng.uniform(1, 4), rng.uniform(.22, .72))
    for _ in range(43):
        center = rng.randrange(length)
        for _ in range(rng.randint(1, 6)):
            scuff(center + round(rng.gauss(0, 15)), rng.uniform(3, 37),
                  rng.uniform(.9, 5.5), rng.uniform(.4, 1))

    strip = Image.frombytes("RGB", (length, height), bytes(pixels))
    save_texture(strip.resize((512, height), Image.Resampling.LANCZOS), output, "rail-wear")


def emissive_fixtures(folder):
    for kind in ("lamp", "panel"):
        for color, light in (("cyan", (83, 223, 242)), ("amber", (255, 171, 75))):
            name = f"{kind}-{color}"
            diffuse = Image.new("RGB", (64, 64), (23, 30, 34))
            emission = Image.new("RGB", diffuse.size)
            body, glow = ImageDraw.Draw(diffuse), ImageDraw.Draw(emission)
            body.rounded_rectangle((2, 2, 61, 61), radius=5, fill=(47, 56, 59), outline=(79, 87, 86), width=2)
            for x in (8, 55):
                for y in (8, 55):
                    body.ellipse((x-2, y-2, x+2, y+2), fill=(18, 24, 27), outline=(99, 107, 104))

            def lens(rect, level):
                body.rectangle(rect, fill=tuple(round(c*.18) for c in light))
                glow.rectangle(rect, fill=tuple(round(c*level) for c in light))

            if kind == "lamp":
                body.rounded_rectangle((8, 13, 55, 50), radius=2, fill=(11, 17, 20))
                for y in (16, 24, 32, 40):
                    lens((11, y, 52, y+4), .95)
                    lens((13, y+1, 50, y+2), 1.0)
            else:
                body.rounded_rectangle((10, 11, 53, 38), radius=3, fill=(12, 21, 24))
                lens((13, 14, 50, 34), .34)
                lens((17, 18, 46, 20), .96)
                for x, height in ((17, 5), (23, 7), (29, 4), (35, 9), (41, 6)):
                    lens((x, 31-height, x+2, 31), .82)
                for x, level in ((14, .9), (24, .65), (34, .28)):
                    lens((x, 44, x+4, 48), level)
                body.rounded_rectangle((44, 43, 52, 50), radius=2, fill=(16, 21, 22), outline=(80, 85, 82))
            save_texture(diffuse, folder, name)
            save_texture(emission, folder, name + "-emit")


def bulkhead_strips(folder):
    for color, light in (("cyan", (125, 223, 255)), ("amber", (255, 179, 78))):
        diffuse = Image.new("RGB", (128, 32), (23, 24, 23))
        emission = Image.new("RGB", diffuse.size)
        body, glow = ImageDraw.Draw(diffuse), ImageDraw.Draw(emission)
        body.rounded_rectangle((1, 2, 126, 29), radius=4, fill=(56, 57, 52), outline=(104, 100, 87))
        body.rectangle((9, 7, 118, 24), fill=(12, 17, 18))
        for x in (5, 122):
            body.ellipse((x-2, 13, x+2, 17), fill=(142, 136, 117))
        for x in (12, 48, 84):
            body.rectangle((x, 9, x+31, 22), fill=(44, 49, 48))
            glow.rectangle((x+1, 10, x+30, 21), fill=light)
            glow.rectangle((x+2, 13, x+29, 18), fill=tuple(round(mix(c, 255, .78)) for c in light))
        save_texture(diffuse, folder, "strip-" + color)
        save_texture(emission, folder, "strip-" + color + "-emit")


SETS = {
    "masonry": ("basalt", "brick", "canal", "paving"),
    "industrial": ("ceramic", "deck", "foundry", "grate", "hazard", "ochre", "oxide", "zinc", "edge-wear", "rail-wear", "skirting"),
    "liquids": ("coolant",),
    "lights": tuple(f"{kind}-{color}{suffix}" for kind in ("lamp", "panel", "strip")
                    for color in ("cyan", "amber") for suffix in ("", "-emit")),
}


# Fixed seeds preserve the stock appearance for each material.
PROCEDURAL = tuple(zip(range(87235,87249), (paving, canal, basalt, grate, hazard, oxide, foundry,
                                          brick, coolant, deck, ceramic, zinc, ochre, skirting)))


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    root = Path(__file__).resolve().parents[3]
    parser.add_argument("--out", type=Path, default=root / "build/TextureCache/SignalBreach/textures")
    parser.add_argument("--if-needed", action="store_true", help="reuse complete output from this generator")
    args = parser.parse_args()
    output = args.out.resolve()
    output.parent.mkdir(parents=True, exist_ok=True)
    fingerprint = hashlib.sha256(Path(__file__).read_bytes()).hexdigest()
    marker = output / ".generator-sha256"
    # The lock lives beside the output so replacing or cleaning the output does not change it.
    with (output.parent / ("." + output.name + ".lock")).open("a") as lock:
        fcntl.flock(lock, fcntl.LOCK_EX)
        # Retired bespoke atlas must not leak into incremental development bundles.
        for extension in ("png","jpg"):
            (output / "industrial" / f"service-panels.{extension}").unlink(missing_ok=True)
        if (args.if_needed and marker.is_file() and marker.read_text().strip() == fingerprint
                and all((output / group / f"{name}.png").is_file()
                        != (output / group / f"{name}.jpg").is_file()
                        for group, names in SETS.items() for name in names)):
            return

        global Image, ImageDraw
        try:
            from PIL import Image, ImageDraw
        except ModuleNotFoundError as error:
            if error.name != "PIL":
                raise
            parser.exit(1, "Generating Signal Breach textures requires Pillow in the build Python environment.\n")

        # Generate everything away from the live cache; publish only complete images.
        with tempfile.TemporaryDirectory(prefix=".textures-", dir=output.parent) as temporary:
            stage = Path(temporary)
            for group in SETS:
                (stage / group).mkdir()
            groups = {name: group for group, names in SETS.items() for name in names}
            for seed, material in PROCEDURAL:
                generate(material.__name__, material, seed, stage / groups[material.__name__])
            edge_wear(stage / "industrial")
            rail_wear(stage / "industrial")
            emissive_fixtures(stage / "lights")
            bulkhead_strips(stage / "lights")
            output.mkdir(parents=True, exist_ok=True)
            marker.unlink(missing_ok=True)
            for group, names in SETS.items():
                (output / group).mkdir(exist_ok=True)
                for name in names:
                    source = stage / group / f"{name}.png"
                    if not source.exists():
                        source = source.with_suffix(".jpg")
                    os.replace(source, output / group / source.name)
                    obsolete = ".png" if source.suffix == ".jpg" else ".jpg"
                    (output / group / (name + obsolete)).unlink(missing_ok=True)
            (stage / ".generator-sha256").write_text(fingerprint + "\n")
            os.replace(stage / ".generator-sha256", marker)


if __name__ == "__main__":
    main()
