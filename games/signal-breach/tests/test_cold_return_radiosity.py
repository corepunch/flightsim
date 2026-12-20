"""Small transfer fixtures for the real offline solver, no game compile/launch."""
import hashlib
from pathlib import Path
import tempfile
import sys
import unittest

from PIL import Image

GAME=Path(__file__).resolve().parents[1]
sys.path.insert(0,str(GAME/"tools"))
import cold_return_radiosity as gi


class ColdReturnRadiosity(unittest.TestCase):
    def test_light_index_preserves_overlapping_pools_across_cell_boundaries(self):
        lights=[((x,3,0),(0,-1,0),(100,80,40),9,.3) for x in (-5.1,1.5,6)]
        index=gi.Buckets()
        for light in lights: index.add_light(light)
        for x in (-5.2,-.1,0,5.1,11):
            point=(x,0,0)
            def sample(sources):
                return gi.point_irradiance(point,(0,1,0),sources,gi.Visibility([]))
            self.assertEqual(sample(index.cells[index.cell(point)]),sample(lights))

    def test_lightmap_preserves_linear_intensity_above_one(self):
        with tempfile.TemporaryDirectory() as td:
            out=Path(td)
            Image.new("RGB",(4,4),"white").save(out/"lamp.png")
            level={"art":[["plate","box",-.4,-.1,-.4,.4,0,.4]],"spots":[],"liveOnly":[]}
            values=[]
            for watts in (0,12,24):
                level["emitters"]=[{"material":"lamp","at":[0,1,0],"normal":[0,-1,0],"watts":watts,"range":6}]
                baked=gi.bake(level,out,{"plate":"lamp.png","lamp-emit":"lamp.png"})
                u,v,_,_=baked["charts"][0][2]
                with Image.open(out/baked["atlas"]) as atlas:
                    pixel=atlas.getpixel((int(atlas.width*u),int(atlas.height*v)))
                    values.append(pixel[0]*baked["range"]/255)
            dark,lit,bright=values
            self.assertGreater(lit,1)
            self.assertAlmostEqual(bright-dark,2*(lit-dark),delta=.04)

    def test_direct_is_directional_and_requires_visibility(self):
        p=(0.,0.,0.)
        upward=(0.,1.,0.)
        emit=((0,2,0),(0,-1,0),(10,4,1),6,0)
        empty=gi.Visibility([])
        self.assertGreater(gi.point_irradiance(p,upward,[emit],empty)[0],1)
        self.assertEqual(gi.point_irradiance(p,(0,-1,0),[emit],empty),gi.ZERO)
        reversed_emitter=(emit[0],(0,1,0),*emit[2:])
        self.assertEqual(gi.point_irradiance(p,upward,[reversed_emitter],empty),gi.ZERO)
        wall=gi.Visibility([((-.6,.85,-.6),(.6,1.1,.6))])
        self.assertEqual(gi.point_irradiance(p,upward,[emit],wall),gi.ZERO)

    def test_diffuse_bounce_is_directional_occluded_and_energy_bounded(self):
        p=(0.,0.,0.); up=(0,1,0)
        loc=(2,2,0); incoming=(0,-1,0)
        emitted=(1,.42,.13)
        empty=gi.Visibility([])
        patch=(loc,incoming,emitted,3.8)
        out=gi.bounce_irradiance(p,up,[patch],empty)
        self.assertGreater(out[0],out[1])
        self.assertGreater(out[1],out[2])
        self.assertGreater(out[2],0)
        self.assertEqual(gi.bounce_irradiance(p,up,[(loc,(0,1,0),emitted,3.8)],empty),gi.ZERO)
        wall=gi.Visibility([((.5,.4,-.8),(1.6,1.6,.8))])
        self.assertEqual(gi.bounce_irradiance(p,up,[patch],wall),gi.ZERO)
        overfull=gi.bounce_irradiance(p,up,[patch]*20,empty)
        self.assertTrue(all(v<=.90*c+1e-8 for v,c in zip(overfull,emitted)))

    def test_an_actual_receiver_atlas_has_reproducible_indirect_energy(self):
        with tempfile.TemporaryDirectory() as td:
            out=Path(td)
            Image.new("RGB",(8,8),(173,153,131)).save(out/"albedo.png")
            materials={"plate":"albedo.png"}
            level={"art":[["plate","box",-2,-.3,-1,2,0,1],
                          ["plate","box",-2,-.3,-1.2,2,3,-1]],
                   "emitters":[],"liveOnly":[],
                   "spots":[[0,2,0,0,0,0,0xffcf96,1570,6]]}
            a=gi.bake(level,out,materials)
            hash1=hashlib.sha256((out/"cold-return-lightmap.png").read_bytes()).digest()
            b=gi.bake(level,out,materials)
            self.assertEqual(a,b)
            self.assertEqual(hash1,hashlib.sha256((out/"cold-return-lightmap.png").read_bytes()).digest())
            self.assertGreater(a["patches"],0)
            self.assertGreater(a["bounceMean"],0)
            self.assertGreater(a["directMean"],a["bounceMean"])
            self.assertEqual([len(s) for s in a["charts"]],[6,6])
            self.assertTrue(all(0<=v<=1 for charts in a["charts"] for row in charts for v in row))


if __name__=="__main__": unittest.main()
