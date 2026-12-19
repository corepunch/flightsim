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


def reachable(start,goal,radius):
    left,far,right,near=plan["bounds"]
    points=[start,goal]
    d=radius+.28
    for x,y,z,X,Y,Z in world["solids"]:
        if not y<=.18<=Y: continue
        for p in ((u,v) for u in (x-d,X+d) for v in (z-d,Z+d)):
            if left<p[0]<right and far<p[1]<near and not blocked(p,p,radius): points.append(p)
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

    def test_arrival_spawns_gates_and_final_trigger_are_reachable(self):
        p=plan["arrival"]
        self.assertFalse(blocked(p,p,titan))
        for sector in plan["sectors"]:
            a,b,z=sector["gate"]
            q=((a+b)/2,z+.5)
            r=(q[0],z-1.6)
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
        for x,z in route["arms"]:
            self.assertTrue(walk([a,(x,a[1]),(x,z),(x,b[1]),b],titan),x)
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
        attacker=(-4.4,-29.4)
        refuge=(.5,-29.4)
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
