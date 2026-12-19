"""Verify clean-cache and incremental fallback material generation, no game build."""
import contextlib
import importlib.util
from pathlib import Path
import sys
import tempfile
import unittest
from unittest.mock import patch
from PIL import Image

GAME = Path(__file__).resolve().parents[1]
spec = importlib.util.spec_from_file_location("stock",GAME/"Art/generate_textures.py")
stock = importlib.util.module_from_spec(spec)
spec.loader.exec_module(stock)


class StockMaterials(unittest.TestCase):
    def test_removed_art_is_not_needed_and_stale_atlas_is_pruned(self):
        with tempfile.TemporaryDirectory() as tmp, contextlib.ExitStack() as stack:
            output=Path(tmp)/"textures"
            # Limit this headless check to the replaced swatches; use the real
            # generation, cache stamp and publish path for all four.
            groups={"industrial":("deck","foundry","oxide"),"masonry":("canal",)}
            names=set(sum(groups.values(),()))
            for name,value in (("SETS",groups),("PROCEDURAL",
                tuple((seed,fn) for seed,fn in stock.PROCEDURAL if fn.__name__ in names))):
                stack.enter_context(patch.object(stock,name,value))
            for fn in ("edge_wear","rail_wear","emissive_fixtures","bulkhead_strips"):
                stack.enter_context(patch.object(stock,fn))
            stack.enter_context(patch.object(sys,"argv",["test","--out",str(output),"--if-needed"]))
            stock.main()
            marker=output/".generator-sha256"
            state=marker.stat().st_mtime_ns
            for group,keys in groups.items():
                for key in keys:
                    file,=list((output/group).glob(key+".*"))
                    self.assertIn(file.suffix,(".png",".jpg"))
                    with Image.open(file) as im:
                        self.assertEqual(im.size,(256,256))
                        self.assertEqual(im.mode,"RGB")
                        self.assertGreater(len(im.getcolors(65536)),64)
            # Even a complete warm cache must not ship a retired atlas via rsync.
            old=output/"industrial/service-panels.png"
            old.write_bytes(b"obsolete")
            stock.main()
            self.assertFalse(old.exists())
            self.assertEqual(marker.stat().st_mtime_ns,state)
            self.assertFalse(any((GAME/"Art/Materials").rglob("*.png")))


if __name__=="__main__": unittest.main()
