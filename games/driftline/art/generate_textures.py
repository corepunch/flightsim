#!/usr/bin/env python3
"""Generate seamless industrial hangar PBR textures for Driftline.

  python3 games/driftline/art/generate_textures.py [--out DIR] [--if-needed]

Writes 512 px JPEG colour maps, PNG normal/rough/metal maps, and light
emissive maps. The bundler passes --out and --if-needed. All patterns are
original procedural work inspired by grimy industrial sci-fi plating.
"""
from __future__ import annotations

import argparse
import hashlib
from pathlib import Path

import numpy as np
from PIL import Image

ROOT = Path(__file__).resolve().parent
DEFAULT_OUT = ROOT.parent / "textures"
SIZE = 512


def generator_stamp() -> str:
    return hashlib.sha256(Path(__file__).read_bytes()).hexdigest()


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


def fbm(rng: np.random.Generator, size: int, octaves: int = 6) -> np.ndarray:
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


def save_png_rgb(path: Path, rgb: np.ndarray) -> None:
    Image.fromarray(np.clip(rgb, 0, 255).astype(np.uint8), "RGB").save(path, optimize=True)


def save_png(path: Path, gray: np.ndarray) -> None:
    Image.fromarray(np.clip(gray, 0, 255).astype(np.uint8), "L").save(path, optimize=True)


def height_to_normal(height: np.ndarray, strength: float = 6.0) -> np.ndarray:
    dx = (np.roll(height, -1, axis=1) - np.roll(height, 1, axis=1)) * strength
    dy = (np.roll(height, -1, axis=0) - np.roll(height, 1, axis=0)) * strength
    nx, ny, nz = -dx, dy, np.ones_like(height)
    length = np.sqrt(nx * nx + ny * ny + nz * nz)
    rgb = np.stack([(nx / length + 1) * 127.5, (ny / length + 1) * 127.5, (nz / length + 1) * 127.5], axis=-1)
    return rgb


def shade_height(color: np.ndarray, height: np.ndarray) -> np.ndarray:
    lit = 0.72 + 0.55 * height[..., None]
    ao = 0.55 + 0.45 * height[..., None]
    return color * lit * ao


def grime(rng: np.random.Generator) -> tuple[np.ndarray, np.ndarray, np.ndarray]:
    n = fbm(rng, SIZE, 6)
    fine = fbm(rng, SIZE, 4)
    oil = np.clip((fbm(rng, SIZE, 5) - 0.58) * 3.2, 0, 1)
    return n, fine, oil


def panel_grid(size: int, cell: int) -> tuple[np.ndarray, np.ndarray, np.ndarray, np.ndarray]:
    yy, xx = np.mgrid[0:size, 0:size]
    lx = xx % cell
    ly = yy % cell
    seam = (lx < 5) | (ly < 5) | (lx > cell - 6) | (ly > cell - 6)
    bevel = np.minimum(np.minimum(lx, cell - 1 - lx), np.minimum(ly, cell - 1 - ly)).astype(np.float32)
    bevel = np.clip(bevel / 10.0, 0, 1)
    cut = ((lx < 18) | (lx > cell - 19)) & ((ly < 18) | (ly > cell - 19))
    return seam, bevel, cut, (lx, ly)


def rivet_field(size: int, cell: int, inset: int, radius: float) -> tuple[np.ndarray, np.ndarray]:
    yy, xx = np.mgrid[0:size, 0:size]
    mask = np.zeros((size, size), np.float32)
    height = np.zeros((size, size), np.float32)
    for y in range(inset, size, cell):
        for x in range(inset, size, cell):
            d = np.sqrt((yy - y) ** 2 + (xx - x) ** 2)
            dome = np.clip(1.0 - d / radius, 0, 1)
            ring = np.clip(1.0 - np.abs(d - radius * 0.72) / (radius * 0.28), 0, 1)
            mask = np.maximum(mask, dome)
            height = np.maximum(height, dome * 0.85 - ring * 0.25)
    return mask, height


def bulkhead(rng: np.random.Generator) -> tuple[np.ndarray, np.ndarray, np.ndarray, np.ndarray]:
    n, fine, oil = grime(rng)
    seam, bevel, cut, _ = panel_grid(SIZE, 128)
    rivet, rivet_h = rivet_field(SIZE, 128, 18, 8.5)
    height = 0.38 + 0.46 * bevel + rivet_h * 0.72 - seam.astype(np.float32) * 0.46 - cut.astype(np.float32) * 0.28
    height += (n - 0.5) * 0.05
    base = np.array([86, 74, 70], np.float32)
    plum = np.array([58, 48, 56], np.float32)
    iron = np.array([108, 84, 66], np.float32)
    color = base * (0.74 + 0.38 * n[..., None])
    color = np.where((n > 0.55)[..., None], color * 0.5 + plum * 0.5, color)
    color = np.where((fine > 0.62)[..., None], color * 0.62 + iron * 0.38, color)
    color = shade_height(color, height)
    color = np.where(seam[..., None], color * 0.28, color)
    color = np.where(cut[..., None], color * 0.52, color)
    wear = np.clip((bevel > 0.78).astype(np.float32) * (0.35 + 0.65 * fine), 0, 1)
    color = color * (1 - 0.38 * wear[..., None]) + np.array([142, 128, 110], np.float32) * 0.38 * wear[..., None]
    color = color * (1 - 0.38 * oil[..., None]) + np.array([26, 22, 20], np.float32) * 0.38 * oil[..., None]
    color = np.where(rivet[..., None] > 0.2, color * 0.55 + np.array([132, 118, 102], np.float32) * rivet[..., None] * 0.55, color)
    color = np.where((rivet > 0.05)[..., None] & (rivet < 0.28)[..., None], color * 0.45, color)
    rough = 118 + 50 * n + 40 * seam + 30 * oil - 35 * rivet
    metal = 168 + 30 * n - 40 * seam - 50 * oil
    return color, height, rough, metal


def deck(rng: np.random.Generator) -> tuple[np.ndarray, np.ndarray, np.ndarray, np.ndarray]:
    n, fine, oil = grime(rng)
    yy, xx = np.mgrid[0:SIZE, 0:SIZE]
    cell = 32
    lx = xx % cell
    ly = yy % cell
    hole = ((lx - 16) ** 2 + (ly - 16) ** 2) < 9.2 ** 2
    waffle = (lx < 5) | (ly < 5)
    stamp = ((xx // 128) + (yy // 128)) % 2 == 0
    cx = (xx % 128) - 64
    cy = (yy % 128) - 64
    radius = np.sqrt(cx * cx + cy * cy)
    ring = stamp & (np.abs(radius - 38) < 4.0)
    ring2 = stamp & (np.abs(radius - 22) < 3.0)
    height = 0.56 - hole.astype(np.float32) * 0.58 - waffle.astype(np.float32) * 0.28
    height += ring.astype(np.float32) * 0.16 + ring2.astype(np.float32) * 0.12
    height += (n - 0.5) * 0.05
    base = np.array([76, 68, 62], np.float32)
    color = base * (0.72 + 0.4 * n[..., None])
    color = shade_height(color, height)
    color = np.where(hole[..., None], np.array([12, 10, 10], np.float32), color)
    color = np.where(waffle[..., None], color * 0.42, color)
    color = np.where(ring[..., None] | ring2[..., None], color * 0.7 + np.array([124, 106, 84], np.float32) * 0.3, color)
    traffic = np.clip((fine - 0.45) * 1.6, 0, 1) * (~hole).astype(np.float32)
    color = color * (1 - 0.22 * traffic[..., None]) + np.array([112, 104, 92], np.float32) * 0.22 * traffic[..., None]
    color = color * (1 - 0.4 * oil[..., None]) + np.array([24, 20, 18], np.float32) * 0.4 * oil[..., None]
    rough = 130 + 40 * n + 50 * hole + 25 * oil
    metal = 175 - 70 * hole - 30 * oil
    return color, height, rough, metal


def hazard(rng: np.random.Generator) -> tuple[np.ndarray, np.ndarray, np.ndarray, np.ndarray]:
    n, fine, oil = grime(rng)
    yy, xx = np.mgrid[0:SIZE, 0:SIZE]
    stripe = ((xx + yy) // 36) % 2
    paint = np.where(stripe[..., None] == 0, np.array([214, 156, 28], np.float32), np.array([22, 20, 18], np.float32))
    chip = (fine > 0.68) | ((n > 0.74) & (fine > 0.55))
    metal = np.array([92, 82, 72], np.float32) * (0.8 + 0.3 * n[..., None])
    color = np.where(chip[..., None], metal, paint * (0.86 + 0.2 * n[..., None]))
    color = color * (1 - 0.28 * oil[..., None])
    height = 0.5 + 0.08 * n - 0.12 * chip.astype(np.float32)
    rough = np.where(chip, 90 + 30 * n, 150 + 40 * n)
    metalness = np.where(chip, 170, 35).astype(np.float32)
    return color, height, rough, metalness


def vent(rng: np.random.Generator) -> tuple[np.ndarray, np.ndarray, np.ndarray, np.ndarray]:
    n, fine, oil = grime(rng)
    yy = np.arange(SIZE)[:, None]
    xx = np.arange(SIZE)[None, :]
    slot = (yy % 28) < 12
    frame = ((xx % 128) < 8) | ((yy % 128) < 8)
    cavity = slot & ~frame
    height = 0.62 - cavity.astype(np.float32) * 0.58 + frame.astype(np.float32) * 0.12
    height += (n - 0.5) * 0.04
    color = np.array([74, 66, 62], np.float32) * (0.78 + 0.3 * n[..., None])
    color = shade_height(color, height)
    color = np.where(cavity[..., None], np.array([12, 10, 10], np.float32), color)
    color = np.where(frame[..., None], color * 0.7 + np.array([108, 96, 84], np.float32) * 0.3, color)
    color = color * (1 - 0.3 * oil[..., None])
    rough = np.where(cavity, 190, 120 + 30 * fine)
    metal = np.where(cavity, 70, 175)
    return color, height, rough, metal


def markings(rng: np.random.Generator) -> tuple[np.ndarray, np.ndarray, np.ndarray, np.ndarray]:
    n, fine, oil = grime(rng)
    yy, xx = np.mgrid[0:SIZE, 0:SIZE]
    border = (xx < 18) | (xx > SIZE - 19) | (yy < 18) | (yy > SIZE - 19)
    chevron = np.abs((xx - SIZE // 2) + (yy - SIZE // 2) * 0.35) < 14
    paint = border | chevron
    chip = paint & ((fine > 0.64) | (n > 0.78))
    base = np.array([58, 54, 52], np.float32) * (0.8 + 0.3 * n[..., None])
    color = base.copy()
    color = np.where(border[..., None], np.array([206, 154, 32], np.float32), color)
    color = np.where(chevron[..., None], np.array([214, 208, 190], np.float32), color)
    color = np.where(chip[..., None], np.array([96, 86, 74], np.float32) * (0.8 + 0.3 * n[..., None]), color)
    color = color * (1 - 0.25 * oil[..., None])
    height = 0.48 + 0.06 * n + paint.astype(np.float32) * 0.08 - chip.astype(np.float32) * 0.1
    rough = np.where(chip, 95, np.where(paint, 145, 125 + 30 * n))
    metal = np.where(chip, 165, np.where(paint, 40, 150))
    return color, height, rough, metal


def lights(rng: np.random.Generator) -> tuple[np.ndarray, np.ndarray, np.ndarray, np.ndarray, np.ndarray]:
    n, fine, oil = grime(rng)
    yy = np.arange(SIZE)[:, None]
    xx = np.arange(SIZE)[None, :]
    band = (yy % 128)
    cyan = (band > 28) & (band < 52)
    amber = (band > 76) & (band < 100)
    cage = ((xx % 32) < 3) | (np.abs(band - 40) < 2) | (np.abs(band - 88) < 2)
    glow_c = np.clip(1.0 - np.abs(band - 40) / 14.0, 0, 1)
    glow_a = np.clip(1.0 - np.abs(band - 88) / 14.0, 0, 1)
    height = 0.55 - (cyan | amber).astype(np.float32) * 0.28 + cage.astype(np.float32) * 0.16
    color = np.array([42, 38, 36], np.float32) * (0.85 + 0.25 * n[..., None])
    color = shade_height(color, height)
    color = np.where(cage[..., None], color * 0.65 + np.array([110, 100, 88], np.float32) * 0.35, color)
    emit = np.zeros((SIZE, SIZE, 3), np.float32)
    emit = np.where(cyan[..., None], np.array([70, 210, 255], np.float32) * glow_c[..., None], emit)
    emit = np.where(amber[..., None], np.array([255, 168, 64], np.float32) * glow_a[..., None], emit)
    emit = np.where(cage[..., None], emit * 0.15, emit)
    color = np.where(cyan[..., None], color * 0.35 + np.array([40, 90, 110], np.float32), color)
    color = np.where(amber[..., None], color * 0.35 + np.array([120, 70, 28], np.float32), color)
    rough = np.where(cyan | amber, 70, 130 + 25 * fine)
    metal = np.where(cage, 190, 120)
    return color, height, rough, metal, emit


SETS = {
    "bulkhead": bulkhead,
    "deck": deck,
    "hazard": hazard,
    "vent": vent,
    "marking": markings,
}


def write_set(out: Path, name: str, rng: np.random.Generator) -> None:
    color, height, rough, metal = SETS[name](rng)
    save_jpeg(out / f"{name}_color.jpg", color)
    save_png_rgb(out / f"{name}_normal.png", height_to_normal(height))
    save_png(out / f"{name}_rough.png", rough)
    save_png(out / f"{name}_metal.png", metal)


def write_lights(out: Path, rng: np.random.Generator) -> None:
    color, height, rough, metal, emit = lights(rng)
    save_jpeg(out / "lights_color.jpg", color)
    save_png_rgb(out / "lights_normal.png", height_to_normal(height, 5.0))
    save_png(out / "lights_rough.png", rough)
    save_png(out / "lights_metal.png", metal)
    save_jpeg(out / "lights_emit.jpg", emit)


def needed(out: Path) -> bool:
    stamp = out / ".generator-sha256"
    if not stamp.is_file() or stamp.read_text().strip() != generator_stamp():
        return True
    expected = [
        "bulkhead_color.jpg", "bulkhead_normal.png", "deck_color.jpg", "deck_normal.png",
        "hazard_color.jpg", "hazard_normal.png", "vent_color.jpg", "vent_normal.png",
        "marking_color.jpg", "marking_normal.png", "lights_color.jpg", "lights_normal.png",
        "lights_emit.jpg",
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
