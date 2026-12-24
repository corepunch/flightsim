#!/usr/bin/env python3
import hashlib, json, math, sys, unittest
from pathlib import Path
import numpy as np
import shapely as geo
sys.path.insert(0,str(Path(__file__).resolve().parents[1]/'tools'))
from city.streets.network import Road
from city.streets.wear import DistrictWear,RoadWear, DUST, REPAIR, WEAR_FEATHER


def road(points,identity=1):
 return Road(geo.LineString(points),'residential',dict(highway='residential',lanes='2'),identity,10,surveyed=10)


def signature(wear):
 return [(g.wkb,k,c.tobytes(),uv.tobytes()) for g,k,c,uv in wear.stamps]


def packed_signature(rows):
 import struct
 return {struct.pack('<B6f',k,*c,*uv.T.ravel()) for g,k,c,uv in rows}


def fixture():
 roads=[road([[-400,0],[-200,0],[0,0],[200,0],[400,0]],825),road([[-400,38],[400,38]],977),
        road([[-400,85],[-100,105],[100,95],[400,85]],688)]
 zones={'clean':{'bounds':[-340,-20,-60,125],'roadWear':{'dust':.35,'repair':.30}},
        'working':{'bounds':[60,-20,340,125],'roadWear':{'dust':1.8,'repair':1.7}}}
 return roads,zones


class DistrictWearChecks(unittest.TestCase):
 def test_no_zone_bit_identical(self):
  roads,_=fixture()
  normal=RoadWear(roads);empty=RoadWear(roads,district_wear=DistrictWear({'a':{'bounds':[-400,-30,400,120]}}))
  self.assertEqual(signature(normal),signature(empty))
  # The original algorithm is preserved, rather than only testing two calls
  # into the same modified code. The golden is its actual packed record stream.
  digest=hashlib.sha256(b''.join(sorted(packed_signature(normal.stamps)))).hexdigest()
  self.assertEqual(digest,'df7576fee6bf35dc070f8148174636652681ace35ac2dd2bfaf300aaade6db3a')

 def test_whole_footprint_locality_and_density(self):
  roads,zones=fixture();base=RoadWear(roads);styled=RoadWear(roads,district_wear=DistrictWear(zones))
  boxes=[geo.box(*v['bounds']) for v in zones.values()]
  def outside(w):return packed_signature(s for s in w.stamps if not any(z.covers(s[0]) for z in boxes))
  self.assertEqual(outside(base),outside(styled))
  for key in ('origin','end','across','lanes','sidewalks'):
   self.assertTrue(np.array_equal(getattr(base,key),getattr(styled,key)))
  for box,op in zip(boxes,('less','more')):
   for kind in (DUST,REPAIR):
    n=lambda w:sum(k==kind and box.covers(g) for g,k,_,_ in w.stamps)
    if op=='less':self.assertLess(n(styled),n(base))
    else:self.assertGreater(n(styled),n(base))

 def test_independent_local_seed(self):
  roads,zones=fixture();a=RoadWear(roads,district_wear=DistrictWear(zones))
  zones['clean']['roadWear']['repair']=.65
  b=RoadWear(roads,district_wear=DistrictWear(zones))
  box=geo.box(*zones['clean']['bounds'])
  self.assertEqual(packed_signature(s for s in a.stamps if not box.covers(s[0])),
                   packed_signature(s for s in b.stamps if not box.covers(s[0])))
  # Reordering unrelated roads/districts doesn't change their stamp choices.
  self.assertEqual(packed_signature(b.stamps),packed_signature(RoadWear(list(reversed(roads)),district_wear=DistrictWear(dict(reversed(list(zones.items()))))).stamps))

 def test_interior_feather_and_overlap(self):
  zones={'a':{'bounds':[0,0,100,100],'roadWear':{'dust':.4,'repair':.55}}}
  field=DistrictWear(zones)
  self.assertEqual(field.factor(DUST,[-.01,50],2),1)
  self.assertEqual(field.factor(DUST,[2,50],2),1)
  expected=field.factor(DUST,[2+WEAR_FEATHER*.5,50],2)
  self.assertAlmostEqual(expected,.7)
  self.assertAlmostEqual(field.factor(DUST,[50,50],2),.4)
  xs=np.linspace(2,34,101);values=[field.factor(DUST,[x,50],2) for x in xs]
  self.assertTrue(np.all(np.diff(values)<=1e-10))
  zones['b']={'bounds':[0,0,100,100],'roadWear':{'dust':1.6}}
  self.assertAlmostEqual(DistrictWear(zones).factor(DUST,[50,50],2),1)
  self.assertAlmostEqual(DistrictWear(zones).factor(REPAIR,[50,50],2),.775)

 def test_invalid_profiles(self):
  for row in ({'dust':-1},{'repair':2.1},{'dust':float('nan')},{'dust':True},{'other':1},[]):
   with self.subTest(row=row),self.assertRaises(ValueError):
    DistrictWear({'a':{'bounds':[0,0,100,100],'roadWear':row}})
  with self.assertRaises(ValueError):DistrictWear({'a':{'bounds':[20,0,10,50],'roadWear':{'dust':.5}}})

if __name__=='__main__':unittest.main()
