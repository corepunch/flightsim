#!/usr/bin/env python3
"""Replay Harbor's bounded vehicle textures from the archived exact masters.

The ordinary source cook still exists; this is the lossless-original replay
path for the certified old finish and livery art, not a second runtime loader.
"""
import argparse
import hashlib
import io
from pathlib import Path
import zipfile

from PIL import Image

PREFIX = "originals/games/harbor-district/data/vehicles/"
MASTER_HASH = {
    "rail/loop-coach.png": "7b38d6d5be032cb7d07ba49617c68e58e5b00ff8498743ea708faf8cb1965a87",
    "shared/Logos.png": "97df5253b3f2b92246c31456bb9984c76dbe0b103eeda7bd957b6e4423428c05",
}

def master(archive, name, size):
    raw = archive.read(PREFIX + name)
    if hashlib.sha256(raw).hexdigest() != MASTER_HASH[name]:
        raise ValueError(f"{name}: wrong archived source master")
    image = Image.open(io.BytesIO(raw))
    image.load()
    if image.size != size:
        raise ValueError(f"{name}: wrong dimensions")
    return image

def save(image, path):
    path.parent.mkdir(parents=True, exist_ok=True)
    image.save(path, optimize=True)
    actual = Image.open(path).convert(image.mode)
    if actual.size != image.size or actual.tobytes() != image.tobytes():
        raise ValueError(f"{path}: PNG did not preserve the derived pixels")
    return actual

def derive(archive, output):
    with zipfile.ZipFile(archive) as source:
        rail = master(source, "rail/loop-coach.png", (1024, 512))
        logos = master(source, "shared/Logos.png", (512, 1024))
    # Preserve the original chart's normalized UV and full vertical density;
    # reducing both axes or slicing the body mesh is not needed.
    save(rail.resize((512, 512), Image.Resampling.LANCZOS),
         output / "rail/loop-coach.png")
    restored = Image.new(logos.mode, logos.size)
    pages = []
    for index in range(2):
        crop = logos.crop((0, index * 512, 512, (index + 1) * 512))
        page = save(crop, output / f"shared/Logos-{index}.png")
        restored.paste(page, (0, index * 512))
        pages.append(page)
    if restored.tobytes() != logos.tobytes():
        raise ValueError("Livery pages do not reconstruct the exact source")
    for index in range(16):
        x, y = (index % 2)*256, (index//2)*128
        local = ((index % 8)//2)*128
        if logos.crop((x,y,x+256,y+128)).tobytes() != pages[index//8].crop(
                (x,local,x+256,local+128)).tobytes():
            raise ValueError(f"Livery {index}: original cell changed")

if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("archive", type=Path)
    parser.add_argument("output", type=Path, help="derived data/vehicles directory")
    args = parser.parse_args()
    derive(args.archive,args.output)
