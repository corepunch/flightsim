"""Small transfer fixtures for the real offline solver, no game compile/launch."""
from base64 import b64decode
import hashlib
import json
from pathlib import Path
import tempfile
import sys
import unittest

from PIL import Image

GAME=Path(__file__).resolve().parents[1]
sys.path.insert(0,str(GAME/"tools"))
import cold_return_radiosity as gi
import cold_return
from cold_return_props import VERTEX, shadow_meshes


class ColdReturnRadiosity(unittest.TestCase):
    def test_contact_light_respects_nearby_geometry(self):
        point=(0,0,0)
        up=(0,1,0)
        shelf=gi.Visibility([((-.5,.1,-.5),(.5,.2,.5))])
        high_shelf=gi.Visibility([((-.5,.7,-.5),(.5,.8,.5))])
        self.assertAlmostEqual(gi.contact_light(point,up,gi.Visibility([])),gi.AMBIENT)
        self.assertLess(gi.contact_light(point,up,shelf),gi.AMBIENT*.3)
        self.assertAlmostEqual(gi.contact_light(point,up,high_shelf),gi.AMBIENT)

    def test_wheel_casts_a_shadow_but_light_travels_between_spokes(self):
        valve={"props":[{"solid":0,"model":"valve","turns":0,"base":0,"top":.848}],
               "solids":[[-.835,0,-.52,.835,.848,.52]]}
        scene=gi.Visibility([],meshes=shadow_meshes(valve))
        for x,z,open_gap in ((.41,0,False),(.25,0,False),(.23,.135,True)):
            self.assertEqual(scene.clear((x,.60,z),(x,2,z)),open_gap)
            self.assertEqual(scene.clear((x,2,z),(x,.60,z)),open_gap)
            self.assertTrue(scene.clear((x,1,z),(x,2,z)))

    def test_reflected_deck_color_is_baked_into_the_vertex_stream(self):
        level={"art":[["plate","box",-2,-.25,-2,2,0,2]],
               "props":[{"solid":0,"model":"freight","turns":0,"base":.12,"top":.9}],
               "solids":[[-.94,0,-.58,.94,.9,.58]],"emitters":[],"liveOnly":[],
               "spots":[[0,3,1,0,0,0,0xffffff,1800,7]]}
        with tempfile.TemporaryDirectory() as td:
            out=Path(td)
            def sample(albedo):
                Image.new("RGB",(8,8),albedo).save(out/"plate.png")
                bake=gi.bake(level,out,{"plate":"plate.png"})
                self.assertEqual(len(bake["charts"]),1)
                return list(VERTEX.iter_unpack(b64decode(level["propMeshes"][0]["vertices"])))
            dark=sample((0,0,0))
            red=sample((240,0,0))
            self.assertEqual(len(dark),len(red))
            self.assertTrue(any(r[-3]>d[-3]+.001 for d,r in zip(dark,red)))
            for d,r in zip(dark,red):
                self.assertEqual(d[:8],r[:8])
                # Highlight compression can scale both other channels down
                # together when red becomes the brightest channel.
                self.assertAlmostEqual(d[-2]*r[-1],d[-1]*r[-2],places=7)
                if max(r[-3:])<.32:
                    self.assertEqual(d[-2:],r[-2:])

    def test_transformer_lids_receive_ceiling_light_without_double_lighting(self):
        plan=json.loads(cold_return.PLAN.read_text())
        level=cold_return.expand(plan)
        buses={m["name"] for m in plan["machines"] if m["kind"]=="bus"}
        lamps=[(e["at"],gi.normalize(e["normal"]),(e["watts"],)*3,e["range"],e["cone"])
               for e in level["emitters"] if e["material"]==plan["materials"]["workLamp"]]
        empty=gi.Visibility([])
        covered=set()
        for machine in level["machines"]:
            if machine["name"] not in buses: continue
            x,y,z=machine["at"]
            top=(x,y+cold_return.BUS_LID_HEIGHT,z)
            with self.subTest(machine=machine["name"]):
                hits=[light for light in lamps if gi.point_irradiance(top,(0,1,0),[light],empty)[0]>0]
                self.assertTrue(hits)
                # A local work beam aims directly at a lid. The regular
                # ceiling beams aim at the deck and can overlap each other.
                local=[light for light in hits if gi.dot(light[1],gi.toward(light[0],top)[0])>1-1e-8]
                if local: self.assertEqual(len(hits),1)
                covered.add(bool(local))
        self.assertEqual(covered,{False,True})

    def test_work_lights_leave_room_for_local_colour_between_pools(self):
        level=cold_return.load()
        lamps=[e for e in level["emitters"] if e["material"]=="andromeda-lamp/work"]
        lights=[(e["at"],gi.normalize(e["normal"]),gi.scale(gi.normalize((1,1,1)),e["watts"]),
                 e["range"],e["cone"]) for e in lamps]
        empty=gi.Visibility([])
        def direct(x,z):
            return gi.point_irradiance((x,0,z),(0,1,0),lights,empty)[0]
        # Sample across the two widest bays without depending on lamp spacing.
        for left,far,right,near in sorted(level["deck"],key=lambda r:r[2]-r[0])[-2:]:
            with self.subTest(bay=left):
                samples=[direct(left+(right-left)*i/40,(far+near)/2) for i in range(1,40)]
                self.assertGreater(max(samples),.5)
                self.assertLess(max(samples),1.6)
                self.assertLess(min(samples),max(samples)*.45)

    def test_drum_sides_caps_and_cast_shadow(self):
        # A ray through the corner of the bounding square misses the cylinder.
        drum=[0,0,0,1,.6]
        visibility=gi.Visibility([], [drum])
        self.assertFalse(visibility.clear((0,-.1,0),(0,2,0)))
        self.assertTrue(visibility.clear((.5,-.1,.5),(.5,2,.5)))
        self.assertTrue(visibility.clear((-1,1.1,0),(1,1.1,0)))
        with tempfile.TemporaryDirectory() as td:
            out=Path(td)
            Image.new("RGB",(4,4),"white").save(out/"tile.png")
            level={"art":[["plate","box",-2,-.25,-1,2,0,1],["plate","drum",*drum]],
                   "emitters":[],"liveOnly":[],"spots":[[1.6,2,0,0,0,0,0xffffff,900,6]]}
            baked=gi.bake(level,out,{"plate":"tile.png"})
            floor,sides=baked["charts"]
            self.assertEqual(len(sides),gi.DRUM_SIDES+2)
            with Image.open(out/baked["atlas"]) as atlas:
                def sample(chart,s=.5):
                    u,v,U,V=chart
                    return atlas.getpixel((int(atlas.width*(u+s*(U-u))),int(atlas.height*(v+V)/2)))[0]
                self.assertGreater(sample(sides[0]),sample(sides[gi.DRUM_SIDES//2]))
                self.assertGreater(sample(sides[-2]),sample(sides[-1]))
                self.assertGreater(sample(floor[2],.75),sample(floor[2],.25)*3)

    def test_light_index_preserves_overlapping_pools_across_cell_boundaries(self):
        lights=[((x,3,0),(0,-1,0),(100,80,40),9,.3) for x in (-5.1,1.5,6)]
        index=gi.Buckets()
        for light in lights: index.add_light(light)
        for x in (-5.2,-.1,0,5.1,11):
            point=(x,0,0)
            def sample(sources):
                return gi.point_irradiance(point,(0,1,0),sources,gi.Visibility([]))
            self.assertEqual(sample(index.cells[index.cell(point)]),sample(lights))

    def test_lightmap_preserves_linear_intensity_above_one(self):
        with tempfile.TemporaryDirectory() as td:
            out=Path(td)
            Image.new("RGB",(4,4),"white").save(out/"lamp.png")
            level={"art":[["plate","box",-.4,-.1,-.4,.4,0,.4]],"spots":[],"liveOnly":[]}
            values=[]
            for watts in (0,12,24):
                level["emitters"]=[{"material":"lamp","at":[0,1,0],"normal":[0,-1,0],"watts":watts,"range":6}]
                baked=gi.bake(level,out,{"plate":"lamp.png","lamp-emit":"lamp.png"})
                u,v,_,_=baked["charts"][0][2]
                with Image.open(out/baked["atlas"]) as atlas:
                    pixel=atlas.getpixel((int(atlas.width*u),int(atlas.height*v)))
                    values.append(pixel[0]*baked["range"]/255)
            dark,lit,bright=values
            self.assertGreater(lit,1)
            self.assertAlmostEqual(bright-dark,2*(lit-dark),delta=.04)

    def test_direct_is_directional_and_requires_visibility(self):
        p=(0.,0.,0.)
        upward=(0.,1.,0.)
        emit=((0,2,0),(0,-1,0),(10,4,1),6,0)
        empty=gi.Visibility([])
        self.assertGreater(gi.point_irradiance(p,upward,[emit],empty)[0],1)
        self.assertEqual(gi.point_irradiance(p,(0,-1,0),[emit],empty),gi.ZERO)
        reversed_emitter=(emit[0],(0,1,0),*emit[2:])
        self.assertEqual(gi.point_irradiance(p,upward,[reversed_emitter],empty),gi.ZERO)
        wall=gi.Visibility([((-.6,.85,-.6),(.6,1.1,.6))])
        self.assertEqual(gi.point_irradiance(p,upward,[emit],wall),gi.ZERO)

    def test_diffuse_bounce_is_directional_occluded_and_energy_bounded(self):
        p=(0.,0.,0.); up=(0,1,0)
        loc=(2,2,0); incoming=(0,-1,0)
        emitted=(1,.42,.13)
        empty=gi.Visibility([])
        patch=(loc,incoming,emitted,3.8)
        out=gi.bounce_irradiance(p,up,[patch],empty)
        self.assertGreater(out[0],out[1])
        self.assertGreater(out[1],out[2])
        self.assertGreater(out[2],0)
        self.assertEqual(gi.bounce_irradiance(p,up,[(loc,(0,1,0),emitted,3.8)],empty),gi.ZERO)
        wall=gi.Visibility([((.5,.4,-.8),(1.6,1.6,.8))])
        self.assertEqual(gi.bounce_irradiance(p,up,[patch],wall),gi.ZERO)
        overfull=gi.bounce_irradiance(p,up,[patch]*20,empty)
        self.assertTrue(all(v<=.90*c+1e-8 for v,c in zip(overfull,emitted)))

    def test_an_actual_receiver_atlas_has_reproducible_indirect_energy(self):
        with tempfile.TemporaryDirectory() as td:
            out=Path(td)
            Image.new("RGB",(8,8),(173,153,131)).save(out/"albedo.png")
            materials={"plate":"albedo.png"}
            level={"art":[["plate","box",-2,-.3,-1,2,0,1],
                          ["plate","box",-2,-.3,-1.2,2,3,-1]],
                   "emitters":[],"liveOnly":[],
                   "spots":[[0,2,0,0,0,0,0xffcf96,1570,6]]}
            a=gi.bake(level,out,materials)
            hash1=hashlib.sha256((out/"cold-return-lightmap.png").read_bytes()).digest()
            b=gi.bake(level,out,materials)
            self.assertEqual(a,b)
            self.assertEqual(hash1,hashlib.sha256((out/"cold-return-lightmap.png").read_bytes()).digest())
            self.assertGreater(a["patches"],0)
            self.assertGreater(a["bounceMean"],0)
            self.assertGreater(a["directMean"],a["bounceMean"])
            self.assertEqual([len(s) for s in a["charts"]],[6,6])
            self.assertTrue(all(0<=v<=1 for charts in a["charts"] for row in charts for v in row))


if __name__=="__main__": unittest.main()
