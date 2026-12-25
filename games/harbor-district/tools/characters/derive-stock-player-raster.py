#!/usr/bin/env python3
"""Replay the bounded stock player from the verified original-art archive."""
import argparse
from datetime import datetime, timezone
from hashlib import sha256
from io import BytesIO
import os
from pathlib import Path
import struct
import tempfile
import time
from zipfile import ZipFile, ZIP_STORED

from PIL import Image
from pxr import Sdf, Usd

MASTER = "originals/games/harbor-district/data/people/player.usdz"
MASTER_SHA = "303e64b0a421c119e265844d5188e4cf52931d5e60c7f4bc38d9a4b39d45a427"
ACTOR_SHA = "88bba2fcc35a492ca3a36687ceafad01c499c38954474c8104c878415079b2e2"
MEMBERS = ["Actor.usdc", "Body.jpg"]


def stage_signature(path):
    stage = Usd.Stage.Open(str(path))
    if not stage:
        raise ValueError(f"{path}: USD cannot open package")
    assets = [(str(a.GetPath()), v.path) for p in stage.Traverse()
              for a in p.GetAttributes() if isinstance((v := a.Get()), Sdf.AssetPath)]
    for p in stage.Traverse():
        for a in p.GetAttributes():
            v = a.Get()
            if isinstance(v, Sdf.AssetPath) and not v.resolvedPath:
                raise ValueError(f"{a.GetPath()}: unresolved asset {v.path}")
    if not any(path == "Body.jpg" for _, path in assets):
        raise ValueError("Missing stock player material atlas")
    return (stage.GetRootLayer().ExportToString(),
            [(str(p.GetPath()), p.GetTypeName()) for p in stage.Traverse()], assets)


def derive(archive, output):
    with ZipFile(archive) as sources:
        raw = sources.read(MASTER)
    if sha256(raw).hexdigest() != MASTER_SHA:
        raise ValueError("Wrong archived stock player master")
    output.parent.mkdir(parents=True, exist_ok=True)
    # The official USD ZIP writer uses source modification times. Preserve the
    # archived entry timestamps in a fixed timezone for deterministic replay.
    os.environ["TZ"] = "UTC"
    time.tzset()
    with tempfile.TemporaryDirectory(dir=output.parent) as temp:
        folder = Path(temp)
        original = folder / "original.usdz"
        original.write_bytes(raw)
        with ZipFile(BytesIO(raw)) as z:
            if z.namelist() != MEMBERS:
                raise ValueError("Unexpected original stock player entries")
            actor = z.read(MEMBERS[0])
            if sha256(actor).hexdigest() != ACTOR_SHA:
                raise ValueError("Wrong original Actor.usdc")
            (folder / MEMBERS[0]).write_bytes(actor)
            with Image.open(BytesIO(z.read(MEMBERS[1]))) as image:
                if image.format != "JPEG" or image.size != (1024, 1024):
                    raise ValueError("Wrong original stock player atlas")
                image.resize((512,512), Image.Resampling.LANCZOS).save(
                    folder / MEMBERS[1], quality=95, subsampling=0, optimize=False)
            for name in MEMBERS:
                timestamp = datetime(*z.getinfo(name).date_time,
                                     tzinfo=timezone.utc).timestamp()
                os.utime(folder / name, (timestamp, timestamp))
        target = folder / "bounded.usdz"
        writer = Sdf.ZipFileWriter.CreateNew(str(target))
        if not writer:
            raise ValueError("OpenUSD cannot create USDZ")
        for name in MEMBERS:
            if writer.AddFile(str(folder / name), name) != name:
                raise ValueError(f"OpenUSD cannot add {name}")
        if not writer.Save():
            raise ValueError("OpenUSD cannot save USDZ")
        data = target.read_bytes()
        with ZipFile(BytesIO(data)) as z:
            if z.namelist() != MEMBERS or z.testzip() is not None or z.read(MEMBERS[0]) != actor:
                raise ValueError("Stock model or package members changed")
            for info in z.infolist():
                name_len, extra_len = struct.unpack_from("<HH", data, info.header_offset + 26)
                offset = info.header_offset + 30 + name_len + extra_len
                if offset % 64 or info.compress_type != ZIP_STORED:
                    raise ValueError("USDZ alignment/storage contract failed")
            with Image.open(BytesIO(z.read(MEMBERS[1]))) as image:
                if image.format != "JPEG" or image.size != (512,512):
                    raise ValueError("Bounded JPEG contract failed")
        if stage_signature(original) != stage_signature(target):
            raise ValueError("USD scene/material reference changed")
        target.replace(output)


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("archive", type=Path)
    parser.add_argument("output", type=Path)
    args = parser.parse_args()
    derive(args.archive,args.output)
