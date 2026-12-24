#!/usr/bin/env python3
"""An exposed blind industrial wall needs real unobstructed roadway across its face."""
from pathlib import Path
import sys
from types import SimpleNamespace
import unittest
import numpy as np
import shapely as geo
TOOLS=Path(__file__).resolve().parents[1]/'tools'
if TOOLS.is_dir():sys.path.insert(0,str(TOOLS))
from city.buildings.facades import DistrictBuildings


def compiler(roads,footprints=()):
    owner=DistrictBuildings.__new__(DistrictBuildings)
    owner.ground=SimpleNamespace(roads=geo.STRtree(list(roads)))
    owner.survey=SimpleNamespace(footprints=geo.STRtree(list(footprints)))
    return owner


class ServiceFacadeTests(unittest.TestCase):
    a=np.array([0.,0.]); b=np.array([20.,0.]); tag={'building':'industrial'}
    road=geo.box(-10,-25,30,-20)
    def test_clear_working_forecourt_has_service_cladding(self):
        owner=compiler([self.road])
        self.assertEqual(owner.blank_wall(self.a,self.b,self.tag),4)
        self.assertEqual(owner.blank_wall(self.a,self.b,{'building:part':'warehouse'}),4)
    def test_party_wall_and_narrow_gap_unchanged(self):
        for blocker in [geo.box(8,-12,12,-1),geo.box(15,-9,18,-1),geo.box(1,-15,6,-1)]:
            self.assertEqual(compiler([self.road],[blocker]).blank_wall(self.a,self.b,self.tag),0)
        self.assertEqual(compiler([geo.box(-10,-.5,30,0)]).blank_wall(self.a,self.b,self.tag),0)
    def test_road_must_be_near_and_across_whole_wall(self):
        for road in [geo.box(-10,-36,30,-32),geo.box(-10,-25,5,-20),geo.box(-10,10,30,15)]:
            self.assertEqual(compiler([road]).blank_wall(self.a,self.b,self.tag),0)
    def test_ordinary_or_short_wall_not_reclassified(self):
        owner=compiler([self.road]);self.assertEqual(owner.blank_wall(self.a,self.b,{'building':'house'}),0)
        self.assertEqual(owner.blank_wall(self.a,np.array([11.,0.]),self.tag),0)


if __name__=='__main__':unittest.main()
