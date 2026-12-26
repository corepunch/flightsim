"""Small geometry, coverage and light checks for the campaign hull."""
from math import hypot
from pathlib import Path
import sys
import unittest

sys.path.insert(0, str(Path(__file__).resolve().parents[1] / "tools"))
from build_campaign import CELL, geometry, plans
from campaign_lighting import deck_visibility, light_field
from campaign_shell import hull, interior, interior_cells, perimeter, surfaces
from enemy_mesh import dot, sub


class CampaignShell(unittest.TestCase):
    def test_outer_loop_preserves_an_interior_wall_and_a_shaft(self):
        shell, loop = perimeter(["#####","#...#","#.#~#","#...#","#####"])
        self.assertEqual(len(shell),16)
        self.assertEqual(len(loop),12)
        self.assertNotIn((2,2),shell)
        self.assertNotIn((3,2),shell)
        with self.assertRaisesRegex(ValueError,"diagonal"):
            perimeter([". "," ."])

    def test_straight_panels_and_tangent_quarter_turns(self):
        def direction(a,b):
            x,_,z = sub(b,a)
            length = hypot(x,z)
            return x/length,z/length

        for mission in plans():
            plan = geometry(mission)
            grid = plan["tactics"]
            skins = [a for role,a,_ in hull(mission,grid) if role.startswith("hull/")]
            turns = 0
            for left,right in zip(skins,skins[1:]+skins[:1]):
                self.assertEqual(left[-1],right[0])
                u,v = direction(*left[:2])
                x,z = direction(*left[1:])
                a,b = direction(*right[:2])
                if abs(u*z-v*x)<1e-6:
                    self.assertAlmostEqual(x*z,0)
                    continue
                # Each authored corner has two tangent 45-degree spans.
                turns += 1
                self.assertAlmostEqual(u*z-v*x,2**-.5)
                self.assertAlmostEqual(x*a+z*b,1)
            self.assertEqual(turns,2*len(mission.get("roundCorners",[])))
            self.assertLessEqual(turns,4)
            for role,a,b in surfaces(mission,plan):
                for i in (0,1):
                    self.assertGreater(dot(sub(a[i+1],a[i]),sub(b[i+1],b[i])),0,role)
            # Sample at the runtime subdivision rate. A unit's centre must
            # retain a clear radius even at convex tips beside the exit.
            ox,oz = grid["origin"]
            for a,b,c in skins:
                for k in range(8):
                    t = k/8
                    x,_,z = [(1-t)**2*u+2*t*(1-t)*v+t*t*w for u,v,w in zip(a,b,c)]
                    i,j = round((x-ox)/CELL),round((z-oz)/CELL)
                    if 0<=i<grid["width"] and 0<=j<grid["height"] and mission["rows"][j][i] not in "# ~":
                        self.assertGreater(hypot(x-ox-i*CELL,z-oz-j*CELL),.58,mission["title"])

    def test_interior_uses_real_blockers_and_keeps_its_opening(self):
        for mission in plans():
            if "interior" not in mission:
                continue
            feature = mission["interior"]
            x,z = feature["x"],feature["z"]
            plan = geometry(mission)
            g = plan["tactics"]
            self.assertEqual(g["tiles"][z*g["width"]+x], ".")
            cells = interior_cells(mission)
            marker = "C" if feature["kind"]=="cover" else "#"
            for i,j in cells:
                self.assertEqual(g["tiles"][j*g["width"]+i], marker)
            ox,oz = g["origin"]
            touched = set()
            for _,a,b in interior(mission,g):
                for i in range(9):
                    t = i/8
                    for rail in (a,b):
                        px,h,pz = [(1-t)**2*u+2*t*(1-t)*v+t*t*w for u,v,w in zip(*rail)]
                        if h<.90:
                            touched.add((round((px-ox)/CELL),round((pz-oz)/CELL)))
                        if marker=="C":
                            self.assertLessEqual(h,.84+1e-6)
            self.assertEqual(touched,cells)
            rows = mission["rows"].copy()
            i,j = min(cells)
            rows[j] = rows[j][:i]+"."+rows[j][i+1:]
            with self.assertRaisesRegex(ValueError,"footprint"):
                geometry(dict(mission,rows=rows))

    def test_rotated_arch_requires_both_approaches(self):
        example = dict(title="fixture",rows=["...",".#.","...",".#.","..."],
                       interior=dict(kind="arch",x=1,z=2,turns=1))
        self.assertEqual(interior_cells(example),{(1,1),(1,3)})
        example["rows"][2] = "..C"
        with self.assertRaisesRegex(ValueError,"approaches"):
            interior_cells(example)

    def test_shadow_only_between_lamp_and_equipment(self):
        blocker = [(1,-.5,2,.5,1.8)]
        self.assertAlmostEqual(deck_visibility(0,0,4,3,0,blocker),.1)
        self.assertEqual(deck_visibility(0,1,4,3,1,blocker),1)
        self.assertEqual(deck_visibility(0,0,4,3,0,[(1,-.5,2,.5,.5)]),1)

    def test_light_color_and_contact_shadow(self):
        mission = next(m for m in plans() if "D" in "".join(m["rows"]))
        plan = geometry(mission)
        field = light_field(mission,plan)
        for spot in plan["spots"][:3:2]:
            r,_,b = field(spot[3:6], (0,1,0))
            self.assertGreater(b if spot is plan["spots"][0] else r, 2)
            self.assertEqual(b>r, spot is plan["spots"][0])
        prop = plan["props"][0]
        a,_,z,b,_,Z = plan["solids"][prop["solid"]]
        point = ((a+b)/2,0,(z+Z)/2)
        clear = light_field(mission,dict(plan,props=[]))
        self.assertLess(sum(field(point,(0,1,0))),sum(clear(point,(0,1,0)))*.5)
