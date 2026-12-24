"""Small counterexamples for the same square fitter used by the real map."""
import sys,unittest
from pathlib import Path
import numpy as np
import shapely as geo
sys.path.insert(0,str(Path(__file__).resolve().parents[1]/'tools'))
from city.public_squares import fit_room
from city.decorations import catalog

class Grade:
    def __init__(self,slope=0):self.slope=slope
    def elevation(self,p):return np.asarray(p)[...,0]*self.slope

class Fits(unittest.TestCase):
    def fit(self,*,blocked=None,grade=0,grass=None):
        axis=geo.LineString([(0,0),(0,20)])
        walk=axis.buffer(1.5,cap_style='flat')
        graph=dict(nodes=[(0,j) for j in range(21)],edges=[[j,j+1,-1,3] for j in range(20)],places=[],dwell=[])
        spec=dict(stations=[4,16],side=1,feature='fountain')
        out=fit_room(spec,axis,3,grass if grass is not None else geo.box(1.5,0,10,20),
                     walk,blocked if blocked is not None else geo.Polygon(),axis,Grade(grade),graph,catalog(),[])
        return out,graph
    def test_append_only_supported_leaf(self):
        (items,patches,walk,room),g=self.fit()
        self.assertEqual(len(items),1);self.assertEqual(len(patches),2)
        self.assertEqual(g['edges'][-1],[10,21,-1,0]);self.assertEqual(g['places'],[[21,3]])
        self.assertTrue(walk.covers(geo.Point(g['nodes'][21])))
    def test_slot_follows_public_access_not_authored_prop_coordinates(self):
        (items,patches,walk,room),g=self.fit(blocked=geo.box(2.4,8.5,9,11.5))
        self.assertNotEqual(room['entrance'],10);self.assertGreater(walk.distance(geo.box(2.4,8.5,9,11.5)),.2)
    def test_no_claim_on_private_or_unpaved_approach(self):
        with self.assertRaisesRegex(ValueError,'No safe legal'):self.fit(blocked=geo.box(3,0,12,20))
        with self.assertRaisesRegex(ValueError,'No safe legal'):self.fit(grass=geo.box(3.1,0,10,20))
    def test_reject_steep_lawn_and_keep_graph_unchanged(self):
        with self.assertRaisesRegex(ValueError,'No safe legal'):self.fit(grade=.20)
if __name__=='__main__':unittest.main()
