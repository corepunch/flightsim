#!/usr/bin/env python3
"""Bake Falaise's upper sky from its landscape fog colour."""

import json
from math import pi
from pathlib import Path

from PIL import Image


def build_sky():
    game = Path(__file__).resolve().parents[1]
    environment = json.loads((game / "Levels/01-falaise.json").read_text())["environment"]
    horizon = tuple(255 * channel for channel in environment["fogColor"])
    zenith = (62, 121, 190)
    height = 128
    rows = bytearray()
    for row in range(height):
        elevation = (pi / 2) * (1 - (row + 0.5) / height)
        # Match the scene fog at the horizon, with a soft transition above it.
        t = min(1.0, max(0.0, elevation / 0.64))
        blend = t * t * (3 - 2 * t)
        rows.extend(round(low + (high - low) * blend) for low, high in zip(horizon, zenith))
    output = game / (environment["sky"] + ".jpg")
    output.parent.mkdir(parents=True, exist_ok=True)
    sky = Image.frombytes("RGB", (1, height), bytes(rows))
    sky.resize((4 * height, height), Image.Resampling.NEAREST).save(output, quality=95, subsampling=0, optimize=True)


if __name__ == "__main__":
    build_sky()
