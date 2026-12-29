#!/usr/bin/env python3
"""The build validates only the shared sky derivative, never downloads its masters."""
import json
from pathlib import Path
import shutil
import sys
import tempfile

sys.path.insert(0,str(Path(__file__).resolve().parents[1]/"tools"))
import prepare_sky as sky

with tempfile.TemporaryDirectory() as work:
    root = Path(work);game = root / "game";pack = root / "pack"
    pack.mkdir()
    for name in ("horizon.png","horizon.json"):
        shutil.copy2(sky.PACK/name,pack/name)
    expected=sky.validated()
    assert sky.prepare(game,pack)==expected
    assert sky.prepare(game,pack)==expected
    assert not game.exists(), "Duplicate game sky was staged"
    for source in ("horizon.png","horizon.json"):
        path=pack/source;original=path.read_bytes()
        path.write_bytes(b"corrupt")
        try: sky.prepare(game,pack)
        except ValueError: pass
        else: raise AssertionError("Corrupt source was accepted")
        path.write_bytes(original)
    assert sky.validated(pack)==expected
print("PASS pinned single RGB8 512x256 shared tile and provenance; no generated panorama or duplicate")
