#!/usr/bin/env python3
"""A new secondary facade needs an actual wide, visible public-street corner."""
from collections import defaultdict
from pathlib import Path
import sys
from types import SimpleNamespace
import unittest

import numpy as np
import shapely as geo
from shapely.geometry import LineString, box

sys.path.insert(0,str(Path(__file__).resolve().parents[1]/'tools'))
from city.buildings.architecture import Elevation, Style
from city.buildings.facades import DistrictBuildings


class ExposedCornerTests(unittest.TestCase):
    a=np.array([12.,0.]);b=np.array([12.,10.]);width=10.
    tags={'building':'retail','shops':[]}

    def fixture(self,*,enabled=True,blockers=(),sidewalk=True,street=True,road=True):
        owner=DistrictBuildings.__new__(DistrictBuildings)
        footprint=box(0,0,12,10)
        owner.survey=SimpleNamespace(exposed_side_windows=enabled,paths=[],
            footprints=geo.STRtree([footprint,*blockers]))
        owner.ground=SimpleNamespace(
            walks=geo.STRtree([box(-20,-4,45,-2)] if sidewalk else []),
            roads=geo.STRtree([box(-20,-10,45,-4)] if road else []))
        owner.drives=geo.STRtree([LineString([(-20,-7),(45,-7)])] if street else [])
        owner.counts=defaultdict(int)
        plan=Elevation(np.array([0.,0.]),np.array([1.,0.]),12,0,1,11,3,Style.STUCCO,123,True,(6,),0,footprint)
        return owner,plan

    def exposed(self,owner,plan):
        return owner.exposed_corner_return(plan,self.tags,self.a,self.b,self.width)

    def test_actual_corner_with_wide_clear_apron(self):
        owner,plan=self.fixture()
        self.assertFalse(owner.faces_open_street(self.a,self.b))
        self.assertTrue(self.exposed(owner,plan))
        self.assertTrue(owner.side_windows(plan,self.tags,self.a,self.b,self.width))
        self.assertEqual(owner.counts['exposed side returns'],1)

    def test_old_policy_unchanged_when_disabled(self):
        owner,plan=self.fixture(enabled=False)
        self.assertFalse(owner.side_windows(plan,self.tags,self.a,self.b,self.width))
        self.assertFalse(owner.counts)

    def test_narrow_or_attached_wall_keeps_privacy(self):
        for blocker in (box(12,0,15,10),box(14,2,18,8),box(19,5,21,6)):
            owner,plan=self.fixture(blockers=[blocker])
            self.assertFalse(self.exposed(owner,plan))

    def test_oblique_view_must_not_pass_a_blocking_lot(self):
        # This blocker is beyond the required apron, but intersects the
        # farthest corner's sightline to the real adjoining street.
        owner,plan=self.fixture(blockers=[box(21.3,-3,24,-1)])
        self.assertFalse(self.exposed(owner,plan))

    def test_actual_axis_sidewalk_and_road_all_required(self):
        for option in ('street','sidewalk','road'):
            owner,plan=self.fixture(**{option:False})
            self.assertFalse(self.exposed(owner,plan))

    def test_no_new_entrance_for_utility_houses_or_single_storeys(self):
        for field,value in (('domestic',True),('secondary',True),('floors',1),('style',Style.FACTORY),('entrances',())):
            owner,plan=self.fixture();setattr(plan,field,value)
            self.assertFalse(self.exposed(owner,plan),field)
        owner,plan=self.fixture()
        self.assertFalse(owner.exposed_corner_return(plan,{'building':'warehouse'},self.a,self.b,self.width))
        plan.door_tags={6:{'entrance':'garage'}}
        self.assertFalse(self.exposed(owner,plan))

    def test_inset_return_and_unfitted_reveal_rejected(self):
        owner,plan=self.fixture()
        self.assertFalse(owner.exposed_corner_return(plan,self.tags,np.array([12.,2.]),self.b,8))
        plan.footprint=box(0,0,11.8,10)
        self.assertFalse(self.exposed(owner,plan))


if __name__=='__main__':unittest.main(verbosity=2)
