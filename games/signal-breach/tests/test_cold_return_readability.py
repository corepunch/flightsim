"""Small staged atlases exercise the verifier without a full deck bake."""
import json
from pathlib import Path
import sys
import tempfile
import unittest

from PIL import Image

sys.path.insert(0,str(Path(__file__).resolve().parents[1]/"tools"))
import cold_return_readability as reader


class LightmapReader(unittest.TestCase):
    def setUp(self):
        temp=tempfile.TemporaryDirectory()
        self.addCleanup(temp.cleanup)
        self.stage=Path(temp.name)
        self.atlas=Image.new("RGB",(6,6),"white")
        self.chart=[1/6,1/6,5/6,5/6]
        self.level={"deck":[[0,0,4,4]],"art":[["andromeda-floor/test","box",0,-.2,0,4,0,4]],
                    "radiosity":{"version":1,"size":[6,6],"range":4,"atlas":"map.png",
                                 "charts":[[self.chart]*6]}}

    def save(self):
        self.atlas.save(self.stage/"map.png")
        (self.stage/"cold-return.json").write_text(json.dumps(self.level))

    def test_reads_both_uv_layouts_without_white_gutters(self):
        self.atlas.paste((12,12,12),(1,1,5,5))
        for chart in (self.chart,[.25,.25,.75,.75]):
            self.level["radiosity"]["charts"][0][2]=chart
            self.save()
            self.assertEqual(reader.measure(self.stage,25)["0"],dict(area=16,darkPercent=100,mean=12))
            surface,bay=reader.verify(self.stage)
            self.assertEqual(surface["p90"],.19)
            self.assertEqual(bay["issues"],[])

    def test_distinguishes_flat_light_from_high_intensity_and_clipping(self):
        for byte,scale,issues in [(64,2,[]),(64,4,["flat"]),
                                  (160,4,["overlit","flat"]),(255,4,["white clipping","overlit","flat"])]:
            with self.subTest(byte=byte,scale=scale):
                self.level["radiosity"]["range"]=scale
                self.atlas.paste((byte,)*3,(1,1,5,5))
                self.save()
                self.assertEqual(reader.verify(self.stage)[0]["issues"],issues)

    def test_hidden_layers_and_one_bright_highlight_do_not_flag_the_deck(self):
        self.atlas.paste((32,32,32),(1,1,3,5))
        self.atlas.paste((40,40,40),(3,2,4,5))
        self.level["art"].append(["lights/lamp","fit",3,0,0,4,1,4])
        self.level["radiosity"]["charts"].append([self.chart]*6)
        self.save()
        surface,bay=reader.verify(self.stage)
        self.assertEqual(surface["area"],12)
        self.assertEqual(bay["whitePercent"],8.3)
        self.assertFalse(bay["issues"])

    def test_partial_washout_on_equipment_has_a_world_location(self):
        self.level["art"][0]=["industrial/zinc","box",-5,1.45,-23,-1,1.55,-15]
        self.atlas.paste((45,45,45),(1,1,5,5))
        self.atlas.paste((162,162,162),(1,1,4,5))
        self.save()
        surface,=reader.verify(self.stage)
        self.assertEqual(surface["issues"],["overlit"])
        self.assertEqual(surface["brightPercent"],75)
        self.assertEqual(surface["at"],[-3,1.55,-19])

    def test_bay_coverage_uses_area_instead_of_texel_count(self):
        self.assertEqual(reader.metrics([(3,.1,False)]*30+[(.5,2,False)]*6)["brightPercent"],20)
        self.assertIsNone(reader.metrics([(4,.1,True)]*6))

    def test_corrupt_lightmap_is_not_a_pass(self):
        for key,value in (("range",0),("size",[7,7]),("charts",[]),("charts",[[[0,0,1.1,1]]*6])):
            with self.subTest(field=key):
                original=self.level["radiosity"][key]
                self.level["radiosity"][key]=value
                self.save()
                with self.assertRaises(ValueError): reader.verify(self.stage)
                self.level["radiosity"][key]=original


if __name__=="__main__":
    unittest.main()
