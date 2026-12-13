#!/usr/bin/env python3
"""Offline authoring only. Build Harbor's CC0 facades from the credited inputs."""
import argparse
import json
from pathlib import Path
from PIL import Image, ImageEnhance, ImageOps, ImageFilter

p = argparse.ArgumentParser(description=__doc__)
p.add_argument("--layout-only", action="store_true", help="rebuild openings from crop measurements, keeping the cooked photos")
p.add_argument("sources", type=Path, nargs="?", help="directory with the original files listed in FACADES.md")
p.add_argument("output", type=Path, help="target façade data directory")
args = p.parse_args()
if not args.layout_only and not args.sources:
    p.error("provide the photo directory or --layout-only")
args.output.mkdir(parents=True, exist_ok=True)
entries = []

def photo(filename):
    with Image.open(args.sources / filename) as im:
        return im.convert("RGB")

# authored façade cooks are deterministic; normalized geometry follows calibrated crops.
def grade(im, color, brightness=1):
    im = ImageEnhance.Color(im).enhance(.50)
    return Image.blend(im, Image.new("RGB", im.size, color), .16).point(
        [round(min(255, v * brightness)) for v in range(256)] * 3)
if not args.layout_only:
    sample = photo("shop_front3.png")
    carpentry = photo("shop_front5.png")
    upper = sample.crop((0, 7, 1024, 279))
    # Remove two modern plastic wall fittings by transplanting nearby painted brick.
    upper.paste(sample.crop((323, 88, 371, 144)), (392, 81))
    upper.paste(sample.crop((307, 87, 370, 159)), (560, 80))
# One profile applies to the whole upper storey ring. Latitude follows the
# rectified image: the original dentils and string courses, not painted copies.
profile = dict(overhang=.36, returnV=[.073, .116],
               courses=[dict(top=.5, bottom=.522, projection=.255),
                        dict(top=.522, bottom=.543, projection=.145),
                        dict(top=.543, bottom=.565, projection=.072)])
for side in range(4):
    filename = f"mercer-photo-{side}.jpg"
    if not args.layout_only:
        canvas = Image.new("RGB", (1024, 544))
        for k in range(2):
            mirror = (side + k) % 2 if side < 2 else side % 2
            band = ImageOps.mirror(upper) if mirror else upper
            canvas.paste(grade(band, (147, 126, 101), 0.94 + k * 0.035), (0, k * 272))
        canvas.save(args.output / filename, quality=89, optimize=True)
    windows = [(53, 78, 142, 267), (201, 77, 291, 268), (450, 76, 534, 268),
               (694, 81, 782, 272), (854, 78, 935, 272)]
    details = []
    for row in (0, 1):
        for l, t, r, b in windows:
            mirror = (side + row) % 2 if side < 2 else side % 2
            if mirror: l, r = 1024-r, 1024-l
            details.append(dict(rect=[round(l/1024,6), round((t+272*row)/544,6),
                                      round(r/1024,6), round((min(b,268)+272*row)/544,6)],
                                depth=-0.058, sill=None))
    face = dict(file=filename, placementID="r1c1.corner", side=side, span="upper", details=details)
    if side == 0:
        face["upperProfile"] = profile
    entries.append(face)

def store(name, im):
    im.save(args.output / f"mercer-{name}.jpg", quality=89, optimize=True)

# Replace the photographed retailer's paper coverings/branding with clean
# reflected-glass crops from the same panes. Keep the actual oak frames/joinery.
if not args.layout_only:
    glass = ImageEnhance.Brightness(carpentry.crop((549, 152, 676, 195)).resize((156, 207))).enhance(1.30)
    for i, (l, t, r, b) in enumerate([(192,183,325,366),(363,183,503,371),
                                      (543,190,675,369),(699,189,806,369)]):
        patch = ImageOps.mirror(glass) if i % 2 else glass
        patch = ImageEnhance.Brightness(patch).enhance((1.12,.88,1.04,.94)[i])
        # Soft edges retain the photographed frame and its dark contact shadow.
        mask = Image.new("L", (r-l,b-t))
        mask.paste(255,(7,7,r-l-7,b-t-7))
        mask = mask.filter(ImageFilter.GaussianBlur(2.5))
        carpentry.paste(patch.resize((r-l,b-t)), (l,t),mask)
    store("display", grade(carpentry.crop((176, 127, 823, 552)), (95, 82, 68), .84))
    store("door", grade(carpentry.crop((341, 144, 513, 556)), (86, 73, 58), .88))
    store("brick", grade(carpentry.crop((7, 130, 151, 506)).resize((144, 376)), (169, 148, 127), 1.14))
    store("stone", grade(sample.crop((595, 409, 656, 750)).resize((96, 288)), (158, 142, 116), .84))

def freight(source, filename, side, crop, regions, exposure):
    if not args.layout_only:
        image = photo(source).crop(crop)
        image.thumbnail((1024, 768), Image.Resampling.LANCZOS)
        image = ImageEnhance.Color(image).enhance(0.85)
        image = ImageEnhance.Brightness(image).enhance(exposure)
        image.save(args.output / filename, quality=88, optimize=True)
    a, b, c, d = crop
    details = []
    for (left, top, right, bottom), depth, sill in regions:
        rect = [(left-a)/(c-a), (top-b)/(d-b), (right-a)/(c-a), (bottom-b)/(d-b)]
        assert all(0 <= coord <= 1 for coord in rect), rect
        details.append(dict(rect=[round(v, 5) for v in rect], depth=depth, sill=sill))
    entries.append(dict(file=filename, placementID="r2c3.corner", side=side, span="full", details=details))

freight("1164453.jpg", "freight-fire-escape.jpg", 2, (54, 0, 1110, 793), [
    ((83,13,353,140),-0.085,0.036), ((801,14,1061,143),-0.085,0.036),
    ((87,310,350,546),-0.11,0.045), ((806,310,1059,548),-0.12,0.045),
    ((400,221,762,241),0.23,0), ((305,653,753,668),0.26,0),
], 1.14)
freight("1410146.jpg", "freight-brick-return.jpg", 1, (0, 0, 1200, 785), [
    ((626,571,706,697),-0.14,0.066), ((941,573,1018,699),-0.14,0.066),
    ((815,6,831,771),0.066,0),
], 0.88)
# The placement traces the major landings and stair runs in the source crop.
def fx(x):
    return round((x-54)/(1110-54), 5)

def fy(y):
    return round(y/793, 5)

next(e for e in entries if e["file"] == "freight-fire-escape.jpg")["metalwork"] = {
    "projection": 0.62,
    "landings": [[fx(a),fy(y),fx(b)] for a,y,b in [
        (388,230,762), (687,445,770), (306,656,766),
    ]],
    "flights": [[fx(x1),fy(y1),fx(x2),fy(y2)] for x1,y1,x2,y2 in [
        (500,223,702,444), (700,452,459,652), (471,657,607,792),
    ]],
}
def cook_neighbor(tag, placement_id, size, height, rows, floors, blank, entry, tint, bay_sides=None):
    """Assemble camera-rectified photo courses. Cuts share the pasted sample UVs."""
    for side in range(4):
        width = size[side % 2]
        w, h = (512 if width >= 12 else 416), (896 if height >= 24 else 640)
        # Surveyed courses are already composed to the wall's metric aspect.
        # Keep the native pixels and cut every bay, including the street row.
        measured = (bay_sides or {}).get(side)
        if measured:
            w = measured[0][1][0]
            h = round(w * (height - .105) / width)
        ground = round(3.35 / (height - .105) * h)
        upper = h - ground
        if not args.layout_only:
            canvas = Image.new("RGB", (w, h))
        details = []

        def layer(tile, y, y1, flip, light):
            im, (ww, hh), openings = tile
            if measured:
                # A cut face must preserve the photographic bay's aspect in
                # metres. Reject an undersized strip rather than stretching it.
                scale_ratio = (width / ww) / ((height - .105) * (y1-y) / h / hh)
                if not openings or not .95 <= scale_ratio <= 1.05:
                    raise ValueError(f"{tag} side {side}: missing or distorted photo bays ({scale_ratio:.3f})")
            if not args.layout_only:
                if flip:
                    im = ImageOps.mirror(im)
                paste = grade(im, tint, light).resize((w, y1-y), Image.Resampling.LANCZOS)
                canvas.paste(paste, (0, y))
            for l, t, r, b in openings:
                if flip:
                    l, r = ww-r, ww-l
                details.append(dict(rect=[round(l/ww,6), round((y+t*(y1-y)/hh)/h,6),
                                          round(r/ww,6), round((y+b*(y1-y)/hh)/h,6)],
                                    depth=-0.12 if measured else -0.065,
                                    sill=0.055 if measured else (0.035 if tag == "cooper-brick" else None)))

        primary_sides = {"exchange-house": (0,3), "cooper-brick": (1,2), "ledger-annex": (2,3)}[tag]
        front = side in primary_sides
        for floor in range(rows):
            y, y1 = [round(upper*f/rows) for f in (floor,floor+1)]
            if measured:
                variants = measured
            elif side in (1, 3) and floors[1]:
                variants = floors[1]
            else:
                variants = floors[0]
            key = (floor + side * 2 + floor//3) % len(variants)
            layer(variants[key], y, y1, side in (2, 3), (0.97,1.01,0.98,1.025)[(floor+side)%4])

        # Each street elevation reads as a real building all the way to grade.
        # Tile authentic panes at street level, but cut a human-scale entrance
        # into the photographic band on just one street side.
        base_tile = measured[1 % len(measured)] if measured else (floors[side % 2] or floors[0])[-1]
        layer(base_tile, upper, h, side in (2,3), .87)
        if not args.layout_only:
            skin, _ = blank
            shoe = grade(skin, tint, .91).resize((w, max(2, round(ground * .12))),
                                                  Image.Resampling.LANCZOS)
            canvas.paste(shoe,(0,h-shoe.height))
        # One clearly visible primary entrance, and an unmarked service return.
        if front:
            at = (.28,.32,.71,.64)[side]
            door_width = 1.65 if side in (0,1) else 1.30
            if tag == "cooper-brick":
                at, door_width = 0.502, 1.17
            dw = round(w * door_width / width)
            dh = round(ground * (.81 if side in (0,1) else .77))
            x, y = round(w*at)-dw//2, h-dh
            pad = max(2, round(w*(.09 if tag == "cooper-brick" else .28)/width))
            # The stone/brick surround is part of the same photograph, not
            # an opaque frame covering the rest of the texture.
            if not args.layout_only:
                surround = grade(skin,tint,.86).resize((dw+2*pad,dh+pad),Image.Resampling.LANCZOS)
                canvas.paste(surround,(x-pad,y-pad))
                element = entry if side in (0,1,2) else ImageOps.mirror(entry)
                canvas.paste(grade(element,tint,.83).resize((dw,dh),Image.Resampling.LANCZOS),(x,y))
            # Trim each street bay to the actual edge of the doorway surround.
            left, right = (x-pad)/w, (x+dw+pad)/w
            trimmed = []
            for item in details:
                l,t,r,b = item["rect"]
                if b <= (y-pad)/h or r <= left or l >= right:
                    trimmed.append(item)
                    continue
                for a,c in ((l,left),(right,r)):
                    if (c-a)*width > 0.4:
                        trimmed.append(dict(item,rect=[round(a,6),t,round(c,6),b]))
            details = trimmed
            details.append(dict(door=True,rect=[round(q,6) for q in (x/w,y/h,(x+dw)/w,1)],depth=-0.095,sill=None))

        name = f"mercernorth-{tag}-{side}.jpg"
        if not args.layout_only:
            canvas.save(args.output/name, quality=86, optimize=True)
        entries.append(dict(file=name,placementID=placement_id,side=side,span="full",details=details))


def tiles(source, bounds, windows):
    """Convert measured pixel crop anchors and window bounds to local coordinates."""
    l,t,r,b = bounds
    return (source.crop(bounds) if source else None, (r-l,b-t), [(a-l,c-t,d-l,e-t) for a,c,d,e in windows
                                  if l<=a<d<=r and t<=c<e<=b])


# Exchange House: concrete ledges and dark ribbon glazing above the entrance.
cream = None if args.layout_only else photo("building_office2.png")
cream_tiles = [tiles(cream,(6,a,501,b),[(x,a+65,x+57,a+137) for x in (29,111,190,269,346,425)])
               for a,b in [(0,203),(203,407),(407,612),(612,817),(817,1023)]]
cream_end = [tiles(cream,(20,a,369,b),[(x,a+65,x+57,a+137) for x in (29,111,190,269)])
             for a,b in [(0,203),(203,407),(407,612),(612,817),(817,1023)]]
# Scouser office 2: six bays per 512px course, 204–205px storey pitch.
# A 3.35m storey on an 18.4m wall calls for ~1120px, not the 349px end crop.
# Splice an extra complete bay between two six-bay runs at the concrete piers.
def exchange_course(top, bottom):
    pitch = bottom - top
    if not args.layout_only:
        strip = cream.crop((0, top, 512, bottom))
        extra = strip.crop((94, 0, 174, pitch))
        course = Image.new("RGB", (strip.width * 2 + extra.width, pitch))
        course.paste(strip)
        course.paste(extra, (512, 0))
        course.paste(ImageOps.mirror(strip), (592, 0))
    # Frame edges, not pane centres. Keep the white border on each return.
    spans = [(23,93), (102,172), (182,251), (260,330), (339,409), (418,487)]
    width = 512*2+80
    bays = spans + [(520,590)] + [(width-r,width-l) for l,r in reversed(spans)]
    return (None if args.layout_only else course), (width,pitch), [(l,54,r,147) for l,r in bays]

exchange_east = [exchange_course(a,b) for a,b in
                 [(0,203),(203,407),(407,612),(612,817),(817,1023)]]
entry_white = stoney = None
if not args.layout_only:
    entry_white = sample.crop((435,430,549,708))
    # Transplant clean reflected lower glass over a small photographer-captured agency decal.
    entry_white.paste(sample.crop((466,549,521,572)).resize((57,80)), (27,52))
    stoney = (cream.crop((91,4,363,40)),[])
cook_neighbor("exchange-house", "r1c1.east-office", (14.8,18.4),30,8,(cream_tiles,cream_end),
              stoney, entry_white,(164,152,125), bay_sides={1:exchange_east})

# Cooper Brick: steel industrial windows, sill courses and real fired brick.
cooper = None if args.layout_only else photo("building_side2.png")
cooper_tiles = [
    tiles(cooper,(12,0,1012,454),[(103,79,192,344),(363,79,452,344),(565,80,926,344)]),
    tiles(cooper,(12,451,1012,824),[(99,535,470,800),(561,535,928,800)])]
cooper_end = [
    tiles(cooper,(30,0,983,478),[(98,79,195,346),(359,79,456,347),(565,80,926,346)]),
    tiles(cooper,(24,458,1010,819),[(98,535,470,795),(562,535,928,795)])]
cooper_entry = None if args.layout_only else photo("shop_front7.png").crop((510,228,975,731))
cook_neighbor("cooper-brick", "r1c1.south-shop", (10.9,15.2),16,4,(cooper_tiles,cooper_end),
              (cooper.crop((400,365,520,453)) if cooper else None,[]),cooper_entry,(140,112,96))

# Ledger Annex: thinner glazing bays, blinds, stepped brick spandrels.
ledger = None if args.layout_only else photo("building_office5.png")
ledger_tiles = [
    tiles(ledger,(0,a,1024,b),[(l,a+46,l+57,a+159) for l in (75,215,345,486,619,757,892)])
    for a,b in [(0,228),(228,431),(431,657)]]
ledger_end = [
    tiles(ledger,(260,a,837,b),[(l,a+46,l+57,a+158) for l in (345,486,619,757)])
    for a,b in [(0,228),(228,431),(431,657)]]
ledger_entry = None if args.layout_only else ImageEnhance.Color(entry_white).enhance(.25)
cook_neighbor("ledger-annex", "r1c1.south-office", (17.1,9.4),19,5,(ledger_tiles,ledger_end),
              (ledger.crop((285,176,614,214)) if ledger else None,[]),ledger_entry,(154,142,128))


if args.layout_only:
    for face in entries:
        with Image.open(args.output / face["file"]) as image:
            image.verify()

(args.output / "facades.json").write_text(json.dumps(entries, indent=2) + "\n")
