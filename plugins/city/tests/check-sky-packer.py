"""Offline reproducibility and independent cache for pinned real overcast.
Run from a checkout with the authorized original file path, no new download."""
import argparse
import tempfile
from pathlib import Path
from unittest.mock import patch
import sys
sys.path.insert(0,str(Path(__file__).resolve().parents[1]/"tools"))
import prepare_sky as sky
from PIL import Image

parser=argparse.ArgumentParser(description=__doc__)
parser.add_argument("original",type=Path)
args=parser.parse_args()
source=sky.SKIES["overcast"]
assert sky.digest(args.original)==source["sha256"]
with tempfile.TemporaryDirectory() as folder:
    root=Path(folder);cache=root/"cache";cache.mkdir();out=root/"pack"/source["output"]
    cached=cache/source["name"];cached.symlink_to(args.original.resolve())
    with patch.object(sky.subprocess,"run",side_effect=AssertionError("Unexpected source fetch")):
        sky.prepare(out,cache,"overcast")
        assert out.stat().st_size<120_000
        with Image.open(out) as image: assert image.size==(2048,512) and image.format=="JPEG"
        first=sky.digest(out)
        with patch.object(sky.Image,"open",side_effect=AssertionError("Cache hit re-cooked photo")):
            sky.prepare(out,cache,"overcast")
        assert sky.digest(out)==first
        out.write_bytes(b"corrupt scratch output")
        sky.prepare(out,cache,"overcast")
        assert sky.digest(out)==first
    assert not (cache/sky.SKIES["clear"]["name"]).exists()
    assert not (cache/"harbor-sky.sha256").exists()
    # A bad external response cannot be adopted even if an old output exists.
    old=root/"bad-output.jpg";cached.unlink()
    def wrong_bytes(command,check): Path(command[command.index("--output")+1]).write_bytes(b"wrong source")
    with patch.object(sky.subprocess,"run",side_effect=wrong_bytes):
        try: sky.prepare(old,cache,"overcast")
        except ValueError as e: assert "checksum" in str(e)
        else: raise AssertionError("Unverified photo accepted")
    assert not old.exists()
    print("PASS verified overcast actual pack cache/rebuild/independent clear source/rejected wrong digest; JPEG SHA256",first)
