#!/usr/bin/env python3
"""Verify compact CC0 street crops against original local source photographs.

Pass one or more original files (e.g. extracted shop_front12.png). Only
the verified, tightly cropped JPEGs belong in the repository. No network I/O.
"""
import argparse
import hashlib
import io
import json
from pathlib import Path
from PIL import Image


def digest(b):
    return hashlib.sha256(b).hexdigest()


def main():
    parser=argparse.ArgumentParser(description=__doc__)
    parser.add_argument("originals",type=Path,nargs="+")
    parser.add_argument("--out",type=Path,help="write verified crops into this directory")
    args=parser.parse_args()
    base=Path(__file__).resolve().parents[4]/"plugins/buildings"
    rows=json.loads((base/"art/building-sheets/photo-records.json").read_text())["storefronts"]
    sources={digest(p.read_bytes()):p for p in args.originals}
    if args.out:
        args.out.mkdir(parents=True,exist_ok=True)
    for row in rows:
        meta=row.get("packedSurvey")
        if not meta:
            continue
        file=sources.get(row["sourceSHA256"])
        if not file:
            raise ValueError(f"Missing original {row['name']} ({row['sourceURL']})")
        with Image.open(file) as im:
            if list(im.size)!=meta["originalSize"]:
                raise ValueError(f"Wrong source dimensions for {file}")
            tile=im.convert("RGB").crop(meta["crop"]).resize(tuple(row["bounds"][2:]),Image.Resampling.LANCZOS)
        packed=io.BytesIO()
        tile.save(packed,format="JPEG",quality=96,subsampling=0,optimize=True)
        data=packed.getvalue()
        if digest(data)!=meta["sha256"]:
            raise ValueError(f"Packed JPEG mismatch (check encoder version): {file}")
        if args.out:
            (args.out/(row["name"]+".jpg")).write_bytes(data)
        print(row["name"],len(data),meta["sha256"])


if __name__=="__main__":
    main()
