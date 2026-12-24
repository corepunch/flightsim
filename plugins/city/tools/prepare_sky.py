"""Prepare photographed upper hemispheres independently of the city survey."""
import argparse
import fcntl
from pathlib import Path
import tempfile
import subprocess

from PIL import Image
from prepare_cities import BUILD, digest

URL = "https://dl.polyhaven.org/file/ph-assets/HDRIs/extra/Tonemapped%20JPG/"
SKIES = {
    "clear": {"name": "kloofendal_48d_partly_cloudy_puresky.jpg",
              "sha256": "2bdd7abe32f1d2f7a626e0a6e45bb808313f29bd41d758eacbdba91560e93f04",
              "output": "sky.jpg", "stamp": "harbor-sky"},
    "overcast": {"name": "kloofendal_overcast_puresky.jpg",
                 "sha256": "8c43b53c187c8b2fa7c492fb2c40743f1d460fb47935456ea701c740a35d4ce7",
                 "output": "sky-overcast.jpg", "stamp": "harbor-sky-overcast"},
}


def prepare(output, cache=BUILD / "TerrainCache", kind="clear"):
    source = SKIES[kind]
    name = source["name"]
    cache.mkdir(parents=True, exist_ok=True)
    stamp = cache / (source["stamp"] + ".sha256")
    with (cache / (source["stamp"] + ".lock")).open("a") as lock:
        fcntl.flock(lock, fcntl.LOCK_EX)
        recipe = digest(Path(__file__))
        if output.is_file() and stamp.is_file() and stamp.read_text() == recipe + digest(output):
            return
        original = cache / name
        if not original.is_file() or digest(original) != source["sha256"]:
            with tempfile.TemporaryDirectory(dir=cache) as folder:
                staged = Path(folder) / name
                subprocess.run(["curl", "-fsSL", "--retry", "2", "--max-time", "600",
                                "--output", staged, URL + name], check=True)
                if digest(staged) != source["sha256"]:
                    raise ValueError(f"Unexpected sky image checksum for {name}")
                staged.replace(original)
        with tempfile.TemporaryDirectory(dir=cache) as folder, Image.open(original) as panorama:
            if panorama.width != 2 * panorama.height:
                raise ValueError(f"Expected 2:1 full sky panorama for {name}")
            # Keep the zenith at the top and the horizon at the final row.
            # The existing clear recipe remains unchanged at pixel level.
            upper = panorama.crop((0, 0, panorama.width, panorama.height // 2))
            staged = Path(folder) / output.name
            upper.resize((2048, 512), Image.Resampling.LANCZOS).save(staged, quality=90, optimize=True)
            output.parent.mkdir(exist_ok=True, parents=True)
            staged.replace(output)
            stamp.write_text(recipe + digest(output))


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("game", type=Path)
    parser.add_argument("--only", choices=("all", *SKIES), default="all")
    parser.add_argument("--cache", type=Path, default=BUILD / "TerrainCache")
    args = parser.parse_args()
    for kind in SKIES if args.only == "all" else (args.only,):
        prepare(args.game / "data/coast" / SKIES[kind]["output"], args.cache, kind)
