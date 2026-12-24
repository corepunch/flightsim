#!/usr/bin/env python3
"""Build Kestrel Frontier's layered Apple TV icon and Top Shelf art with Pillow."""

import json
from pathlib import Path

from PIL import Image, ImageDraw, ImageFont, ImageOps


ROOT = Path(__file__).resolve().parents[2]
GAME = ROOT / 'games/kestrel-frontier'
CATALOG = GAME / 'art/tv-assets.xcassets'
BRAND = CATALOG / 'App Icon & Top Shelf Image.brandassets'


def catalog_item(folder, **properties):
    folder.mkdir(parents=True, exist_ok=True)
    contents = {**properties, 'info': {'author': 'xcode', 'version': 1}}
    (folder / 'Contents.json').write_text(json.dumps(contents, indent=2) + '\n')


def image_set(folder, variants):
    folder.mkdir(parents=True, exist_ok=True)
    entries = []
    for scale, picture in variants:
        extension = 'png' if picture.mode == 'RGBA' else 'jpg'
        name = f'Art@{scale}x.{extension}'
        picture.save(folder / name, optimize=True, quality=86)
        entries.append({'idiom': 'tv', 'filename': name, 'scale': f'{scale}x'})
    catalog_item(folder, images=entries)


def icon(size, pilot, scene):
    width, height = size
    portrait = ImageOps.contain(pilot, (round(width * 0.6), round(height * 0.9)), Image.Resampling.LANCZOS)
    foreground = Image.new('RGBA', size)
    foreground.alpha_composite(portrait, (round(width * 0.26) - portrait.width // 2, height - portrait.height))
    background = ImageOps.fit(scene, size, Image.Resampling.LANCZOS).convert('RGB')
    return foreground, background


def shelf(size, scale, scene):
    art = ImageOps.fit(scene, size, Image.Resampling.LANCZOS, centering=(0.5, 0.47))
    font = ImageFont.truetype(str(ROOT / 'resources/fonts/Oxanium-Bold.ttf'), 90 * scale)
    title = ImageDraw.Draw(art)
    # The wide image can be centered within a 1920-point screen.
    title_x = (size[0] // scale - 1920) // 2 + 132
    for word, y in (('KESTREL', 260), ('FRONTIER', 356)):
        title.text((title_x * scale, y * scale), word, font=font, fill='#fff1db',
                   stroke_width=scale, stroke_fill='#171e26', anchor='lt')
    return art


def main():
    pilot = Image.open(GAME / 'briefing/Lancer1.png').convert('RGBA')
    pilot = pilot.crop(pilot.getbbox())
    scene = Image.open(GAME / 'menu/background.jpg').convert('RGB')
    assets = []
    for name, size, scales in (
        ('App Icon', (400, 240), (1, 2)),
        ('App Icon - App Store', (1280, 768), (1,)),
    ):
        folder = BRAND / f'{name}.imagestack'
        renders = [icon((size[0] * scale, size[1] * scale), pilot, scene) for scale in scales]
        layers = ('Pilot.imagestacklayer', 'Frontier.imagestacklayer')
        for layer, pictures in zip(layers, zip(*renders)):
            catalog_item(folder / layer)
            image_set(folder / layer / 'Content.imageset', zip(scales, pictures))
        catalog_item(folder, layers=[{'filename': layer} for layer in layers])
        assets.append({'idiom': 'tv', 'role': 'primary-app-icon', 'filename': folder.name,
                       'size': f'{size[0]}x{size[1]}'})
    for name, width, role in (
        ('Top Shelf Image', 1920, 'top-shelf-image'),
        ('Top Shelf Image Wide', 2320, 'top-shelf-image-wide'),
    ):
        folder = BRAND / f'{name}.imageset'
        image_set(folder, ((scale, shelf((width * scale, 720 * scale), scale, scene)) for scale in (1, 2)))
        assets.append({'idiom': 'tv', 'role': role, 'filename': folder.name, 'size': f'{width}x720'})
    catalog_item(CATALOG)
    catalog_item(BRAND, assets=assets)


if __name__ == '__main__':
    main()
