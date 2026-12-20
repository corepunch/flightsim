"""Prepare the upper hemisphere independently of the city survey."""
import argparse
import fcntl
from pathlib import Path
import tempfile

import subprocess

from PIL import Image
from prepare_cities import BUILD, digest

NAME = "kloofendal_48d_partly_cloudy_puresky.jpg"
SOURCE = {
    "url": "https://dl.polyhaven.org/file/ph-assets/HDRIs/extra/Tonemapped%20JPG/" + NAME,
    "sha256": "2bdd7abe32f1d2f7a626e0a6e45bb808313f29bd41d758eacbdba91560e93f04",
}


def prepare(output, cache=BUILD / "TerrainCache"):
    cache.mkdir(parents=True, exist_ok=True)
    stamp = cache / "harbor-sky.sha256"
    with (cache / "harbor-sky.lock").open("a") as lock:
        fcntl.flock(lock, fcntl.LOCK_EX)
        recipe = digest(Path(__file__))
        if output.is_file() and stamp.is_file() and stamp.read_text() == recipe + digest(output):
            return
        original = cache / NAME
        if not original.is_file() or digest(original) != SOURCE["sha256"]:
            with tempfile.TemporaryDirectory(dir=cache) as folder:
                staged = Path(folder) / NAME
                subprocess.run(["curl", "-fsSL", "--retry", "2", "--max-time", "600",
                                "--output", staged, SOURCE["url"]], check=True)
                if digest(staged) != SOURCE["sha256"]:
                    raise ValueError(f"Unexpected sky image checksum for {NAME}")
                staged.replace(original)
        with tempfile.TemporaryDirectory(dir=cache) as folder, Image.open(original) as panorama:
            # Keep the zenith at the top and the horizon at the final row.
            upper = panorama.crop((0, 0, panorama.width, panorama.height // 2))
            staged = Path(folder) / output.name
            upper.resize((2048, 512), Image.Resampling.LANCZOS).save(staged, quality=90, optimize=True)
            output.parent.mkdir(exist_ok=True, parents=True)
            staged.replace(output)
            stamp.write_text(recipe + digest(output))


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("game", type=Path)
    prepare(parser.parse_args().game / "data/coast/sky.jpg")
