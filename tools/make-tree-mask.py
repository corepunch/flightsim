#!/usr/bin/env python3
"""Build a grayscale tree placement PNG from RGB aerial imagery."""
import argparse
import json

from PIL import Image, ImageChops, ImageDraw, ImageFilter

parser = argparse.ArgumentParser(description=__doc__)
parser.add_argument("image")
parser.add_argument("mask")
parser.add_argument("--size", type=int, default=1024, help="Longest mask edge in pixels")
parser.add_argument("--max-green", type=int, default=85, help="Maximum green brightness for canopy")
parser.add_argument("--min-texture", type=int, default=4, help="Minimum local luminance variation")
parser.add_argument("--blur", type=float, default=1.5, help="Edge feather radius in mask pixels")
parser.add_argument("--exclude", type=argparse.FileType("r"), help="JSON polygons of known open parcels in normalized image coordinates")
args = parser.parse_args()
if args.size < 1:
    parser.error("--size must be positive")

with Image.open(args.image) as source:
    detail_image = source.convert("RGB")
detail_image.thumbnail((2 * args.size, 2 * args.size), Image.Resampling.BOX)
image = detail_image.copy()
image.thumbnail((args.size, args.size), Image.Resampling.BOX)
luma = image.convert("L")
# Measure crown-scale variation before shrinking to the placement grid, where
# the fine mottling of a forest and the wider stripes of a field can look alike.
fine_luma = detail_image.convert("L")
detail = ImageChops.difference(fine_luma, fine_luma.filter(ImageFilter.BoxBlur(1)))
texture = detail.resize(image.size, Image.Resampling.BOX).filter(ImageFilter.BoxBlur(2))
canopy = []
shaded_canopy = []
for (r, g, b), t in zip(image.getdata(), texture.getdata()):
    canopy.append(255 if 22 <= g <= args.max_green and g >= r + 4 and g >= b + 7 and t >= args.min_texture else 0)
    # Shaded crowns can lose some green and texture within an established stand.
    shaded_canopy.append(
        180 if 19 <= g <= min(68, args.max_green) and g >= r - 1 and g >= b + 4
        and t >= max(2, args.min_texture - 1) else 0
    )


def grayscale(values):
    layer = Image.new("L", image.size)
    layer.putdata(values)
    return layer


def crop_rows(luminance):
    # Repeated crop rows have one strong gradient direction over a whole parcel.
    # Forest texture varies in every direction over the same window.
    responses = []
    for dx, dy in ((1, 0), (0, 1), (1, 1), (1, -1)):
        forward = ImageChops.offset(luminance, dx, dy)
        backward = ImageChops.offset(luminance, -dx, -dy)
        response = ImageChops.difference(forward, backward)
        if dx and dy:
            response = response.point(lambda value: round(value * 0.7071))
        responses.append(response.filter(ImageFilter.BoxBlur(5)))
    rows = []
    for gradients in zip(*(response.getdata() for response in responses)):
        strongest, weakest = max(gradients), min(gradients)
        rows.append(255 if strongest >= 6 and weakest <= 0.60 * strongest else 0)
    # A majority filter rejects isolated edges such as a forest boundary or a road.
    return grayscale(rows).filter(ImageFilter.MedianFilter(7))


rows = crop_rows(luma)
seeds = ImageChops.subtract(grayscale(canopy).filter(ImageFilter.MedianFilter(3)), rows)
# Require canopy across most of the window so a rough parcel edge or roadside
# vegetation cannot seed trees across an adjacent field.
stand = seeds.filter(ImageFilter.BoxBlur(5)).point(lambda density: 255 if density >= 105 else 0)
canopy_cover = ImageChops.lighter(seeds, grayscale(shaded_canopy))
accepted = ImageChops.darker(stand, canopy_cover).filter(ImageFilter.MedianFilter(3))
mask = ImageChops.subtract(accepted, rows).filter(ImageFilter.GaussianBlur(args.blur))
if args.exclude:
    clearings = Image.new("L", image.size)
    draw = ImageDraw.Draw(clearings)
    with args.exclude as source:
        for polygon in json.load(source):
            draw.polygon([(u * image.width, v * image.height) for u, v in polygon], fill=255)
    mask = ImageChops.multiply(mask, ImageChops.invert(clearings.filter(ImageFilter.GaussianBlur(args.blur))))
# A small grayscale palette keeps the feathered mask compact.
mask = mask.quantize(colors=16, method=Image.Quantize.MEDIANCUT, dither=Image.Dither.NONE)
mask.save(args.mask, optimize=True, bits=4)
print(f"{mask.width} × {mask.height}, {sum(mask.convert('L').histogram()[128:]) / (mask.width * mask.height):.1%} core tree cover")
