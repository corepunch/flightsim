"""Print eight transparent pieces for the wall decal atlas. No masonry is baked in."""
from pathlib import Path
from random import Random

from PIL import Image, ImageDraw, ImageFont

FONTS = Path("/System/Library/Fonts/Supplemental")
OUTPUT = Path(__file__).resolve().parents[4] / "plugins/buildings/textures/architecture/street-art.png"

# Each hand sets its own baseline, tilt, ink, halo, upper and lower colours.
PIECES = [
    ("WAKE", "Arial Black", (16, -6, 12, -9), (8, -20, 16, -9),
     ("#181638", "#ff6942", "#fcf6cd", "#45ded7", "#2172ad")),
    ("MOTH", "Impact", (-16, 5, -12, 8), (2, 28, -10, -32),
     ("#301134", "#7effa1", "#fff4a8", "#fa7e87", "#ba2466")),
    ("YARD", "Trebuchet MS Bold Italic", (9, -8, 8, 20), (12, -5, -11, 18),
     ("#102332", "#f64c46", "#f9f0cf", "#fac728", "#e65913")),
    ("GULL", "Comic Sans MS Bold", (-11, 14, -4, 7), (-16, 23, -10, 4),
     ("#161329", "#ffbe44", "#faf4ef", "#ddd2fa", "#9373ce")),
    ("FUSE", "Impact", (22, 7, -13, -9), (28, 12, -26, -6),
     ("#192027", "#65ecfd", "#ffffdd", "#bded55", "#35ad87")),
    ("SALT", "Georgia Bold Italic", (-9, 6, 16, -3), (15, -13, 12, -12),
     ("#26172c", "#e7ebd8", "#ffbeb3", "#fe6165", "#c43250")),
    ("RUSH", "Arial Black", (12, -13, -6, 13), (-17, 18, 30, -10),
     ("#140e25", "#ff81bc", "#fbfdf8", "#c6cbcd", "#72778f")),
    ("BOLT", "Arial Bold Italic", (14, -9, 13, -16), (21, -22, 6, -7),
     ("#151432", "#ffef76", "#fdcced", "#bd7dd9", "#6270d3")),
]


def piece(index, word, font, angles, baseline, palette):
    rng = Random(index)
    dark, halo, light, mid, deep = palette
    art = Image.new("RGBA", (1024, 512))
    pen = ImageDraw.Draw(art)
    for _ in range(66):
        x, y = rng.randrange(65, 960), rng.randrange(110, 388)
        r = rng.choice([3, 5, 6, 11, 29, 48, 65])
        pen.ellipse((x-r, y-r, x+r, y+r), rng.choice([halo, halo, deep]), dark, 3)
    for _ in range(19):
        x, y = rng.randrange(144, 869), rng.randrange(375, 482)
        r = rng.randrange(2, 7)
        pen.line((x, 240, x, y), dark, r)
        pen.ellipse((x-r, y-r, x+r, y+r+3), dark)
    if index % 2:
        pen.polygon([(43, 309), (133, 188), (83, 171), (324, 58), (315, 326),
                     (988, 246), (919, 363), (974, 368), (719, 453)], halo)
    else:
        pen.polygon([(21, 101), (477, 275), (997, 66), (806, 287), (934, 429),
                     (474, 354), (23, 432), (167, 274)], dark)
    # Stack the pieces as one silhouette, then interlock the individual letters.
    face = ImageFont.truetype(str(FONTS / (font + ".ttf")), 300)
    glyphs = []
    for i, (letter, tilt, offset) in enumerate(zip(word, angles, baseline)):
        mask = Image.new("L", (460, 460))
        ImageDraw.Draw(mask).text((230, 230), letter, 255, font=face, anchor="mm", stroke_width=7)
        mask = mask.crop(mask.getbbox()).resize((212, 254), Image.Resampling.LANCZOS)
        mask = mask.rotate(tilt, Image.Resampling.BICUBIC, expand=True)
        glyphs.append((mask, 216+194*i-mask.width//2, 248+offset-mask.height//2))
    for radius, color, dx, dy in [(41, halo, 9, 7), (30, dark, 14, 22), (22, dark, 0, 0)]:
        for mask, x, y in glyphs:
            for a,b in [(1,0),(-1,0),(0,1),(0,-1),(.72,.72),(.72,-.72),(-.72,.72),(-.72,-.72)]:
                art.paste(color, (x+dx+round(radius*a), y+dy+round(radius*b),
                                  x+dx+round(radius*a)+mask.width, y+dy+round(radius*b)+mask.height), mask)
    for i,(mask,x,y) in enumerate(glyphs):
        paint = Image.new("RGBA", mask.size, mid)
        w,h = mask.size
        d = ImageDraw.Draw(paint)
        d.polygon([(0,0),(w,0),(w,h*.34),(0,h*.48)], light)
        d.polygon([(0,h*.64),(w,h*.53),(w,h),(0,h)], deep)
        for _ in range(15):
            u,v = rng.randrange(w),rng.randrange(h)
            r = rng.randrange(2,9)
            d.ellipse((u-r,v-r,u+r,v+r),rng.choice([light,mid,deep]))
        for du,dv in [(-12,0),(12,0),(0,-12),(0,12)]:
            art.paste(dark,(x+du,y+dv,x+du+w,y+dv+h),mask)
        art.paste(paint,(x,y),mask)
    # An arrow, a crown, a lightning strike or a staring eye breaks the word silhouette.
    if index%4 == 0:
        pen.polygon([(93,399),(657,362),(597,387),(881,365),(840,329),(997,368),
                     (814,468),(854,412),(482,441),(517,408)],dark)
        pen.polygon([(208,397),(609,379),(554,403),(917,379),(885,363),(965,374),
                     (862,433),(887,401),(511,424),(563,396)],light)
    elif index%4 == 1:
        pen.polygon([(344,114),(302,36),(399,74),(446,13),(493,75),(575,24),(548,105)],dark)
        pen.polygon([(359,98),(340,62),(408,89),(445,36),(481,89),(545,52),(534,92)],halo)
    elif index%4 == 2:
        pen.polygon([(676,16),(508,206),(589,209),(376,478),(680,167),(591,162),(767,23)], dark)
        pen.polygon([(676,36),(535,196),(612,199),(452,393),(656,176),(568,173),(730,40)],halo)
    else:
        pen.ellipse((707,255,931,437),light,dark,15)
        pen.ellipse((765,262,907,404),halo,dark,9)
        pen.ellipse((802,281,885,379),dark)
        pen.ellipse((811,295,844,326),"white")
    for x,y in [(96,182),(886,95),(679,364)]:
        pen.polygon([(x-26,y),(x-5,y-6),(x,y-42),(x+6,y-6),(x+27,y),
                     (x+5,y+5),(x,y+39),(x-6,y+5)],"white")
    return art.resize((496,240),Image.Resampling.LANCZOS)


if __name__ == "__main__":
    sheet = Image.new("RGBA",(1024,1024))
    for i, spec in enumerate(PIECES):
        sheet.alpha_composite(piece(i,*spec),(i%2*512+8,i//2*256+8))
    sheet.save(OUTPUT,optimize=True)
