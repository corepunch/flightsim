import sys,unittest
from pathlib import Path
sys.path.insert(0,str(Path(__file__).resolve().parents[1]/'art'))
from build_interiors import solid_box
class UVContracts(unittest.TestCase):
    def test_remote_fixture_covers_lens_and_black_margin(self):
        for role in ('lights/strip-amber','lights/strip-magenta','andromeda-floor/lift'):
            for q in solid_box(role,(-31,5.25,-44),(-25,5.65,-42))['faces']:
                for index in (3,4):self.assertEqual({v[index] for v in q},{0.,1.})
    def test_clamped_trim_across_and_tiled_along(self):
        q=max(solid_box('andromeda-trim/edge',(10.1,.1,67.1),(10.4,.15,79.1))['faces'],
              key=lambda q:(max(v[3] for v in q)-min(v[3] for v in q)) if len({v[2] for v in q})==1 else 0)
        self.assertEqual({v[4] for v in q},{0.,1.});self.assertAlmostEqual(max(v[3] for v in q)-min(v[3] for v in q),10.0,6)
if __name__=='__main__':unittest.main()
