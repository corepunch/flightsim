"""Private parking never edits the current public graph or existing curb list."""
from pathlib import Path
import sys,unittest
from types import SimpleNamespace
import numpy as np
import shapely as geo
sys.path.insert(0,str(Path(__file__).resolve().parents[1]/'tools'))
from city.survey import Survey
from city.neighborhoods import Site,HomeDriveway
from city.traffic.home_parking import fit,available,_rng
from city.buildings.compiler import building_seed
from city.carports import Carport,rectangle

class HomeParking(unittest.TestCase):
    def fixture(self):
        shape=geo.box(-7,12,7,23);site=Site(shape,'villa',1,'flat',3.3,'Fixture',shape.buffer(5))
        road=geo.box(-60,-8,60,0);walk=geo.box(-60,0,60,2)
        lane=geo.LineString([(0,-.6),(0,11.35)]);pad=lane.buffer(1.65,cap_style='flat').difference(road)
        survey=Survey(200);survey.set_buildings([(shape,{'building':'villa'})]);survey.home_parking=[HomeDriveway(site,lane,pad)]
        address=building_seed(shape)
        plan={'seed':next(n for n in range(100) if (_rng(address,n)>>8)%100<82),'urbanDesign':{'residentialParking':True}}
        model={'id':'pico','halfSize':[.91,1.98],'height':1.45}
        # Use the actual set topology and a real eligible compact body size,
        # regardless of which otherwise-varying villa model is tried first.
        model['id']='cayo';fleet=[model];city=SimpleNamespace(elevation=lambda a:np.asarray(a)[...,1]*.015)
        return plan,survey,road,walk,city,[shape],None,[],fleet

    def test_exact_private_lane_and_foot_access(self):
        args=self.fixture();rows,stats,views=fit(*args)
        self.assertEqual(len(rows),1,stats);r=rows[0];self.assertEqual(rows,fit(*args)[0])
        self.assertEqual(r['address'],building_seed(args[1].home_parking[0].site.shape))
        self.assertEqual(len(views),1);p=geo.Point(r['pose'][:2]);self.assertTrue(args[1].home_parking[0].pad.covers(p))
        self.assertFalse(args[2].intersects(p))
        self.assertFalse(args[3].intersects(p));self.assertTrue(available(r,0))
        self.assertEqual(available({'away':[7,18]},12),False)
        self.assertEqual(available({'away':[7,18]},18),True)

    def test_existing_pedestrian_lane_never_sacrificed(self):
        args=list(self.fixture())
        args[6]={'nodes':[(-2,7),(2,7)],'edges':[(0,1,-1,3)]}
        rows,stats,_=fit(*args);self.assertEqual(len(rows),0,stats)
        self.assertEqual(stats['existing fixture or public walking route'],1)

    def test_driveway_with_obstacle_cannot_be_filled(self):
        args=list(self.fixture());args[5].append(geo.box(-1.6,4,1.6,4.6))
        rows,stats,_=fit(*args);self.assertEqual(len(rows),0,stats);self.assertEqual(stats['outbound curb-cut or existing car clearance'],1)

    def test_covered_car_uses_actual_height(self):
        args=list(self.fixture());survey=args[1];p=np.array([0,8]);u=np.array([0,1]);v=np.array([1,0])
        roof=rectangle(p,u,v,3,2.1);posts=tuple(tuple(p+x*u*2.7+z*v*1.95) for x,z in ((-1,-1),(1,-1),(1,1),(-1,1)))
        survey.carports=[Carport(roof,posts,tuple(u),3.0,3.24,0.,'Fixture','villa',tuple(p),((0,-.6),(0,8)),(3,2.1))]
        args[5].append(roof);rows,stats,_=fit(*args);self.assertEqual(len(rows),1,stats)
        port=survey.carports[0];survey.carports=[Carport(port.roof,port.posts,port.along,1.,1.24,0.,port.district,port.home,port.center,port.access,port.roof_half)]
        rows,stats,_=fit(*args);self.assertEqual(len(rows),0,stats);self.assertEqual(stats['canopy headroom'],1)

    def test_duplicate_address_rejected_and_opt_in(self):
        args=list(self.fixture());args[1].home_parking*=2
        with self.assertRaisesRegex(ValueError,'Duplicate stable'):fit(*args)
        args[0]['urbanDesign']={};self.assertEqual(fit(*args),([],{},[]))

if __name__=='__main__':unittest.main()
