"""Pack the CC0 photos and original lettering listed in Art/Rail/README.md."""
from pathlib import Path
from PIL import Image, ImageChops, ImageDraw, ImageFont, ImageOps

GAME = Path(__file__).resolve().parents[4] / "games/harbor-district"
CACHE = GAME.parents[1] / "build/TextureCache/HarborDistrict/Rail"
OUTPUT = GAME / "Data/Rail"


def photo(name, pixels=256):
    with Image.open(CACHE / f"{name}_diff_1k.jpg") as source:
        return source.convert("RGB").resize((pixels, pixels), Image.Resampling.LANCZOS)


def save(name, image):
    image.save(OUTPUT / f"{name}.jpg", quality=91, subsampling=0, optimize=True)


def lettering(word, face, colours, angles):
    # Offset outlines give each letter its own shadow without covering the grout.
    ink, border, fill, accent = colours
    art = Image.new("RGBA", (1024, 512))
    font = ImageFont.truetype(f"/System/Library/Fonts/Supplemental/{face}.ttf", 280)
    for i, (letter, tilt) in enumerate(zip(word, angles)):
        piece = Image.new("RGBA", (460, 460))
        pen = ImageDraw.Draw(piece)
        for dx, dy, stroke, color in [(9, 20, 33, border), (0, 0, 30, border),
                                       (9, 20, 24, ink), (0, 0, 21, ink), (0, 0, 7, fill)]:
            pen.text((230+dx, 220+dy), letter, font=font, anchor="mm",
                     fill=color, stroke_width=stroke, stroke_fill=color)
        art.alpha_composite(piece.rotate(tilt, Image.Resampling.BICUBIC),
                            (-28 + i*202, 25 + (i % 2)*20))
    pen = ImageDraw.Draw(art)
    pen.polygon([(66, 396), (413, 360), (924, 354), (800, 413), (823, 382), (234, 419)], ink)
    pen.polygon([(88, 396), (510, 369), (885, 366), (766, 381)], accent)
    pen.polygon([(80, 120), (50, 38), (100, 79), (126, 16), (146, 78), (200, 39), (168, 115)], ink)
    pen.line([(88, 100), (156, 95)], accent, 10)
    for x, y, radius in [(48, 225, 15), (78, 196, 8), (914, 260, 12), (953, 243, 21),
                         (933, 300, 6), (210, 62, 6), (480, 436, 9)]:
        pen.ellipse((x-radius, y-radius, x+radius, y+radius), accent, ink, 4)
    for x, y in [(290, 463), (301, 434), (691, 426), (702, 470), (745, 421)]:
        pen.line([(x, 382), (x, y)], ink, 4)
        pen.ellipse((x-4, y-5, x+4, y+5), ink)
    return art.resize((512, 256), Image.Resampling.LANCZOS)


def main():
    OUTPUT.mkdir(exist_ok=True)
    save("deck", photo("weathered_planks"))
    save("roof", ImageOps.autocontrast(photo("corrugated_iron_02")).point(lambda x: 104+0.52*x))
    steel = photo("green_metal_rust", 128)
    save("steel", ImageOps.colorize(steel.convert("L"), "#092829", "#bad4bf", "#346e63", midpoint=72))
    tiles = photo("long_white_tiles").transpose(Image.Transpose.ROTATE_90)
    save("tile", tiles)
    wall = Image.new("RGB", (512, 512))
    for row, tag in enumerate([
        lettering("TIDE", "Arial Black", ("#231638", "#ff9348", "#50ded7", "#fff68a"), [14, -6, 8, -9]),
        lettering("DOCK", "Impact", ("#172635", "#42d3c8", "#ffac3a", "#eb4b75"), [-10, 7, -5, 14]),
    ]):
        base = Image.new("RGB", tag.size)
        for x in (0, 256):
            base.paste(tiles, (x, 0))
        painted = ImageChops.multiply(tag.convert("RGB"), base)
        base.paste(painted, mask=tag.getchannel("A"))
        wall.paste(base, (0, row*256))
    save("wall", wall)


if __name__ == "__main__":
    main()
