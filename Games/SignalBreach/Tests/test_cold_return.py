"""Headless layout and game-rules contracts for the local Cold Return deck."""
import json
from pathlib import Path
import math
import re
import sys
import unittest

GAME = Path(__file__).resolve().parents[1]
sys.path.insert(0,str(GAME/"Tools"))
import cold_return

plan=json.loads(cold_return.PLAN.read_text())
world=cold_return.expand(plan)
rules=(GAME/"Game/BreachRules.m").read_text()
header=(GAME/"Game/BreachRules.h").read_text()
titan=float(re.search(r'\[BreachTitanKind\] = \{"[^"]+", ([\d.]+)f',rules)[1])


def blocked(a,b,radius):
    # The checked solids are the same six coordinates consumed by BreachCollision;
    # all actor and weapon tests slice at .18m, excluding the reference floor.
    for x,y,z,X,Y,Z in world["solids"]:
        if not y <= .18 <= Y: continue
        enter,leave=0,1
        for p,q,lo,hi in zip(a,b,(x-radius,z-radius),(X+radius,Z+radius)):
            if abs(q-p)<1e-8:
                if not lo<=p<=hi: break
            else:
                u,v=(lo-p)/(q-p),(hi-p)/(q-p)
                enter,leave=max(enter,min(u,v)),min(leave,max(u,v))
                if enter>leave: break
        else: return True
    return False


def walk(points,radius):
    return not any(blocked(a,b,radius) for a,b in zip(points,points[1:]))


def inside(p, deck=None):
    return any(L<p[0]<R and F<p[1]<N for L,F,R,N in (world["deck"] if deck is None else deck))


def nav_corners(radius):
    points=[]
    d=radius+.28
    for i in world["navBoxes"]:
        x,y,z,X,Y,Z=world["solids"][i]
        if not y<=.18<=Y: continue
        for p in ((u,v) for u in (x-d,X+d) for v in (z-d,Z+d)):
            if (inside(p) and not blocked(p,p,radius)
                and not any(math.dist(p,q)<.001 for q in points)):
                points.append(p)
    return points


def reachable(start,goal,radius):
    points=[start,goal,*nav_corners(radius)]
    todo,visited=[0],{0}
    while todo:
        i=todo.pop()
        for j,q in enumerate(points):
            if j in visited or blocked(points[i],q,radius): continue
            if j==1: return True
            todo.append(j);visited.add(j)
    return False


class ColdReturn(unittest.TestCase):
    def test_native_four_sector_contract(self):
        scale=float(re.search(r'#define BreachGridMeters ([.\d]+)f',header)[1])
        def define(name):
            return float(re.search(fr'#define {name} \(?([-.\d]+)',rules)[1])
        def starts(name):
            return float(re.search(fr'#define {name} \(?([-.\d]+)',header)[1])
        self.assertEqual(plan["arrival"],[starts("BreachStartX"),starts("BreachStartZ")])
        ends=[int(x) for x in re.findall(r'(?:SpillwayExit|PumpExit|FoundryExit|LiftExit) = (-?\d+)',rules)]
        section=rules.split("const BreachSector BreachSectors",1)[1].split("};",1)[0]
        for i,row in enumerate(section.splitlines()[1:]):
            a,b,z=plan["sectors"][i]["gate"]
            self.assertEqual([a,b,z],[scale*define(f"Gate{i}Left"),scale*define(f"Gate{i}Right"),scale*ends[i]])
            spawns=[[float(v.rstrip("f")) for v in pair] for pair in re.findall(r'\{(-?[\d.]+f?),\s*(-?[\d.]+f?)\}',row)]
            self.assertEqual(spawns,plan["sectors"][i]["spawns"])
        self.assertLess(plan["extraction"][1],plan["sectors"][-1]["gate"][2]-.48)

    def test_hull_replaces_the_rectangular_slab_and_requires_turns(self):
        deck=world["deck"]
        widths=[R-L for L,F,R,N in deck]
        self.assertLessEqual(min(widths),6)
        self.assertGreaterEqual(sum(w>18 for w in widths),3)
        self.assertGreater(max(L for L,F,R,N in deck),min(R for L,F,R,N in deck))
        self.assertTrue(blocked(plan["arrival"],plan["extraction"],.48))
        gates=[((a+b)*.5,z) for a,b,z in (s["gate"] for s in plan["sectors"])]
        self.assertGreaterEqual(sum(blocked(a,b,titan) for a,b in zip(gates,gates[1:])),2)
        floor=[r[2:] for r in world["art"] if r[:2]==[plan["materials"]["floor"],"box"]]
        for x,y,z,X,Y,Z in floor:
            self.assertTrue(any(L<=x<X<=R and F<=z<Z<=N for L,F,R,N in deck))
        for near,far in zip(deck,deck[1:]):
            L,F,R,_=near; l,_,r,_=far
            # The exact shared opening is broad enough for the largest actor,
            # and the floor ledges outside it really have a blocking return.
            self.assertGreater(min(R,r)-max(L,l),2*titan)
            for x,X in ((L,l),(r,R),(l,L),(R,r)):
                if X-x>.45:
                    m=(x+X)*.5
                    self.assertTrue(blocked((m,F+.43),(m,F-.43),0))
        cap=4*int(re.search(r"BreachObstacleCount = (\d+)",header)[1])
        self.assertTrue(all(0<len(nav_corners(r))<cap for r in (.48,.58,.73,titan)))

    def test_arrival_spawns_gates_and_final_trigger_are_reachable(self):
        p=plan["arrival"]
        self.assertFalse(blocked(p,p,titan))
        for sector in plan["sectors"]:
            a,b,z=sector["gate"]
            q=((a+b)/2,z+.5)
            r=(q[0],z-0.8)
            self.assertTrue(reachable(p,q,titan),sector["name"])
            self.assertTrue(walk([q,r],titan),sector["name"])
            for spawn in sector["spawns"]:
                self.assertFalse(blocked(spawn,spawn,titan),spawn)
                self.assertTrue(reachable(spawn,q,titan),spawn)
            p=r
        self.assertTrue(reachable(p,plan["extraction"],.48))

    def test_bypass_has_two_open_arms_and_an_occluded_middle(self):
        route=plan["bypass"]; a,b=route["split"],route["rejoin"]
        self.assertTrue(blocked(a,b,titan))
        x,z=route["arms"][0]
        self.assertTrue(walk([a,(x,a[1]),(x,z),(x,b[1]),b],titan))
        self.assertTrue(walk([a,*route["warmTurns"],b],titan))
        self.assertTrue(blocked(route["warmTurns"][0],route["warmTurns"][-2],titan))
        self.assertGreater(route["arms"][1][0],a[0])  # right-pointing intake sign

    def test_sign_leads_to_warm_bypass_and_cover_blocks_crossfire(self):
        warm,=filter(lambda p:p["warm"],plan["passages"])
        cool,=filter(lambda p:not p["warm"],plan["passages"])
        sign,=filter(lambda r:r[0]=="intake",world["signs"])
        self.assertGreater(sign[3],warm["interval"][1])  # the arrow is visible before the fork
        self.assertLess(sign[1],warm["opening"][0])     # and points toward the right-hand corridor
        self.assertGreater(len(warm["ribs"]),2)
        self.assertGreater(len(cool["ribs"]),2)
        for passage,hue in ((warm,0xffa564),(cool,0x7dc7ff)):
            left,right=passage["opening"]
            loads=[s for s in world["spots"] if left<s[0]<right and s[2] in passage["ribs"]]
            self.assertEqual(len(loads),len(passage["ribs"]))
            self.assertTrue(all(s[6]==hue and abs(s[0]-s[3])>=1.8 and s[2]>s[5] for s in loads))
        # The rejoin shelter blocks fire down one diagonal but permits a
        # radius-checked flank on either arm of the intake.
        attacker=(-4.4,-27.46)
        refuge=(.5,-27.46)
        self.assertTrue(blocked(attacker,refuge,0))
        self.assertFalse(blocked(refuge,refuge,.48))
        for x,z in plan["bypass"]["arms"]:
            self.assertTrue(reachable((x,z),refuge,.48))
        exit_z=plan["sectors"][-1]["gate"][2]
        pool=[s for s in world["spots"] if s[2]<exit_z<s[5] and s[7]>=1500]
        self.assertEqual(len(pool),2)
        shadow_lights=[world["spots"][i] for i in world["shadowSpots"]]
        self.assertEqual(len(shadow_lights),2)
        self.assertEqual({s[6] for s in shadow_lights},{0xffa564,0x7dc7ff})

    def test_canopies_leave_camera_lane_and_core_emitters_fit_the_reactor(self):
        warm,=filter(lambda p:p["warm"],plan["passages"])
        a,b=warm["opening"]; far,near=warm["interval"]
        left,right=[],[]
        for row in world["art"]:
            if row[:2]!=[plan["materials"]["bulkhead"],"box"]: continue
            _,_,x,y,z,X,Y,Z=row
            if far<=z<Z<=near and y>2.5 and Z-z>.8:
                (left if (x+X)/2<(a+b)/2 else right).append((x,X))
        self.assertGreaterEqual(len(left),2)
        self.assertGreaterEqual(len(right),2)
        self.assertGreater(min(x for x,_ in right)-max(X for _,X in left),titan*2)
        self.assertTrue(all(c[1]<2.5 or c[2]>near or c[5]<far for c in world["solids"]))
        a,z,A,Z=next(k["rect"] for k in plan["blocks"] if k.get("reactor"))
        slots=[r for r in world["art"] if r[:2]==[plan["materials"]["reactorSlot"],"yawFit"]]
        self.assertGreaterEqual(len(slots),40)
        self.assertGreaterEqual(len({round(r[3],2) for r in slots}),4)
        for _,_,x,y,t,w,h,d,angle in slots:
            for u in (-w/2,w/2):
                for v in (-d/2,d/2):
                    self.assertGreater(x+u*math.cos(angle)+v*math.sin(angle),a)
                    self.assertLess(x+u*math.cos(angle)+v*math.sin(angle),A)
                    self.assertGreater(t-u*math.sin(angle)+v*math.cos(angle),z)
                    self.assertLess(t-u*math.sin(angle)+v*math.cos(angle),Z)

    def test_art_envelope_signs_and_grate_voids(self):
        self.assertLess(len(world["art"]),768)
        self.assertGreater(max(row[5] for row in world["art"] if row[1]=="drum"),3)
        self.assertEqual(len(world["signs"]),4)
        for id_,_,_,_,width,h in world["signs"]:
            self.assertTrue((GAME/"Environment/ColdReturn/Signage"/(id_+".png")).is_file())
            self.assertLess(4,width/h)
        for x,z,X,Z in plan["grates"]:
            x=(x+X)/2
            deck=[row for row in world["art"] if row[:2]==[plan["materials"]["floor"],"box"]]
            self.assertFalse(any(row[2]<x<row[5] and row[4]<(z+Z)/2<row[7] for row in deck))
            bars=[row for row in world["art"] if row[:2]==[plan["materials"]["grate"],"box"]
                  and row[2]<x<row[5] and z<row[4]<Z]
            self.assertLess(sum(row[7]-row[4] for row in bars),.4*(Z-z))
            self.assertGreater(len(bars),3)


if __name__=="__main__": unittest.main()
