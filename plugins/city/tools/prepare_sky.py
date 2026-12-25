"""Validate the pinned shared sky derivative; never fetch or stage a second copy."""
import argparse
import hashlib
import json
from pathlib import Path
import struct

PACK = Path(__file__).resolve().parents[2] / "buildings/textures"


def validated(root=PACK):
    raw = (root / "horizon.json").read_bytes()
    record = json.loads(raw)
    if (record.get("schema"), record.get("id"), record.get("texture"), record.get("width"), record.get("height"),
        record.get("sides"), record.get("zenith"), record.get("lower")) != (
        1, "ts_urban_sky/horizon", "horizon.png", 512, 256, ["forward", "mirror", "forward", "mirror"], "solid", "mirror same tile if visible"):
        raise ValueError("Invalid horizon tile manifest")
    for field in ("clearHorizonRGB", "overcastHorizonRGB"):
        rgb = record.get(field)
        if not isinstance(rgb, list) or len(rgb) != 3 or not all(isinstance(v, (int,float)) and 0 <= v <= 1 for v in rgb):
            raise ValueError("Invalid authored horizon color")
    tile = (root / "horizon.png").read_bytes()
    if (len(tile) < 33 or tile[:8] != b"\x89PNG\r\n\x1a\n" or tile[8:16] != b"\x00\x00\x00\rIHDR" or
        struct.unpack(">IIBBBBB", tile[16:29]) != (512,256,8,2,0,0,0) or
        hashlib.sha256(tile).hexdigest() != record.get("sha256")):
        raise ValueError("Unexpected horizon tile dimensions, RGB8 format or checksum")
    return {"horizon.png": tile, "horizon.json": raw}


def prepare(game, root=PACK):
    # The existing texture-set packager stages this shared set once.
    # This hook validates inputs while preparing city data; no generated
    # panorama or per-game copy is produced.
    return validated(root)


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("game", type=Path)
    args = parser.parse_args()
    prepare(args.game)
