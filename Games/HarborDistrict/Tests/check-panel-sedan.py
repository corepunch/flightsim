#!/usr/bin/env python3
"""Check that the geometry-first sedan bakes and the cabin is not painted glass."""
import importlib.util
import json
import math
from pathlib import Path
import sys
import tempfile
import unittest

from PIL import Image

ROOT = Path(__file__).resolve().parents[1]
src = ROOT/"Tools/cook-panel-sedan.py"
sys.path.insert(0,str(src.parent))
module = importlib.util.spec_from_file_location("panel_cooker",src)
cooker = importlib.util.module_from_spec(module)
module.loader.exec_module(cooker)
atlas_module = importlib.util.spec_from_file_location("atlas_cooker",ROOT/"Tools/cook-panel-car-atlas.py")
atlas_cooker = importlib.util.module_from_spec(atlas_module)
atlas_module.loader.exec_module(atlas_cooker)

def trace_x(parts, y, z):
    # Intersect YZ-projected triangles by barycentrics, like a ray fired in +X.
    hits = []
    for part in parts:
        pos,ind=part["positions"],part["indices"]
        for i in range(0,len(ind),3):
            p,q,r=(pos[j*3:j*3+3] for j in ind[i:i+3])
            a,b,c,d=q[1]-p[1],q[2]-p[2],r[1]-p[1],r[2]-p[2]
            det=a*d-b*c
            if abs(det)<1e-8:
                continue
            u=((y-p[1])*d-(z-p[2])*c)/det
            v=(a*(z-p[2])-b*(y-p[1]))/det
            if min(u,v)>=0 and u+v<=1:
                hits.append((p[0]+u*(q[0]-p[0])+v*(r[0]-p[0]),part["material"]))
    return sorted(hits)

class PanelSedan(unittest.TestCase):
    def test_art_and_open_cabin(self):
        target=ROOT/"Data/Vehicles/harbor-panel-sedan.json"
        with tempfile.TemporaryDirectory() as dest:
            cooker.cook(Path(dest))
            self.assertEqual((Path(dest)/target.name).read_bytes(),target.read_bytes())
        spec=json.loads(target.read_text())
        atlas_target=target.with_name(spec["atlas"])
        with tempfile.TemporaryDirectory() as dest:
            rebake=Path(dest)/atlas_target.name
            atlas_cooker.cook(ROOT/"Tools/VehicleSource/PanelMaterials",rebake)
            self.assertEqual(rebake.read_bytes(),atlas_target.read_bytes())
        with Image.open(atlas_target) as atlas:
            self.assertEqual(atlas.size,(1024,256))
        with Image.open(target.with_name(spec["reflectionMap"])) as probe:
            self.assertEqual(probe.size,(384,64))
        self.assertTrue(spec["solidPanelFinish"])
        for lod in ("parts","farParts"):
            parts=spec[lod]
            self.assertTrue({"body","window","interior","headlamp","amber","tail","rubber","chrome","grille"} <= {p["material"] for p in parts})
            for part in parts:
                n=len(part["positions"])//3
                self.assertEqual(len(part["normals"]),3*n)
                if part["material"]=="interior":
                    self.assertEqual(len(part["uvs"]),2*n)
                    self.assertTrue(all(0<u<1 for u in part["uvs"]))
                else:
                    self.assertNotIn("uvs",part)
                self.assertTrue(all(0<=i<n for i in part["indices"]))
                self.assertTrue(all(math.isfinite(x) for x in part["positions"]))
                if part["material"] not in ("window","headlamp","amber","tail"):
                    ao=part["ambientOcclusion"]
                    self.assertEqual(len(ao),n)
                    self.assertTrue(all(.88<=a<=1 for a in ao))
                    self.assertLess(min(ao),.99)
            # From outside through the driver's side glass into its own seat.
            # An opaque fake window or sealed cabin puts the wrong surface first.
            hits=trace_x(parts,1.212,.394)
            self.assertEqual(hits[0][1],"window")
            self.assertIn("interior",[material for x,material in hits if -.65<x<-.15])
        tris=lambda lod:sum(len(p["indices"]) for p in spec[lod])//3
        self.assertLess(tris("farParts"),tris("parts")*.75)

if __name__ == "__main__":
    unittest.main()
