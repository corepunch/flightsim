#!/usr/bin/env python3
"""Build the tvOS asset catalog from Arcline's existing App Store icon art."""
import json
from pathlib import Path
from PIL import Image, ImageDraw, ImageFont, ImageOps

RESOURCES = Path(__file__).resolve().parents[1] / "Resources"
CATALOG = RESOURCES / "TVAssets.xcassets"
BRAND = CATALOG / "App Icon & Top Shelf Image.brandassets"


def entry(path, **values):
    path.mkdir(parents=True, exist_ok=True)
    (path / "Contents.json").write_text(json.dumps({**values, "info": {"author": "xcode", "version": 1}}, indent=2) + "\n")


def imageset(path, variants):
    records = []
    path.mkdir(parents=True, exist_ok=True)
    for scale, image in variants:
        name = f"Art@{scale}x.png"
        image.save(path / name, optimize=True)
        records.append(dict(idiom="tv", filename=name, scale=f"{scale}x"))
    entry(path, images=records)


def title(size, shelf=False):
    w, h = size
    text = Image.new("RGBA", size)
    draw = ImageDraw.Draw(text)
    font = ImageFont.truetype("/System/Library/Fonts/Supplemental/Arial Bold Italic.ttf", round(h * (.22 if shelf else .15)))
    x = round(w * (.07 if shelf else .09))
    y = round(h * (.56 if shelf else .09))
    draw.text((x, y), "ARCLINE", anchor="lt", font=font, fill="#f3feff", stroke_width=max(1, h // 310),
              stroke_fill="#142a37")
    return text


def main():
    source = Image.open(RESOURCES / "Assets.xcassets/AppIcon.appiconset/AppIcon.png").convert("RGB")
    assets = []
    for name, size, scales in (("App Icon", (400, 240), (1, 2)), ("App Icon - App Store", (1280, 768), (1,))):
        folder = BRAND / f"{name}.imagestack"
        layers = ["Wordmark.imagestacklayer", "Race Artwork.imagestacklayer"]
        sizes = [(size[0] * scale, size[1] * scale) for scale in scales]
        for layer in layers:
            entry(folder / layer)
        imageset(folder / layers[0] / "Content.imageset", zip(scales, (title(s) for s in sizes)))
        imageset(folder / layers[1] / "Content.imageset", zip(scales, (ImageOps.fit(source, s, Image.Resampling.LANCZOS, centering=(.5, .61)) for s in sizes)))
        entry(folder, layers=[dict(filename=layer) for layer in layers])
        assets.append(dict(idiom="tv", role="primary-app-icon", filename=folder.name, size=f"{size[0]}x{size[1]}"))
    for name, width, role in (("Top Shelf Image", 1920, "top-shelf-image"), ("Top Shelf Image Wide", 2320, "top-shelf-image-wide")):
        folder = BRAND / f"{name}.imageset"
        renders = []
        for scale in (1, 2):
            size = (width * scale, 720 * scale)
            art = ImageOps.fit(source, size, Image.Resampling.LANCZOS, centering=(.5, .60)).convert("RGBA")
            art = Image.alpha_composite(art, title(size, shelf=True))
            renders.append((scale, art.convert("RGB")))
        imageset(folder, renders)
        assets.append(dict(idiom="tv", role=role, filename=folder.name, size=f"{width}x720"))
    entry(CATALOG)
    entry(BRAND, assets=assets)


if __name__ == "__main__":
    main()
