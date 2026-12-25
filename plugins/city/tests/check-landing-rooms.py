"""Physical signed landing room cover, including an off-center elbow."""
import unittest
import sys,math
from pathlib import Path
sys.path.insert(0,str(Path(__file__).resolve().parents[1]/'tools'))
import shapely as geo
from city.traffic.landing_rooms import certify,MAX_ROOMS,RADIUS,MIN_CONNECTOR,WIDE

class LandingRoomTest(unittest.TestCase):
    def fixture(self):
        # The node sits inside a narrow horizontal strip, not at the
        # broad corner of the actual L-shaped surveyed sidewalk.
        graph=dict(nodes=[(0,0),(0,12),(12,0),(12,12),(24,0),(24,12)],
            edges=[(0,1,7,1),(2,3,8,3),(4,5,9,3)],reservedWalks=[9])
        elbow=geo.box(-3,-.88,3,-.88+1.76).union(geo.box(.2,-3,5,3))
        walk=geo.union_all([elbow,geo.box(-3,9,3,15),geo.box(9,-.85,15,.85),
                           geo.box(9,11.3,15,12.7),geo.box(21,-3,27,3),geo.box(21,9,27,15)])
        road=geo.box(-6,4,30,8);controls=[dict(walks=[7,8,9])]
        return graph,walk,road,[],controls
    def validate(self,rows,g,w,r,solids):
        for i,rooms in rows:
            self.assertTrue(1<=len(rooms)<=MAX_ROOMS)
            self.assertLess(math.dist(rooms[0][:2],g['nodes'][i]),.002)
            self.assertGreaterEqual(max(q[2] for q in rooms),WIDE)
            self.assertTrue(all(MIN_CONNECTOR<=d<=RADIUS for x,z,d in rooms))
            for k,(x,z,d) in enumerate(rooms):
                disk=geo.Point(x,z).buffer(d,quad_segs=64)
                self.assertTrue(w.buffer(-.38).covers(disk))
                self.assertGreater(r.distance(disk),.38)
                self.assertTrue(all(o.distance(disk)>.38 for o in solids))
                self.assertLessEqual(math.dist((x,z),g['nodes'][i]),RADIUS+.002)
                if k:self.assertTrue(any(math.dist((x,z),q[:2])<=d+q[2]-.119 for q in rooms[:k]))
    def test_real_elbow_single_lane_and_unchanged_graph(self):
        g,w,r,s,c=self.fixture();original=list(g['edges'])
        rows=certify(g,w,r,s,c)
        self.assertEqual([i for i,q in rows],[0,1])
        self.assertLess(rows[0][1][0][2],WIDE)
        self.assertGreaterEqual(max(q[2] for q in rows[0][1]),WIDE)
        self.assertEqual(g['edges'],original);self.validate(rows,g,w,r,s)
        self.assertEqual(rows,certify(g,w,r,s,c))
    def test_obstacle_and_road_fail_closed(self):
        g,w,r,s,c=self.fixture()
        # Real blockers fill the broad elbow while leaving only the
        # original narrow approach. That anchor gains no passing room.
        s.append(geo.box(.15,-3,5,3));rows=certify(g,w,r,s,c)
        self.assertNotIn(0,[i for i,q in rows]);self.validate(rows,g,w,r,s)
        g,w,r,s,c=self.fixture();r=r.union(geo.box(.15,-3,6,3));rows=certify(g,w,r,s,c)
        self.assertNotIn(0,[i for i,q in rows]);self.validate(rows,g,w,r,s)
    def test_no_unsigned_or_reserved_permission(self):
        g,w,r,s,c=self.fixture()
        self.assertEqual(certify(g,w,r,s,[]),[])
        g['reservedWalks']=[7,8,9];self.assertEqual(certify(g,w,r,s,c),[])

if __name__=='__main__':unittest.main()
