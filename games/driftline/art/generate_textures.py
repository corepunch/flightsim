#!/usr/bin/env python3
"""Stage Speedy's Andromeda hangar maps for Driftline.

  python3 games/driftline/art/generate_textures.py [--out DIR] [--if-needed]

Reads unmodified sources from resources/ts_andromeda, using the same pack
layout, role names and flattened filenames as Signal Breach. Colour and
emission files are byte copies. Companion normal, roughness and metalness
maps are derived beside those copies for SceneKit PBR. The bundler passes
--out and --if-needed.
"""
from __future__ import annotations

import argparse
import hashlib
import json
import shutil
from pathlib import Path

import numpy as np
from PIL import Image

ROOT = Path(__file__).resolve().parent
GAME = ROOT.parent
REPO = GAME.parents[1]
PACK = REPO / "resources/ts_andromeda"
DEFAULT_OUT = GAME / "textures"

# Signal Breach: DepotTilePixels 256 at DepotTexelsPerMeter 64.
TEXELS_PER_METER = 64

# Hangar roles follow Signal Breach Cold Return bindings.
# Colour sources stay unmodified; companions are separate derived files.
BASE = {
    "industrial/foundry": "floors/u_floor_trimmed2",
    "industrial/oxide": "walls/u_pan1_55",
    "industrial/grate": "floors/u_floor_gr8_1b",
    "industrial/hazard": "trim/u_trm16_1",
    "industrial/ceramic": "walls/ubase6",
    "industrial/ochre": "walls/ubase_xpanorange",
    "industrial/zinc": "trim/ubase_trim7",
    "andromeda-floor/loading-lane": "floors/u_floor_des_mark",
    "andromeda-floor/lift": "floors/u_floor_pad1",
    "andromeda-floor/pressure": "floors/u_floor_pan1",
}
LIGHTS = {
    "lights/strip-cyan": ("u_lamplong1_blue", "u_lamplong1_blue_blend"),
    "lights/strip-amber": ("u_lamplong1_or", "u_lamplong1_or_blend"),
}
# Hangar material names used by HangarBay.mtl and DRenderer.
HANGAR = {
    "Deck": "industrial/foundry",
    "Bulkhead": "industrial/oxide",
    "Vent": "industrial/grate",
    "Hazard": "industrial/hazard",
    "Marking": "andromeda-floor/loading-lane",
    "Pad": "andromeda-floor/lift",
    "Light": "lights/strip-cyan",
    "LightAmber": "lights/strip-amber",
    "Ceramic": "industrial/ceramic",
    "Ochre": "industrial/ochre",
    "Trim": "industrial/zinc",
    "Pressure": "andromeda-floor/pressure",
}


def files() -> dict[str, str]:
    roles = {key: value + ".jpg" for key, value in BASE.items()}
    for role, (base, mask) in LIGHTS.items():
        roles[role] = "lights/" + base + ".jpg"
        roles[role + "-emit"] = "lights/" + mask + ".jpg"
    return roles


def source_path(relative: str) -> Path:
    return PACK / "textures" / ("andromeda_" + relative)


def staged_name(relative: str) -> str:
    return relative.replace("/", "_")


def generator_stamp() -> str:
    digest = hashlib.sha256()
    digest.update(Path(__file__).read_bytes())
    for relative in sorted(set(files().values())):
        digest.update(relative.encode())
        digest.update(source_path(relative).read_bytes())
    return digest.hexdigest()


def expected_outputs() -> list[str]:
    names = ["materials.json"]
    for relative in set(files().values()):
        staged = staged_name(relative)
        names.append(staged)
        if relative.endswith("_blend.jpg"):
            continue
        stem = Path(staged).stem
        names.extend((f"{stem}_normal.png", f"{stem}_rough.png", f"{stem}_metal.png"))
    return names


def needed(out: Path) -> bool:
    stamp = out / ".generator-sha256"
    if not stamp.is_file() or stamp.read_text().strip() != generator_stamp():
        return True
    return any(not (out / name).is_file() for name in expected_outputs())


def luminance(rgb: np.ndarray) -> np.ndarray:
    return 0.2126 * rgb[..., 0] + 0.7152 * rgb[..., 1] + 0.0722 * rgb[..., 2]


def sobel(height: np.ndarray, wrap_x: bool, wrap_y: bool) -> tuple[np.ndarray, np.ndarray]:
    mode_x = "wrap" if wrap_x else "edge"
    mode_y = "wrap" if wrap_y else "edge"
    padded = np.pad(height, ((1, 1), (0, 0)), mode=mode_y)
    padded = np.pad(padded, ((0, 0), (1, 1)), mode=mode_x)
    dx = (
        padded[:-2, 2:] + 2 * padded[1:-1, 2:] + padded[2:, 2:]
        - padded[:-2, :-2] - 2 * padded[1:-1, :-2] - padded[2:, :-2]
    )
    dy = (
        padded[2:, :-2] + 2 * padded[2:, 1:-1] + padded[2:, 2:]
        - padded[:-2, :-2] - 2 * padded[:-2, 1:-1] - padded[:-2, 2:]
    )
    return dx, dy


def height_to_normal(height: np.ndarray, wrap_x: bool, wrap_y: bool, strength: float) -> np.ndarray:
    dx, dy = sobel(height, wrap_x, wrap_y)
    nx = -dx * strength
    ny = -dy * strength
    nz = np.ones_like(height)
    length = np.sqrt(nx * nx + ny * ny + nz * nz)
    normal = np.stack((nx / length, ny / length, nz / length), axis=-1)
    return np.clip(normal * 0.5 + 0.5, 0, 1)


def companions(color: np.ndarray, kind: str) -> tuple[np.ndarray, np.ndarray, np.ndarray]:
    rgb = color.astype(np.float32) / 255.0
    luma = luminance(rgb)
    wrap_x = kind != "lamp"
    wrap_y = kind not in {"lamp", "trim"}
    strength = 6.5 if kind == "trim" else 4.8 if kind == "lamp" else 5.4
    normal = height_to_normal(luma, wrap_x, wrap_y, strength)
    mx = rgb.max(axis=-1)
    mn = rgb.min(axis=-1)
    sat = np.where(mx > 1e-5, (mx - mn) / np.maximum(mx, 1e-5), 0)
    if kind == "lamp":
        rough = np.clip(0.55 - 0.35 * luma, 0.12, 0.7)
        metal = np.clip(0.35 + 0.25 * (1 - sat), 0.2, 0.7)
    elif kind == "trim":
        rough = np.clip(0.42 + 0.28 * (1 - luma) + 0.12 * sat, 0.28, 0.82)
        metal = np.clip(0.62 - 0.35 * sat, 0.25, 0.78)
    else:
        rough = np.clip(0.38 + 0.34 * (1 - luma) + 0.1 * sat, 0.22, 0.86)
        metal = np.clip(0.58 - 0.4 * sat + 0.08 * luma, 0.18, 0.82)
    return normal, rough, metal


def write_png_rgb(path: Path, rgb: np.ndarray) -> None:
    Image.fromarray(np.clip(rgb * 255, 0, 255).astype(np.uint8), "RGB").save(path)


def write_png_l(path: Path, grey: np.ndarray) -> None:
    Image.fromarray(np.clip(grey * 255, 0, 255).astype(np.uint8), "L").save(path)


def kind_for(relative: str) -> str:
    if relative.startswith("lights/"):
        return "lamp"
    if relative.startswith("trim/"):
        return "trim"
    return "tile"


def stage(out: Path) -> dict[str, str]:
    roles = files()
    inputs = {relative: source_path(relative) for relative in set(roles.values())}
    for src in inputs.values():
        if not src.is_file():
            raise FileNotFoundError(f"Missing material: {src}")
    out.mkdir(parents=True, exist_ok=True)
    mapping = {role: staged_name(relative) for role, relative in roles.items()}
    mapping["hangar"] = HANGAR
    mapping["texelsPerMeter"] = TEXELS_PER_METER
    keep = {".generator-sha256", "materials.json"}
    for relative, src in inputs.items():
        with Image.open(src) as tile:
            tile.verify()
        dst = out / staged_name(relative)
        shutil.copyfile(src, dst)
        keep.add(dst.name)
        if relative.endswith("_blend.jpg"):
            continue
        with Image.open(src) as tile:
            color = np.asarray(tile.convert("RGB"))
        normal, rough, metal = companions(color, kind_for(relative))
        stem = dst.stem
        write_png_rgb(out / f"{stem}_normal.png", normal)
        write_png_l(out / f"{stem}_rough.png", rough)
        write_png_l(out / f"{stem}_metal.png", metal)
        keep.update((f"{stem}_normal.png", f"{stem}_rough.png", f"{stem}_metal.png"))
    (out / "materials.json").write_text(json.dumps(mapping, indent=2, sort_keys=True) + "\n")
    for path in out.iterdir():
        if path.name not in keep and path.suffix.lower() in {".jpg", ".png", ".json"}:
            path.unlink()
    (out / ".generator-sha256").write_text(generator_stamp() + "\n")
    return mapping


def main() -> None:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--out", type=Path, default=DEFAULT_OUT)
    parser.add_argument("--if-needed", action="store_true")
    args = parser.parse_args()
    if args.if_needed and args.out.is_dir() and not needed(args.out):
        return
    mapping = stage(args.out)
    print(f"Staged {len(files())} Andromeda bindings into {args.out} ({len(mapping)} manifest keys)")


if __name__ == "__main__":
    main()
