"""Supplemental curb cars use only real previously unused physical stalls."""
from pathlib import Path
from types import SimpleNamespace
import sys,unittest,math
import numpy as np
import shapely as geo
sys.path.insert(0,str(Path(__file__).resolve().parents[1]/'tools'))
from city.survey import Survey
from city.traffic.curb_balance import fit,available,empty_runs
from city.streets.network import rectangle

class CurbBalance(unittest.TestCase):
    def setup(self,use='retail'):
        survey=Survey(200)
        survey.set_buildings([(geo.box(-55,9,55,18),{'building':use,'building:levels':'4'})])
        road=geo.box(-80,-6.5,80,6.5);walk=geo.box(-75,6.5,75,8.5)
        zone=geo.box(-65,3.2,65,6.3);square=SimpleNamespace(road=road,walk=walk,parking=[(zone,{})])
        spaces=[]
        for x in range(-54,55,6):
            pos=[float(x),4.8,math.pi/2];body=rectangle(np.array(pos[:2]),np.array([1.,0.]),[.95,2.1])
            spaces.append((pos,'cayo','Main St',body))
        parked=[spaces[0],spaces[-1]]
        route={'flows':[{'points':[[-79,1.8],[-40,1.8],[0,1.8],[40,1.8],[79,1.8]]}],'signals':[]}
        plan={'urbanDesign':{'balancedCurbParking':True}}
        return [plan,survey,square,spaces,parked,[q[3] for q in parked],None,[],route,[]]

    def test_fill_long_commercial_gap_without_resampling(self):
        args=self.setup();original=[q[0].copy() for q in args[4]]
        rows,stats,views=fit(*args);self.assertEqual(len(rows),1,stats);self.assertEqual(len(rows),stats['cap'])
        self.assertEqual(original,[q[0] for q in args[4]])
        self.assertEqual(rows,fit(*args)[0]);self.assertEqual(rows[0]['kind'],'curb')
        self.assertTrue(available(rows[0],12));self.assertFalse(available(rows[0],0))
        self.assertGreater(len(args[3])-len(args[4])-len(rows),10)
        self.assertTrue(any(r[0]==rows[0]['pose'] and r[1]==rows[0]['model'] for r in args[3]))

    def test_bus_lane_and_private_service_are_excluded(self):
        args=self.setup();args[8]['busServices']=[{'points':[[-75,1.8],[75,1.8]],'stops':[]}]
        self.assertFalse(fit(*args)[0])
        args=self.setup();args[8]['serviceBays']=[{'arrive':[[-79,4.8],[79,4.8]],'depart':[[-79,4.8],[79,4.8]],'stop':[0,4.8]}]
        self.assertFalse(fit(*args)[0])

    def test_narrow_actual_lane_or_pedestrian_strip_blocks(self):
        args=self.setup();args[8]['flows'][0]['points']=[[-79,3],[79,3]]
        self.assertFalse(fit(*args)[0])
        args=self.setup();args[6]={'nodes':[[-62,4.8],[62,4.8]],'edges':[(0,1,-1,3)]}
        self.assertFalse(fit(*args)[0])

    def test_loading_frontage_and_opt_out(self):
        args=self.setup('industrial');self.assertFalse(fit(*args)[0])
        args=self.setup();args[0]['urbanDesign']={};self.assertEqual(fit(*args),([],{},[]))

if __name__=='__main__':unittest.main()
