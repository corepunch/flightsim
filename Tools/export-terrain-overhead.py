#!/usr/bin/env python3
"""Reassemble an extracted terrain tile atlas into map coordinates. Requires Pillow."""

import argparse
from pathlib import Path
import struct
import zipfile

from PIL import Image, ImageOps


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("atlas", type=Path)
    parser.add_argument("native", type=Path, help="ZIP containing the native tile placement tables")
    parser.add_argument("output", type=Path)
    parser.add_argument("--size", type=int, choices=(2048, 4096, 8192, 16384), default=8192,
                        help="width of the whole map in pixels; 16384 keeps every source texel")
    parser.add_argument("--patches", type=int, nargs=4, metavar=("LEFT", "TOP", "COLUMNS", "ROWS"),
                        default=(0, 0, 16, 16), help="export only this window of the 16×16 patch grid")
    args = parser.parse_args()
    left, top, columns, rows = args.patches
    if min(left, top) < 0 or min(columns, rows) < 1 or left + columns > 16 or top + rows > 16:
        parser.error("the patch window lies outside the 16×16 grid")
    with zipfile.ZipFile(args.native) as native:
        patch_ids = native.read("texture_ids.bin")
        layout = native.read("layout.bin")
        tile_count = native.getinfo("pixels.bin").file_size // (64 * 64)
    atlas = Image.open(args.atlas).convert("RGBA").convert("RGB")
    if len(patch_ids) != 256 or len(layout) % 512 or max(patch_ids) >= len(layout) // 512:
        parser.error("invalid 16×16 patch table")
    if atlas.width != 2048 or atlas.height % 64 or atlas.height // 64 * 32 < tile_count:
        parser.error("invalid tile atlas")

    tiles = []
    tile_width = args.size // 256
    for tile in range(tile_count):
        x, y = (tile % 32) * 64, (tile // 32) * 64
        image = atlas.crop((x, y, x + 64, y + 64))
        tiles.append(image.resize((tile_width, tile_width), Image.Resampling.BOX))

    patches = {}
    patch_width = 16 * tile_width
    overhead = Image.new("RGB", (columns * patch_width, rows * patch_width))
    for patch, index in enumerate(patch_ids):
        column, row = patch % 16 - left, patch // 16 - top
        if not (0 <= column < columns and 0 <= row < rows):
            continue
        if index not in patches:
            image = Image.new("RGB", (patch_width, patch_width))
            for slot, (reference,) in enumerate(struct.iter_unpack("<H", layout[index * 512:(index + 1) * 512])):
                tile = reference & 0x3ff
                if tile >= tile_count:
                    parser.error(f"patch {index} references missing tile {tile}")
                oriented = tiles[tile]
                if reference & 0x400:
                    oriented = ImageOps.mirror(oriented)
                if reference & 0x800:
                    oriented = ImageOps.flip(oriented)
                image.paste(oriented, (slot % 16 * tile_width, slot // 16 * tile_width))
            patches[index] = image
        overhead.paste(patches[index], (column * patch_width, row * patch_width))
    args.output.parent.mkdir(parents=True, exist_ok=True)
    overhead.save(args.output)
    print(f"{columns * rows * 256:,} placements, {tile_count:,} stored tiles, {overhead.width}×{overhead.height}")


if __name__ == "__main__":
    main()
