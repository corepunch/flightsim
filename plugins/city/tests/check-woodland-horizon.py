#!/usr/bin/env python3
"""Checks visual-only residential edge recipe, not generated scene pixels."""
from collections import Counter
import math
from pathlib import Path
import sys
import unittest

import shapely as geo
sys.path.insert(0,str(Path(__file__).resolve().parents[1]/"tools"))
from city.horizon import woodland_horizon

class WoodlandHorizon(unittest.TestCase):
    def test_real_district_scope_and_cap(self):
        plan={"seed":71,"urbanDesign":{"woodlandHorizon":True,"industrialHorizon":True},
              "autoDistricts":{
              "west":{"bounds":[-990,-800,-500,300],"mix":{"cottage":8,"villa":2}},
              "north":{"bounds":[-700,-980,800,-500],"mix":{"villa":8,"cottage":1}},
              "east-shore":{"bounds":[900,-600,980,600],"mix":{"bungalow":8}},
              "port":{"bounds":[-990,500,-300,980],"mix":{"industrial":9,"retail":1}}}}
        frame=geo.box(-1000,-1000,1000,1000)
        cover=[(geo.box(940,-1000,1000,1000),"sand"),(geo.box(-1000,-280,-970,-180),"water")]
        recipe=woodland_horizon(plan,frame,cover)
        self.assertEqual(recipe,woodland_horizon(plan,frame,cover))
        self.assertGreater(len(recipe["trees"]),100)
        self.assertLessEqual(len(recipe["trees"]),256)
        self.assertEqual({side for side,*_ in recipe["regions"]},{0,2})
        counts=Counter()
        for side,c,d,s,kind,yaw in recipe["trees"]:
            self.assertTrue(any(side==a and b+16<=c<=e-16 for a,b,e in recipe["regions"]))
            self.assertGreaterEqual(d,28);self.assertLessEqual(d,250)
            self.assertIn(kind,(0,1,2))
            self.assertLessEqual(abs(yaw),math.pi+.001)
            self.assertTrue(.95<=s<=1.58)
            self.assertTrue(6<=(c+1000)%100<=94)
            counts[side,int((c+1000)//100)]+=1
            if side==0:self.assertFalse(-315<c<-145, "Woodland overlaps wet frontage buffer")
        self.assertLessEqual(max(counts.values()),8)
        self.assertLessEqual(40*len(recipe["trees"]),10240)
        # No shipping flag/data means old appearance stays untouched.
        plan["urbanDesign"]["woodlandHorizon"]=False
        self.assertIsNone(woodland_horizon(plan,frame,cover))

if __name__=="__main__":
    unittest.main()
