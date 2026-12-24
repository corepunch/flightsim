#!/usr/bin/env python3
"""Distinct shore scenes use old graph and exact dry-sand footprints."""
from pathlib import Path
import sys
import unittest
import numpy as np
import shapely as geo
sys.path.insert(0,str(Path(__file__).resolve().parents[1]/'tools'))
from city.survey import Survey
from city.terrain.mesh import City,regular_face_height,surface_height
from city.terrain.finishes import COURT_TAPE
from city.shore_scenes import furnish,COURT_HALF,TAPE_WIDTH

class ShoreScenes(unittest.TestCase):
    def fixture(self):
        plan={'seed':42,'waterfront':{'headlandScenes':[
            {'name':'Court','kind':'volleyball','point':[0,0],'yaw':0.},
            {'name':'Dune','kind':'dune','point':[23,23],'radii':[10,7],'height':.8,'scrub':8}]}}
        survey=Survey(100);survey.cover=[(geo.box(-45,-45,45,45),'sand'),(geo.box(45,-45,50,45),'water')]
        road=geo.box(-40,-49,40,-45);walk=geo.box(-40,-16,40,-13)
        city=City(np.array([-50,-50]),np.zeros((21,21),dtype='<i2'))
        return plan,survey,road,walk,city,[],[],[],None,[],[]

    def test_real_net_flush_tape_and_dune(self):
        args=self.fixture();original=args[4].field.copy()
        props,patches,rows=furnish(*args)
        self.assertEqual(len(rows),2);self.assertEqual(props[0]['model'],'beachNet')
        self.assertEqual(len(patches),1);self.assertEqual(patches[0][1],COURT_TAPE)
        self.assertAlmostEqual(patches[0][0].area,4*sum(COURT_HALF)*TAPE_WIDTH)
        self.assertFalse(patches[0][0].covers(geo.Point(0,0)))
        self.assertGreater(rows[1]['centerHeight'],.25)
        self.assertEqual(len(props)-1,rows[1]['scrub'])
        self.assertTrue(all(p['kind']=='bush' for p in props[1:]))
        self.assertTrue(np.all(original[:10]==args[4].field[:10]))
        self.assertEqual(float(args[4].elevation([0,0])),0)
        again=furnish(*self.fixture())
        self.assertEqual(props,again[0]);self.assertEqual(rows,again[2])
        self.assertTrue(patches[0][0].equals(again[1][0][0]))

    def test_exact_native_dune_root(self):
        # Saddle cell: bilinear relief would raise this point by 6cm.
        field=np.asarray([[0,40],[40,0]],dtype='<i2')
        low=np.asarray([0,0]);p=[1.,2.]
        self.assertAlmostEqual(float(regular_face_height(field,low,p)),.24)
        self.assertAlmostEqual(float(surface_height(field,low,p)),.176)
        self.assertAlmostEqual(float(regular_face_height(field,low,[4.,3.])),.24)
        args=self.fixture();props,_,rows=furnish(*args);city=args[4]
        from city.output import world_props,AbsoluteLevel
        world=list(world_props(args[3],[],props))
        for item,record,plant in zip(props[1:],world[1:],rows[1]['plants']):
            at=item['point'];height=float(regular_face_height(city.field,city.low,at))
            self.assertAlmostEqual(item['groundLevel'],height)
            self.assertIsInstance(record[2],AbsoluteLevel)
            self.assertAlmostEqual(record[2],height)
            self.assertAlmostEqual(plant['groundHeight'],height)

    def test_existing_object_blocks_real_court(self):
        args=list(self.fixture());args[7].append(geo.box(-1,-1,1,1))
        with self.assertRaisesRegex(ValueError,'Unplayable court'):furnish(*args)
        self.assertTrue(np.all(args[4].field==0))

    def test_dune_protects_old_walk_graph(self):
        args=list(self.fixture());args[8]={'nodes':[(19,20),(26,20)],'edges':[(0,1,-1,3)],'dwell':[]}
        with self.assertRaisesRegex(ValueError,'Dune changes'):furnish(*args)
        self.assertTrue(np.all(args[4].field==0))

    def test_dune_full_grid_influence_protects_water(self):
        args=list(self.fixture());args[0]['waterfront']['headlandScenes'][1]['point']=[40,23]
        with self.assertRaisesRegex(ValueError,'Dune changes'):furnish(*args)
        self.assertTrue(np.all(args[4].field==0))

    def test_court_cannot_be_fake_inaccessible(self):
        args=list(self.fixture());args[7].append(geo.box(-8,-12.5,8,-11.5))
        with self.assertRaisesRegex(ValueError,'Court lacks'):furnish(*args)
        self.assertTrue(np.all(args[4].field==0))

    def test_legacy_noop(self):
        args=list(self.fixture());args[0]['waterfront']={}
        old=args[4].field
        self.assertEqual(furnish(*args),([],[],[]));self.assertIs(args[4].field,old)

if __name__=='__main__':unittest.main()
