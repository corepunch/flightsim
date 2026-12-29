#!/usr/bin/env python3
"""Publish upper-building crops and matched native residency deltas."""
import argparse
from pathlib import Path

from PIL import Image, ImageDraw

SITES = {
    "civic": "Fortune Civic Offices",
    "powerhouse": "South Port Powerhouse",
    "dock": "Dock Head Signal Tower",
    "terrace": "Ocean Terrace Offices",
}
CELL_WIDTH = 560
CELL_HEIGHT = 263
LABEL_HEIGHT = 24


def receipts(path):
    result = {}
    for line in path.read_text().splitlines():
        if line.startswith("RESIDENT "):
            _, view, *fields = line.split()
            result[view] = {key: int(value) for key, value in (field.split("=") for field in fields)}
    assert len(result) == len(SITES) * 2, path
    return result


def compare(evidence, hour):
    base = receipts(evidence / f"baseline-{hour}.txt")
    revised = receipts(evidence / f"candidate-{hour}.txt")
    assert base.keys() == revised.keys()
    lines = ["Candidate minus baseline. Memory columns overlap. Metal primitive submissions count render encoder calls, including indirect draws."]
    for view, metrics in base.items():
        assert metrics.keys() == revised[view].keys()
        fields = [f"{key}={revised[view][key] - value:+d}" for key, value in metrics.items()]
        lines.append(f"{view} {' '.join(fields)}")
    (evidence / f"residency-delta-{hour}.txt").write_text("\n".join(lines) + "\n")


def sheet(work, evidence, hour):
    arms = ["baseline", "candidate"] if (work / f"candidate-{hour}").is_dir() else ["baseline"]
    for site, label in SITES.items():
        cell = CELL_HEIGHT + LABEL_HEIGHT
        canvas = Image.new("RGB", (len(arms) * CELL_WIDTH, cell * 2), "#18191f")
        draw = ImageDraw.Draw(canvas)
        for row, distance in enumerate(("street", "skyline")):
            for column, arm in enumerate(arms):
                src = work / f"{arm}-{hour}" / f"{site}-{distance}.png"
                with Image.open(src) as frame:
                    assert frame.size == (1280, 768), src
                    crop = frame.crop((0, 0, 1280, 600)).resize((CELL_WIDTH, CELL_HEIGHT), Image.Resampling.LANCZOS)
                    x, y = column * CELL_WIDTH, row * cell
                    canvas.paste(crop, (x, y + LABEL_HEIGHT))
                    draw.text((x + 8, y + 6), f"{label} / {distance} / {arm}", fill="white")
        canvas.save(evidence / f"{site}-{hour}.jpg", quality=90, optimize=True)
    if len(arms) == 2:
        compare(evidence, hour)


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("work", type=Path)
    parser.add_argument("evidence", type=Path)
    args = parser.parse_args()
    for hour in (12, 22):
        sheet(args.work, args.evidence, hour)
