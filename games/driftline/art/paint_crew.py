#!/usr/bin/env python3
"""Repaint Harbor District wardrobe atlases as Driftline flight suits and crew kit.

Reads the committed Harbor USDZ files, recolours clothing panels, and writes
aligned USDZ packages Driftline can load with the same 38-joint rig.
"""
from __future__ import annotations

import io
import struct
import zipfile
from pathlib import Path

import numpy as np
from PIL import Image

ROOT = Path(__file__).resolve().parents[3]
HARBOR = ROOT / "games/harbor-district/data/people"
OUT = Path(__file__).resolve().parent.parent / "data/people"

LOOKS = {
    "player": {"suit": (42, 86, 132), "trim": (236, 150, 46), "pants": (34, 68, 108), "boots": (28, 30, 34), "jumpsuit": True},
    "street": {"suit": (78, 92, 58), "trim": (214, 172, 48), "pants": (52, 58, 46), "boots": (36, 34, 30), "jumpsuit": True},
    "woman": {"suit": (36, 118, 124), "trim": (226, 228, 220), "pants": (28, 86, 92), "boots": (32, 34, 38), "jumpsuit": True},
    "hoodie": {"suit": (72, 78, 90), "trim": (196, 86, 62), "pants": (48, 52, 60), "boots": (30, 30, 34), "jumpsuit": False},
    "local": {"suit": (118, 104, 62), "trim": (52, 118, 92), "pants": (78, 70, 48), "boots": (42, 38, 30), "jumpsuit": True},
}

CLIPS = ("idle", "walk", "run", "run-civi")


def luminance(rgb: np.ndarray) -> np.ndarray:
    return rgb[..., 0] * 0.299 + rgb[..., 1] * 0.587 + rgb[..., 2] * 0.114


def recolor_panel(panel: np.ndarray, target: tuple[int, int, int], keep_dark: float = 14) -> np.ndarray:
    lum = luminance(panel)
    mask = lum > keep_dark
    # Flatten loud civilian patterns so the wardrobe reads as dyed flight cloth.
    shade = np.clip(0.78 + (lum - 96.0) / 320.0, 0.62, 1.16)[..., None]
    painted = np.array(target, np.float32) * shade
    out = panel.copy()
    out[mask] = painted[mask]
    return out


def paint_atlas(image: Image.Image, look: dict) -> Image.Image:
    rgb = np.asarray(image.convert("RGB"), np.float32)
    h, w = rgb.shape[:2]
    top = int(h * 0.36)
    mid = int(h * 0.68)
    pants = look["suit"] if look.get("jumpsuit") else look["pants"]
    rgb[:top] = recolor_panel(rgb[:top], look["suit"])
    chest = rgb[int(h * 0.05) : int(h * 0.15)]
    rgb[int(h * 0.05) : int(h * 0.15)] = recolor_panel(chest, look["trim"], keep_dark=20)
    rgb[top:mid] = recolor_panel(rgb[top:mid], pants)
    shoes = rgb[mid:, int(w * 0.66) :]
    rgb[mid:, int(w * 0.66) :] = recolor_panel(shoes, look["boots"], keep_dark=12)
    # Flight-suit zipper and a darker belt line keep the panels readable at hangar distance.
    zip_x = w // 2
    rgb[int(h * 0.02) : top, zip_x - 1 : zip_x + 2] *= 0.45
    rgb[top - 3 : top + 2] *= 0.55
    return Image.fromarray(np.clip(rgb, 0, 255).astype(np.uint8), "RGB")


def extra_padding(offset: int, name: str) -> bytes:
    header = 30 + len(name.encode("utf-8"))
    pad = (64 - ((offset + header) % 64)) % 64
    if pad == 0:
        return b""
    if pad < 4:
        pad += 64
    return struct.pack("<HH", 0x1986, pad - 4) + b"\x00" * (pad - 4)


def write_usdz(path: Path, members: list[tuple[str, bytes]]) -> None:
    path.parent.mkdir(parents=True, exist_ok=True)
    with path.open("wb") as raw:
        with zipfile.ZipFile(raw, "w") as archive:
            for name, data in members:
                info = zipfile.ZipInfo(filename=name)
                info.compress_type = zipfile.ZIP_STORED
                info.extra = extra_padding(raw.tell(), name)
                archive.writestr(info, data)


def copy_clip(name: str) -> None:
    source = HARBOR / f"{name}.usdz"
    (OUT / f"{name}.usdz").write_bytes(source.read_bytes())


def paint_look(name: str, look: dict) -> None:
    with zipfile.ZipFile(HARBOR / f"{name}.usdz") as archive:
        actor = archive.read("Actor.usdc")
        atlas = Image.open(io.BytesIO(archive.read("Body.jpg")))
    painted = paint_atlas(atlas, look)
    buffer = io.BytesIO()
    painted.save(buffer, format="JPEG", quality=90, optimize=True)
    write_usdz(OUT / f"{name}.usdz", [("Actor.usdc", actor), ("Body.jpg", buffer.getvalue())])


def main() -> None:
    OUT.mkdir(parents=True, exist_ok=True)
    (OUT / "motions.json").write_text((HARBOR / "motions.json").read_text())
    for clip in CLIPS:
        copy_clip(clip)
    for name, look in LOOKS.items():
        paint_look(name, look)
        print(f"Painted {name}")


if __name__ == "__main__":
    main()
