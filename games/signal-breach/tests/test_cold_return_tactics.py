"""Prove the tactics board is the production folded level, not a second map."""
import json
from pathlib import Path
import math
import sys
import unittest

GAME=Path(__file__).resolve().parents[1]
sys.path.insert(0,str(GAME/"tools"))
import cold_return
import cold_return_tactics as tactics


class ColdReturnTactics(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        cls.world=cold_return.load()
        cls.map=tactics.compile_grid(cls.world)
        cls.width=cls.map["width"]
        cls.free={(x,z) for z in range(cls.map["height"]) for x in range(cls.width)
                  if cls.map["tiles"][z*cls.width+x] in tactics.WALKABLE}
        cls.start=tuple(cls.map["units"][0][:2])
        cls.exit=tuple(cls.map["exit"][:2])

    def point(self,p):
        return tuple(v+c*tactics.CELL for v,c in zip(self.map["origin"],p))

    def tile(self,p):
        return self.map["tiles"][p[1]*self.width+p[0]]

    def reachable(self, start=None, forbidden=frozenset(), edges=None):
        return tactics.component(self.start if start is None else start,self.free,
                                 self.map["edges"] if edges is None else edges,self.width,forbidden)

    def test_corporal_is_the_friendly_arrival_spawn(self):
        units=self.map["units"]
        corporal=units[self.map["corporal"]]
        self.assertEqual(corporal[3],0)
        self.assertEqual(tuple(corporal[:2]),self.start)
        friends={tuple(row[:2]) for row in units if not row[3]}
        self.assertEqual(len(friends),4)
        self.assertEqual(self.map["escortArmor"],["Mantis","Bulwark","Relay"])
        self.assertIn(self.exit,self.reachable(forbidden=friends-{self.start}))
        for marine in friends:
            self.assertGreater(len(self.reachable(marine,friends-{marine})),1)

    def test_cells_fallback_to_real_floor_and_touching_a_thin_wall_is_not_a_move(self):
        deck=self.world["deck"]
        for p in self.free:
            x,z=self.point(p)
            self.assertTrue(any(L<=x<=R and F<=z<=N for L,F,R,N in deck))
        # These endpoints are clear and have floor, but the path clips a 2 cm
        # wall right between grid centers. It must not be rasterized away.
        demo={"deck":[[-3,-3,3,3]],"solids":[[.71,0,-.58,.73,1.8,.58]],
              "route":{"arrival":[-1.5,0,0],"extraction":[3,0],"gates":[]}}
        m=tactics.compile_grid(demo,squad_size=1)
        w=m["width"]
        a,b=2+2*w,3+2*w
        self.assertEqual(m["tiles"][a]+m["tiles"][b],"..")
        self.assertTrue(m["edges"][a]&2 and m["edges"][b]&8)
        self.assertTrue(m["sightEdges"][a]&2 and m["sightEdges"][b]&8)
        demo["solids"][0][4]=.82
        low=tactics.compile_grid(demo,squad_size=1)
        self.assertEqual(low["edges"],m["edges"])
        self.assertFalse(low["sightEdges"][a]&2 or low["sightEdges"][b]&8)
        # A hole narrower than a single cell, without a solid, still
        # prevents walking to a neighbouring tile with support.
        demo["solids"]=[]
        demo["deck"]=[[-3,-3,.58,3],[.75,-3,3,3]]
        with self.assertRaisesRegex(ValueError,"No reachable tactics tile"):
            tactics.compile_grid(demo,squad_size=1)

    def test_silhouette_has_two_mandatory_switchbacks_and_only_one_bridge(self):
        self.assertEqual(self.map["levels"],1)
        self.assertNotIn("L",self.map["tiles"])  # Real lift is the destination at deck level.
        self.assertIn(self.exit,self.reachable())
        for (middle,_),(_,F,_,N) in zip(self.world["route"]["turns"],self.world["deck"][-2:]):
            column=min(range(self.width),key=lambda x:abs(self.point((x,0))[0]-middle))
            turn={p for p in self.free if p[0]==column and F<=self.point(p)[1]<=N}
            self.assertGreater(len(turn),2)
            self.assertNotIn(self.exit,self.reachable(forbidden=turn))
        L,F,R,N=self.world["bridge"]
        z=min(range(self.map["height"]),key=lambda z:abs(self.point((0,z))[1]-(F+N)/2))
        bridge={p for p in self.free if p[1]==z and L<=self.point(p)[0]<=R}
        self.assertGreaterEqual(len(bridge),2)
        self.assertNotIn(self.exit,self.reachable(forbidden=bridge))
        # Both sides of the actual span are pits, not walkable gray tiles.
        for x in (L-2,R+2):
            c=min(range(self.width),key=lambda k:abs(self.point((k,0))[0]-x))
            self.assertEqual(self.tile((c,z))," ")

    def test_each_turn_has_shelter_along_its_length(self):
        # A full six-step advance along a landing should pass at least one
        # low barrier or sight blocker inside the room, excluding hull walls.
        for left,far,right,near in self.world["deck"][-2:]:
            columns=[]
            for x in range(self.width):
                if not left+tactics.UNIT_RADIUS < self.point((x,0))[0] < right-tactics.UNIT_RADIUS:
                    continue
                columns.append(any(self.tile((x,z)) in "C#" for z in range(self.map["height"])
                                   if far+tactics.UNIT_RADIUS < self.point((x,z))[1] < near-tactics.UNIT_RADIUS))
            for start in range(len(columns)-5):
                self.assertTrue(any(columns[start:start+6]), (left,far,start))

    def test_both_intake_arms_survive_the_grid(self):
        plan=json.loads(cold_return.PLAN.read_text())
        route=plan["bypass"]
        nearest=lambda p:min(self.free,key=lambda c:math.dist(self.point(c),p))
        split,rejoin=map(nearest,(route["split"],route["rejoin"]))
        divider=self.point(split)[0]
        barriers=[]
        for i,at in enumerate(route["arms"]):
            _,row=nearest(at)
            z=self.point((0,row))[1]
            L,F,R,N=next(r for r in self.world["deck"] if r[0]<=at[0]<=r[2] and r[1]<=z<=r[3])
            walls={p for p in self.free if p[1]==row and L<=self.point(p)[0]<=R
                   and (self.point(p)[0]<divider if i==0 else self.point(p)[0]>divider)}
            self.assertTrue(walls)
            self.assertIn(rejoin,self.reachable(start=split,forbidden=walls))
            barriers.append(walls)
        self.assertNotIn(rejoin,self.reachable(start=split,forbidden=set.union(*barriers)))

    def test_pressure_lock_closes_only_the_direct_path(self):
        door=self.world["door"]
        self.assertTrue(door["closed"])
        self.assertEqual((door["minX"],door["maxX"],door["z"]),(-6.75,-3.75,-8))
        checkpoint=tuple(self.map["destinations"][0][:2])
        self.assertEqual(self.point(checkpoint),(-3,-12))
        moves=self.map["edges"].copy()
        shots=self.map["sightEdges"]
        crossings=[]
        for x,z,p,q in self.map["doorEdges"]:
            self.assertEqual((p,q),(x,z+1))
            self.assertEqual((self.point((x,z))[1],self.point((p,q))[1]),(-9,-7.5))
            crossings.append(self.point((x,z))[0])
            self.assertFalse((moves[z*self.width+x] | shots[z*self.width+x]) & 4)
            self.assertFalse((moves[q*self.width+p] | shots[q*self.width+p]) & 1)
            moves[z*self.width+x]|=4
            moves[q*self.width+p]|=1
        self.assertEqual(crossings,[-6,-4.5])
        far_row=self.map["doorEdges"][0][1]
        left,_,right,_=next(r for r in self.world["deck"] if r[0]<door["minX"]<r[2] and r[1]<door["z"]<r[3])
        # Each crossing can reach Intake with the other crossings blocked.
        regular_crossings=[(x,far_row) for x in range(self.width)
                           if left<=self.point((x,far_row))[0]<=right and not moves[far_row*self.width+x] & 4]
        self.assertEqual([self.point(c) for c in regular_crossings],[(0,-9),(7.5,-9),(9,-9)])
        service,*freight=regular_crossings
        self.assertIn(checkpoint,self.reachable(edges=moves,forbidden=set(freight)))
        self.assertIn(checkpoint,self.reachable(edges=moves,forbidden={service}))
        self.assertNotIn(checkpoint,self.reachable(edges=moves,forbidden=set(regular_crossings)))
        self.assertIn(checkpoint,self.reachable(forbidden=set(regular_crossings)))

    def test_pressure_lock_return_and_cover_cut_distinct_sightlines(self):
        def cell(x,z):
            return tuple(round((p-base)/tactics.CELL) for p,base in zip((x,z),self.map["origin"]))

        def masks(x,z):
            a,b=cell(x,z)
            at=b*self.width+a
            return self.map["edges"][at],self.map["sightEdges"][at]

        self.assertEqual(self.tile(cell(-6,-4.5)),"C")  # Approach bench
        self.assertEqual(self.tile(cell(-7.5,-10.5)),"C")  # Freight past the sill
        self.assertEqual(self.tile(cell(1.5,-9)),"#")  # Service isolator
        for corner in [(-6,-6),(-7.5,-12)]:
            moves,shots=masks(*corner)
            self.assertTrue(moves & 4)
            self.assertFalse(shots & 4)
        # The return runs continuously alongside the service passage.
        for z in (-7.5,-9,-10.5):
            self.assertTrue(masks(0,z)[1] & 8)
            self.assertTrue(masks(7.5,z)[1] & 8)

        for cover,tile in [((1.5,7.5),"#"),((-1.5,4.5),"C"),((1.5,1.5),"C"),((7.5,-6),"C")]:
            self.assertEqual(self.tile(cell(*cover)),tile)
        moves,shots=masks(7.5,-7.5)
        self.assertTrue(moves & 4)
        self.assertFalse(shots & 4)

    def test_gate_planes_are_required_and_destinations_cross_in_source_order(self):
        m=self.map
        self.assertTrue(m["requireExtraction"])
        self.assertEqual(m["destinations"][-1],m["exit"])
        self.assertEqual(len(set(map(tuple,m["destinations"]))),len(m["destinations"]))
        self.assertEqual(len(m["destinations"]),len(self.world["route"]["gates"]))
        next_=self.start
        for g,checkpoint in zip(self.world["route"]["gates"],m["destinations"]):
            x,z,nx,nz,half,*_=g
            dest=tuple(checkpoint[:2])
            dx,dz=(p-q for p,q in zip(self.point(dest),(x,z)))
            self.assertGreaterEqual(dx*nx+dz*nz,tactics.UNIT_RADIUS)
            self.assertLessEqual(abs(dx*nz-dz*nx),half-tactics.UNIT_RADIUS)
            self.assertIn(dest,self.reachable(start=next_))
            walls=m["edges"].copy()
            blocked=0
            for i,j in self.free:
                a=self.point((i,j))
                da=(a[0]-x)*nx+(a[1]-z)*nz
                for direction,(u,v) in enumerate(tactics.DIRECTIONS):
                    b=self.point((i+u,j+v))
                    db=(b[0]-x)*nx+(b[1]-z)*nz
                    # Build a symmetric finite plane barrier, not a wall
                    # through parallel legs at the same world coordinate.
                    if (da<0<=db or db<0<=da) and not walls[j*self.width+i] & (1<<direction):
                        f=-da/(db-da)
                        across=(a[0]+(b[0]-a[0])*f-x)*nz-(a[1]+(b[1]-a[1])*f-z)*nx
                        if abs(across)<=half:
                            walls[j*self.width+i]|=1<<direction
                            walls[(j+v)*self.width+i+u]|=1<<((direction+2)%4)
                            blocked+=1
            self.assertGreater(blocked,0)
            self.assertNotIn(dest,self.reachable(start=next_,edges=walls))
            next_=dest

    def test_actual_spawn_sites_and_cover_survive_without_melee_teleports(self):
        m=self.map
        enemies=[u[:3] for u in m["units"] if u[3]]
        self.assertEqual(enemies,[c for group in m["encounters"] for c in group])
        self.assertEqual(len({tuple(u[:3]) for u in m["units"]}),16)
        reached=self.reachable()
        self.assertTrue(all(tuple(u[:2]) in reached for u in m["units"]))
        self.assertTrue(all(tuple(u[:2]) in reached for group in m["encounters"] for u in group))
        self.assertTrue(all(len(group)==3 for group in m["encounters"]))
        self.assertLessEqual(math.dist(self.point(self.start),self.world["route"]["arrival"][:2]),tactics.CELL)
        self.assertLessEqual(math.dist(self.point(self.exit),self.world["route"]["extraction"]),tactics.CELL)
        for group,g in zip(m["encounters"],self.world["route"]["gates"]):
            points=list(zip(g[5::2],g[6::2]))
            self.assertTrue(all(min(math.dist(self.point(c),p) for c in group)<=tactics.CELL for p in points))
        self.assertGreater(m["tiles"].count("C"),100)
        self.assertGreater(len(reached),500)
        self.assertEqual(tactics.compile_grid(self.world),m)  # deterministic stage bytes
        for mask in ("edges","sightEdges"):
            self.assertEqual(len(m[mask]),len(m["tiles"]))
            for z in range(m["height"]):
                for x in range(self.width):
                    bits=m[mask][z*self.width+x]
                    for i,(dx,dz) in enumerate(tactics.DIRECTIONS):
                        a,b=x+dx,z+dz
                        if 0<=a<self.width and 0<=b<m["height"]:
                            peer=m[mask][b*self.width+a]
                            self.assertEqual(bool(bits&(1<<i)),bool(peer&(1<<((i+2)%4))))


if __name__=="__main__": unittest.main()
