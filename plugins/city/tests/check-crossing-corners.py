from pathlib import Path
import sys,unittest,base64,zlib
import numpy as np
import shapely as geo
sys.path.insert(0,str(Path(__file__).resolve().parents[1]/'tools'))
from city.traffic.crossing_corners import fit,encode

class CrossingCorners(unittest.TestCase):
    def cover(self):
        graph={'nodes':[(-2,-3),(0,0),(12,0),(-2,3)],'edges':[(0,1,-1,3),(1,2,7,3),(1,3,-1,3)]}
        walk=geo.box(-7,-8,0,8).union(geo.box(12,-8,17,8));road=geo.box(0,-8,12,8)
        cross=[(geo.box(0,-1.45,12,1.45),{})]
        return [graph,walk,road,cross,[]]
    def test_only_safe_curb_transition(self):
        args=self.cover();result=fit(*args)
        self.assertIn((0,1,2),result)
        self.assertNotIn((2,1,0),result) # its direct chord enters active road
        self.assertNotIn((0,1,3),result) # ordinary corners unchanged
        self.assertEqual(result,fit(*args))
    def test_fixture_blocks_corner_ground(self):
        args=self.cover();args[-1]=[geo.Point(-.3,.52).buffer(.10)]
        self.assertNotIn((0,1,2),fit(*args))
    def test_no_extra_side_permission_is_invented(self):
        args=self.cover();args[0]['edges'][0]=(0,1,-1,0)
        self.assertNotIn((0,1,2),fit(*args))
        args[0]['compactWalks']=np.array([1,0],dtype='u1')
        self.assertIn((0,1,2),fit(*args))
        self.assertNotIn((0,1,3),fit(*args))
    def test_packet_bound_to_original_compact_permissions(self):
        args=self.cover();rows=fit(*args)
        p=zlib.compressobj(wbits=-15);raw=p.compress(b'PWN1-fixture')+p.flush()
        graph={'packed':base64.b64encode(raw).decode()};a=encode(rows,graph)
        graph['compactWalks']={'bits':base64.b64encode(b'\x01').decode()};b=encode(rows,graph)
        self.assertEqual(a['sourceStamp'],b['sourceStamp']);self.assertNotEqual(a['compactStamp'],b['compactStamp'])
        self.assertEqual(len(base64.b64decode(a['packed'])),12*a['count'])
    def test_private_leaf_never_selects_transition(self):
        args=self.cover();self.assertNotIn((0,1,3),fit(*args,public_count=3))

if __name__=='__main__':unittest.main()
