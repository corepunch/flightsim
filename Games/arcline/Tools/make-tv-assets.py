#!/usr/bin/env python3
"""Build the tvOS icon and static Home Screen Top Shelf artwork."""
import argparse
import json
from pathlib import Path
from PIL import Image, ImageDraw, ImageFont, ImageOps

RESOURCES = Path(__file__).resolve().parents[1] / "Resources"
CATALOG = RESOURCES / "TVAssets.xcassets"
BRAND = CATALOG / "App Icon & Top Shelf Image.brandassets"
SHELF_ART = Path(__file__).with_name("Artwork") / "TopShelfBackdrop.jpg"
SHELF_WIDE, SHELF_SCREEN, SHELF_HEIGHT = 2320, 1920, 720
SHELF_FORMATS = (("Top Shelf Image", SHELF_SCREEN, "top-shelf-image"),
                 ("Top Shelf Image Wide", SHELF_WIDE, "top-shelf-image-wide"))


def entry(path, **values):
    path.mkdir(parents=True, exist_ok=True)
    (path / "Contents.json").write_text(json.dumps({**values, "info": {"author": "xcode", "version": 1}}, indent=2) + "\n")


def imageset(path, variants):
    records = []
    path.mkdir(parents=True, exist_ok=True)
    for scale, image in variants:
        extension = "png" if "A" in image.getbands() else "jpg"
        name = f"Art@{scale}x.{extension}"
        image.save(path / name, quality=91, optimize=True)
        records.append(dict(idiom="tv", filename=name, scale=f"{scale}x"))
    entry(path, images=records)


def icon_title(size):
    w, h = size
    text = Image.new("RGBA", size)
    draw = ImageDraw.Draw(text)
    font = ImageFont.truetype("/System/Library/Fonts/Supplemental/Arial Bold Italic.ttf", round(h * .15))
    x = round(w * .09)
    y = round(h * .09)
    draw.text((x, y), "ARCLINE", anchor="lt", font=font, fill="#f3feff", stroke_width=max(1, h // 310),
              stroke_fill="#142a37")
    return text


def write_icons():
    source = Image.open(RESOURCES / "Assets.xcassets/AppIcon.appiconset/AppIcon.png").convert("RGB")
    assets = []
    for name, size, scales in (("App Icon", (400, 240), (1, 2)), ("App Icon - App Store", (1280, 768), (1,))):
        folder = BRAND / f"{name}.imagestack"
        layers = ["Wordmark.imagestacklayer", "Race Artwork.imagestacklayer"]
        sizes = [(size[0] * scale, size[1] * scale) for scale in scales]
        for layer in layers:
            entry(folder / layer)
        imageset(folder / layers[0] / "Content.imageset", zip(scales, (icon_title(s) for s in sizes)))
        imageset(folder / layers[1] / "Content.imageset", zip(scales, (ImageOps.fit(source, s, Image.Resampling.LANCZOS, centering=(.5, .61)) for s in sizes)))
        entry(folder, layers=[dict(filename=layer) for layer in layers])
        assets.append(dict(idiom="tv", role="primary-app-icon", filename=folder.name, size=f"{size[0]}x{size[1]}"))
    return assets


def shelf(scale, source):
    size = SHELF_WIDE * scale, SHELF_HEIGHT * scale
    # This plate is framed with room for both the banner trim and the Dock.
    margin = round(source.width * .07)
    source = source.crop((margin, 0, source.width - margin, source.height))
    art = ImageOps.fit(source, size, Image.Resampling.LANCZOS, centering=(.5, .54))
    draw = ImageDraw.Draw(art)
    font = ImageFont.truetype("/System/Library/Fonts/Supplemental/Arial Bold Italic.ttf", 110 * scale)
    # Apple TV can present the wide art through a 1920-pt viewport. Put the
    # title inside that window with room for additional overscan, above the Dock.
    crop_left = (SHELF_WIDE - SHELF_SCREEN) // 2 * scale
    pos = crop_left + 200 * scale, 292 * scale
    options = dict(anchor="lt", font=font, stroke_width=2 * scale)
    bounds = draw.textbbox(pos, "ARCLINE", **options)
    assert bounds[0] >= crop_left + 120 * scale
    assert bounds[2] <= crop_left + 850 * scale and bounds[3] < 460 * scale
    draw.text(pos, "ARCLINE", fill="#f3feff", stroke_fill="#142a37", **options)
    return art


def write_shelves():
    source = Image.open(SHELF_ART).convert("RGB")
    wide = {scale: shelf(scale, source) for scale in (1, 2)}
    for name, width, _ in SHELF_FORMATS:
        left = (SHELF_WIDE - width) // 2
        variants = ((scale, art.crop((left * scale, 0, (left + width) * scale, SHELF_HEIGHT * scale)))
                    for scale, art in wide.items())
        imageset(BRAND / f"{name}.imageset", variants)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--top-shelf-only", action="store_true", help="Leave app icons and brand metadata untouched")
    args = parser.parse_args()
    write_shelves()
    if not args.top_shelf_only:
        assets = write_icons()
        assets.extend(dict(idiom="tv", role=role, filename=f"{name}.imageset", size=f"{width}x{SHELF_HEIGHT}")
                      for name, width, role in SHELF_FORMATS)
        entry(CATALOG)
        entry(BRAND, assets=assets)


if __name__ == "__main__":
    main()
