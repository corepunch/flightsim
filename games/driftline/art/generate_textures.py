#!/usr/bin/env python3
"""Generate seamless industrial hangar textures for Driftline.

  python3 games/driftline/art/generate_textures.py [--out DIR] [--if-needed]

Writes JPEG colour maps and PNG masks. The bundler passes --out and --if-needed.
"""
from __future__ import annotations

import argparse
import hashlib
import os
from pathlib import Path

import numpy as np
from PIL import Image

ROOT = Path(__file__).resolve().parent
DEFAULT_OUT = ROOT.parent / "textures"
SIZE = 256


def sha256_file(path: Path) -> str:
    return hashlib.sha256(path.read_bytes()).hexdigest()


def generator_stamp() -> str:
    digest = hashlib.sha256()
    digest.update(Path(__file__).read_bytes())
    return digest.hexdigest()


def fade(t: np.ndarray) -> np.ndarray:
    return t * t * t * (t * (t * 6 - 15) + 10)


def value_noise(rng: np.random.Generator, size: int, cells: int) -> np.ndarray:
    grid = rng.random((cells + 1, cells + 1))
    grid[-1, :] = grid[0, :]
    grid[:, -1] = grid[:, 0]
    ys = np.linspace(0, cells, size, endpoint=False)
    xs = np.linspace(0, cells, size, endpoint=False)
    y0 = np.floor(ys).astype(int)
    x0 = np.floor(xs).astype(int)
    fy = fade(ys - y0)[:, None]
    fx = fade(xs - x0)[None, :]
    n00 = grid[y0[:, None], x0[None, :]]
    n10 = grid[y0[:, None] + 1, x0[None, :]]
    n01 = grid[y0[:, None], x0[None, :] + 1]
    n11 = grid[y0[:, None] + 1, x0[None, :] + 1]
    return (n00 * (1 - fy) + n10 * fy) * (1 - fx) + (n01 * (1 - fy) + n11 * fy) * fx


def fbm(rng: np.random.Generator, size: int, octaves: int = 5) -> np.ndarray:
    total = np.zeros((size, size), np.float32)
    amp = 1.0
    cells = 4
    weight = 0.0
    for _ in range(octaves):
        total += amp * value_noise(rng, size, cells).astype(np.float32)
        weight += amp
        amp *= 0.5
        cells *= 2
    return total / weight


def save_jpeg(path: Path, rgb: np.ndarray) -> None:
    Image.fromarray(np.clip(rgb, 0, 255).astype(np.uint8), "RGB").save(path, quality=90, optimize=True)


def save_png(path: Path, gray: np.ndarray) -> None:
    Image.fromarray(np.clip(gray, 0, 255).astype(np.uint8), "L").save(path, optimize=True)


def rivets(size: int, step: int, radius: int) -> np.ndarray:
    yy, xx = np.mgrid[0:size, 0:size]
    mask = np.zeros((size, size), np.float32)
    for y in range(step // 2, size, step):
        for x in range(step // 2, size, step):
            d = np.sqrt((yy - y) ** 2 + (xx - x) ** 2)
            mask = np.maximum(mask, np.clip(1.0 - d / radius, 0, 1))
    return mask


def bulkhead(rng: np.random.Generator) -> tuple[np.ndarray, np.ndarray, np.ndarray]:
    n = fbm(rng, SIZE, 6)
    panel = ((np.arange(SIZE)[:, None] // 64) + (np.arange(SIZE)[None, :] // 64)) % 2
    seam_x = (np.arange(SIZE)[None, :] % 64) < 2
    seam_y = (np.arange(SIZE)[:, None] % 64) < 2
    rivet = rivets(SIZE, 32, 3)
    base = np.array([108, 116, 124], np.float32)
    dark = np.array([28, 32, 38], np.float32)
    color = base * (0.72 + 0.42 * n[..., None])
    color = np.where(panel[..., None] == 1, color * 0.84, color)
    color = np.where((seam_x | seam_y)[..., None], dark, color)
    color = color + rivet[..., None] * np.array([38, 40, 42], np.float32)
    rough = 140 + 50 * n + 40 * (seam_x | seam_y) - 30 * rivet
    metal = 180 + 40 * n - 50 * (seam_x | seam_y)
    return color, rough, metal


def deck(rng: np.random.Generator) -> tuple[np.ndarray, np.ndarray, np.ndarray]:
    n = fbm(rng, SIZE, 5)
    brushed = 0.5 + 0.5 * np.sin(np.arange(SIZE)[None, :] * 0.55 + n * 4)
    plate = ((np.arange(SIZE)[:, None] // 32) + (np.arange(SIZE)[None, :] // 32)) % 2
    seam = ((np.arange(SIZE)[None, :] % 32) < 1) | ((np.arange(SIZE)[:, None] % 32) < 1)
    rivet = rivets(SIZE, 32, 2)
    color = np.array([86, 90, 96], np.float32) * (0.68 + 0.46 * brushed[..., None])
    color *= 0.86 + 0.2 * n[..., None]
    color = np.where(plate[..., None] == 1, color * 0.88, color)
    color = np.where(seam[..., None], np.array([22, 24, 26], np.float32), color)
    color += rivet[..., None] * 28
    rough = 90 + 40 * (1 - brushed) + 30 * seam
    metal = 200 - 20 * seam
    return color, rough, metal


def hazard(rng: np.random.Generator) -> tuple[np.ndarray, np.ndarray, np.ndarray]:
    n = fbm(rng, SIZE, 4)
    yy, xx = np.mgrid[0:SIZE, 0:SIZE]
    stripe = ((xx + yy) // 24) % 2
    yellow = np.array([236, 186, 32], np.float32)
    black = np.array([12, 12, 14], np.float32)
    color = np.where(stripe[..., None] == 0, yellow, black)
    color *= 0.88 + 0.18 * n[..., None]
    wear = (n > 0.72).astype(np.float32)
    color = color * (1 - 0.25 * wear[..., None]) + np.array([70, 70, 68], np.float32) * 0.25 * wear[..., None]
    rough = 110 + 40 * n
    metal = np.where(stripe == 0, 40, 20).astype(np.float32)
    return color, rough, metal


def vent(rng: np.random.Generator) -> tuple[np.ndarray, np.ndarray, np.ndarray]:
    n = fbm(rng, SIZE, 4)
    slots = ((np.arange(SIZE)[:, None] % 16) < 6)
    color = np.array([54, 58, 62], np.float32) * (0.85 + 0.25 * n[..., None])
    color = np.where(slots[..., None], np.array([18, 20, 22], np.float32), color)
    frame = ((np.arange(SIZE)[None, :] % 64) < 3) | ((np.arange(SIZE)[:, None] % 64) < 3)
    color = np.where(frame[..., None], np.array([88, 92, 96], np.float32), color)
    rough = np.where(slots, 180, 120).astype(np.float32)
    metal = np.where(slots, 80, 190).astype(np.float32)
    return color, rough, metal


def lights(rng: np.random.Generator) -> tuple[np.ndarray, np.ndarray]:
    n = fbm(rng, SIZE, 3)
    yy = np.arange(SIZE)[:, None]
    band = ((yy % 64) > 22) & ((yy % 64) < 42)
    glow = np.clip(1.0 - np.abs((yy % 64) - 32) / 12.0, 0, 1)
    color = np.array([28, 32, 36], np.float32) * (0.9 + 0.2 * n[..., None])
    emit = np.zeros((SIZE, SIZE, 3), np.float32)
    tint = np.array([90, 210, 255], np.float32)
    color = np.where(band[..., None], color * 0.4 + tint * 0.35, color)
    emit = np.where(band[..., None], tint * glow[..., None], emit)
    return color, emit


def markings(rng: np.random.Generator) -> tuple[np.ndarray, np.ndarray, np.ndarray]:
    n = fbm(rng, SIZE, 4)
    color = np.array([64, 70, 74], np.float32) * (0.85 + 0.25 * n[..., None])
    yy, xx = np.mgrid[0:SIZE, 0:SIZE]
    border = (xx < 10) | (xx > SIZE - 11) | (yy < 10) | (yy > SIZE - 11)
    chevron = np.abs((xx - SIZE // 2) + (yy - SIZE // 2) * 0.4) < 8
    color = np.where(border[..., None], np.array([210, 170, 36], np.float32), color)
    color = np.where(chevron[..., None], np.array([230, 230, 220], np.float32), color)
    rough = 130 + 30 * n
    metal = 90 + 20 * n
    return color, rough, metal


SETS = {
    "bulkhead": bulkhead,
    "deck": deck,
    "hazard": hazard,
    "vent": vent,
    "marking": markings,
}


def write_set(out: Path, name: str, rng: np.random.Generator) -> None:
    color, rough, metal = SETS[name](rng)
    save_jpeg(out / f"{name}_color.jpg", color)
    save_png(out / f"{name}_rough.png", rough)
    save_png(out / f"{name}_metal.png", metal)


def write_lights(out: Path, rng: np.random.Generator) -> None:
    color, emit = lights(rng)
    save_jpeg(out / "lights_color.jpg", color)
    save_jpeg(out / "lights_emit.jpg", emit)


def needed(out: Path) -> bool:
    stamp = out / ".generator-sha256"
    if not stamp.is_file() or stamp.read_text().strip() != generator_stamp():
        return True
    expected = [
        "bulkhead_color.jpg", "deck_color.jpg", "hazard_color.jpg", "vent_color.jpg",
        "marking_color.jpg", "lights_color.jpg", "lights_emit.jpg",
    ]
    return any(not (out / name).is_file() for name in expected)


def main() -> None:
    parser = argparse.ArgumentParser()
    parser.add_argument("--out", type=Path, default=DEFAULT_OUT)
    parser.add_argument("--if-needed", action="store_true")
    args = parser.parse_args()
    out = args.out
    out.mkdir(parents=True, exist_ok=True)
    if args.if_needed and not needed(out):
        return
    rng = np.random.default_rng(0xD51F71E)
    for name in SETS:
        write_set(out, name, rng)
    write_lights(out, rng)
    (out / ".generator-sha256").write_text(generator_stamp() + "\n")
    print(f"Wrote Driftline hangar textures to {out}")


if __name__ == "__main__":
    main()
