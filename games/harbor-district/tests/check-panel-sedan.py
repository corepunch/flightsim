#!/usr/bin/env python3
"""Verify the shipped sedan, its continuous body panels and open cabin."""
import importlib.util
import json
import math
from pathlib import Path
import sys
import tempfile
import unittest

from PIL import Image

ROOT = Path(__file__).resolve().parents[1]
sys.path.insert(0,str(ROOT/"tools/vehicles"))
from panelcar import box_asset as cooker, layout, vectors
from panelcar.box import belt_lift, car
from panelcar.box_paint import Paint, TILES
import panel_car_wheels
atlas_module = importlib.util.spec_from_file_location("atlas_cooker",ROOT/"tools/vehicles/cook-panel-car-atlas.py")
atlas_cooker = importlib.util.module_from_spec(atlas_module)
atlas_module.loader.exec_module(atlas_cooker)

def trace_x(parts, y, z):
    # Intersect YZ-projected triangles by barycentrics, like a ray fired in +X.
    hits = []
    for part in parts:
        pos,ind=part["positions"],part["indices"]
        for i in range(0,len(ind),3):
            p,q,r=(pos[j*3:j*3+3] for j in ind[i:i+3])
            a,b,c,d=q[1]-p[1],q[2]-p[2],r[1]-p[1],r[2]-p[2]
            det=a*d-b*c
            if abs(det)<1e-8:
                continue
            u=((y-p[1])*d-(z-p[2])*c)/det
            v=(a*(z-p[2])-b*(y-p[1]))/det
            if min(u,v)>=0 and u+v<=1:
                hits.append((p[0]+u*(q[0]-p[0])+v*(r[0]-p[0]),part["material"]))
    return sorted(hits)

def triples(values):
    return list(zip(values[0::3],values[1::3],values[2::3]))

class PanelSedan(unittest.TestCase):
    def check_shell(self,parts,style=layout.BodyStyle()):
        # Check the final quantized vertices across material and UV seams.
        normals, neighbors, moving = {}, {}, {}
        edges, panels = set(), set()
        flank = round(style.width/2,5)
        sides = set()
        for part in parts:
            points = triples(part["positions"])
            shading = triples(part["normals"])
            indices = part["indices"]
            self.assertEqual(len(shading),len(points))
            self.assertTrue(all(abs(vectors.dot(n,n)-1)<.0001 for n in shading))
            self.assertTrue(all(0<=i<len(points) for i in indices))
            self.assertTrue(all(math.isfinite(x) for x in part["positions"]))
            if part["material"] in ("underbody","engine"):
                # The muffler faces the tail and the radiator faces the nose.
                depth = list(zip((p[2] for p in points),part["uvs"][1::2]))
                self.assertGreater(min(depth)[1]-max(depth)[1],.98)
            if part["material"] in ("body","interior","engine","underbody","rubber","spare"):
                self.assertEqual(len(part["uvs"]),2*len(points))
                self.assertTrue(all(0<u<1 for u in part["uvs"]))
            else:
                self.assertNotIn("uvs",part)
            limit = part.get("shellIndexCount",0)
            last = 0
            for panel in part.get("panels",[]):
                name = panel["name"]
                panels.add(name)
                a,b = panel["start"],panel["end"]
                self.assertTrue(last<=a<b<=len(indices) and a%3==b%3==0)
                last = b
                if a<limit:
                    moving.setdefault(name,set()).update(points[i] for i in indices[a:min(b,limit)])
            for i,j,k in triples(indices[:limit]):
                a,b,c = (points[t] for t in (i,j,k))
                normal=vectors.cross(vectors.sub(b,a),vectors.sub(c,a))
                self.assertGreater(vectors.dot(normal,normal),0)
                if a[0]==b[0]==c[0] and abs(a[0])==flank:
                    # The rim of a wheel opening shares vertices with the
                    # door. A tilted corner creates a diagonal reflection.
                    sides.add(a[0])
                    for t in (i,j,k):
                        self.assertEqual(shading[t],(math.copysign(1,a[0]),0,0),points[t])
                for u,v in ((i,j),(j,k),(k,i)):
                    p,q=points[u],points[v]
                    self.assertNotEqual(p,q)
                    self.assertNotIn((p,q),edges)
                    edges.add((p,q))
                    neighbors.setdefault(p,set()).add(q)
                    self.assertEqual(normals.setdefault(p,shading[u]),shading[u])
        self.assertEqual(sides,{-flank,flank})
        for p,q in edges:
            self.assertIn((q,p),edges)
        reached=set()
        pending=[next(iter(neighbors))]
        while pending:
            p=pending.pop()
            if p not in reached:
                reached.add(p)
                pending.extend(neighbors[p]-reached)
        self.assertEqual(len(reached),len(neighbors))
        self.assertEqual(len(reached)-len(edges)//2+len(edges)//3,2)
        expected={"frontLeft","frontRight"}
        if style.body!="van":
            expected.add("hood")
        if style.doors==4:
            expected.update(("rearLeft","rearRight"))
        self.assertEqual(panels,expected)

        self.assertEqual(set(moving),expected)
        floor = min(p[1] for p in neighbors)
        for name,points in moving.items():
            # A door must be one connected sheet from its rocker to its glass.
            reached = set()
            pending = [next(iter(points))]
            while pending:
                point = pending.pop()
                if point not in reached:
                    reached.add(point)
                    pending.extend((neighbors[point]&points)-reached)
            self.assertEqual(len(reached),len(points),name)
            if name=="hood":
                self.assertTrue(all(z<0 for x,y,z in points))
                continue
            sign = 1 if name.endswith("Right") else -1
            self.assertTrue(all(x*sign>.45 for x,y,z in points))
            self.assertGreater(max(p[1] for p in points)-min(p[1] for p in points),.5)
            if style.body!="van":
                self.assertGreaterEqual(min(p[1] for p in points)-floor,.0899)
        self.check_gaps(parts,style)

    def check_gaps(self,parts,style):
        strip=next(p for p in parts if p["material"]=="molding")
        band = [strip["positions"][3*i+1] for i in strip["indices"][:strip["shellIndexCount"]]]
        height=min(band)+.5*style.molding_width
        belt=style.fit((0,.965,style.cuts[0]))[1]+belt_lift(style)
        for cut in style.cuts:
            z=style.longitudinal(cut)
            for y,material in ((belt-.08,"body"),(height,"molding")):
                if material=="molding" and min(abs(z-c[2]) for c in style.wheels()[0]) < style.tire_radius*layout.ARCH_RADIUS/layout.RADIUS+.05:
                    continue
                for delta in (-.003,0,.003):
                    hits=trace_x(parts,y,z+delta)
                    for x,surface in (hits[0],hits[-1]):
                        self.assertGreater(abs(x),style.width*.43)
                        self.assertEqual(surface,material)

    def check_clearance(self,by_name,style=layout.BodyStyle()):
        # Measure from the actual rear pane, including its recessed border.
        glass=by_name["window"]
        points=triples(glass["positions"])
        base=style.fit((0,1.10,.7))[1]
        top=style.fit((0,1.19,.7))[1]
        # The van's bench sits further forward than the sedan's.
        cutoff=style.longitudinal(.5+style.cab_shift)
        seats=[p for p in triples(by_name["interior"]["positions"]) if p[1]>base and p[2]>cutoff]
        self.assertTrue(any(y>top for x,y,z in seats))
        distances=[]
        for i,j,k in triples(glass["indices"]):
            a,b,c=points[i],points[j],points[k]
            if min(a[2],b[2],c[2])>0 and min(abs(p[0]) for p in (a,b,c))<.4:
                normal=vectors.unit(vectors.cross(vectors.sub(b,a),vectors.sub(c,a)))
                lo,hi=sorted([a[0],b[0],c[0]])[::2]
                distances.extend(vectors.dot(normal,vectors.sub(a,p)) for p in seats if lo<=p[0]<=hi)
        self.assertTrue(distances)
        self.assertGreaterEqual(min(distances),.0319)

    def test_upright_doors(self):
        # Check the SUV fit independently of the grille and model name.
        style=layout.BodyStyle(body="jeep",doors=2,windshield_run=.18,roof_height=1.72,
                               door_corner_run=.095,backlight_run=.11,tire_radius=.39)
        for lod in (False,True):
            parts=cooker.render_mesh(lod,style)
            self.check_shell(parts,style)
            self.assertIn("spare",{p["material"] for p in parts})

    def test_profiles(self):
        with self.assertRaises(ValueError):
            layout.BodyStyle(door_gap=0)
        low=layout.BodyStyle(roof_height=1.40,windshield_run=.36,backlight_run=.56,width=1.82,overhang=.78,
                             door_gap=.012,door_corner_run=.09,bumper_depth=.05,molding_width=.085)
        high=layout.BodyStyle(roof_height=1.66,windshield_run=.68,backlight_run=.24,
                              roof_width=1.49,width=2.02,overhang=1.29,
                              door_gap=.004,door_corner_run=.17,taillamp_height=.225,molding_height=.535)
        for style in (low,high):
            for lod in (False,True):
                parts=cooker.render_mesh(lod,style)
                self.check_shell(parts,style)
                self.check_clearance({p["material"]:p for p in parts},style)

    def check_wheels(self,asset):
        self.assertEqual(asset["version"],4)
        radius=asset["wheelRadius"]
        for level,error in (("near",.0055),("far",.017)):
            n=asset["wheelSegments"][level]
            self.assertEqual(n%2,0)
            # Use the coarsest even ring that meets the silhouette target.
            self.assertLessEqual(radius*(1-math.cos(math.pi/n)),error)
            self.assertGreater(radius*(1-math.cos(math.pi/(n-2))),error)

    def test_bus_coachwork(self):
        directory = ROOT/"data/vehicles/lineup"
        fleet = json.loads((directory/"buses.json").read_text())
        budgets = {"bus1":(1796,684),"bus2":(2380,820)}
        self.assertEqual({car["id"] for car in fleet},set(budgets))
        for car in fleet:
            name = car["id"]
            body = json.loads((directory/(name+".json")).read_text())
            self.check_wheels(body)
            self.assertEqual(car["height"],max(max(p["positions"][1::3]) for p in body["parts"]))
            self.assertEqual(body["wheelCenters"],car["centers"])
            self.assertEqual((body["wheelRadius"],body["wheelWidth"]),(.43,.25))
            for lod,limit in zip(("parts","farParts"),budgets[name]):
                with self.subTest(model=name,lod=lod):
                    parts = body[lod]
                    self.assertLessEqual(sum(len(p["indices"])//3 for p in parts),limit)
                    roof = next(p for p in parts if p["material"]=="ivory")
                    vertices = list(zip(triples(roof["positions"]),triples(roof["normals"])))
                    # Check all four rolls away from the rooftop air conditioner.
                    for axis in (0,2):
                        for sign in (-1,1):
                            heights = {p[1] for p,n in vertices if abs(p[2])>2 and
                                       sign*n[axis]>.25 and .1<n[1]<.99}
                            self.assertGreaterEqual(len(heights),4 if lod=="parts" else 2)
                            self.assertGreater(max(heights)-min(heights),.09)

    def test_lineup(self):
        styles=dict(cooker.lineup())
        self.assertEqual(len(styles),10)
        directory=ROOT/"data/vehicles/lineup"
        fleet=json.loads((directory/"fleet.json").read_text())
        self.assertEqual([model["id"] for model in fleet],list(styles))
        self.assertEqual(len(set(styles.values())),10)
        self.assertEqual({s.body for s in styles.values()},set(layout.CABIN_END))
        self.assertEqual({s.doors for s in styles.values()},{2,4})
        with self.assertRaises(ValueError):
            layout.BodyStyle(doors=3)
        for model in fleet:
            name=model["id"]
            style=styles[name]
            shipped=json.loads((directory/(name+".json")).read_text())
            self.check_wheels(shipped)
            self.assertEqual(model["height"],max(max(p["positions"][1::3]) for p in shipped["parts"]))
            self.check_finish(directory,shipped,style)
            self.assertEqual(model["centers"],shipped["wheelCenters"])
            self.assertEqual(model["radius"],style.tire_radius)
            self.assertEqual(model["halfSize"][0],style.width/2)
            self.assertEqual(model["halfSize"][1],max(abs(z) for part in shipped["farParts"]
                                                       for z in part["positions"][2::3]))
            for lod in (False,True):
                with self.subTest(model=name,far=lod):
                    parts=cooker.render_mesh(lod,style)
                    self.check_shell(parts,style)
                    self.assertEqual(parts,[{k:v for k,v in p.items() if k!="ambientOcclusion"}
                                            for p in shipped["farParts" if lod else "parts"]])
                    self.check_budget(parts,lod,shipped,style)
                    by_name={part["material"]:part for part in parts}
                    self.assertEqual("engine" in by_name, style.body!="van")
                    self.assertEqual("spare" in by_name, style.body=="jeep")
                    self.assertEqual(shipped.get("smokedGlass",False),style.short_4x4)
                    if not style.cargo:
                        self.check_clearance(by_name,style)
                    self.assertAlmostEqual(style.longitudinal(layout.WHEEL_Z[1])-
                                           style.longitudinal(layout.WHEEL_Z[0]),style.wheelbase)
                    self.assertEqual(model["hinge"],[round(t,5) for h in shipped["hinges"]
                                     if h["name"]=="frontLeft" for t in h["pivot"][::2]])

    def check_budget(self,parts,lod,asset,style):
        shell=sum(p.get("shellIndexCount",0) for p in parts)//3
        self.assertLessEqual(shell,840 if lod else 1500)
        trim=sum(p.get("trimIndexCount",0) for p in parts)//3
        body=sum(len(p["indices"]) for p in parts if p["material"]!="engine")//3
        self.assertLessEqual(body-shell-trim,90 if lod else 130)
        segments=asset["wheelSegments"]["far" if lod else "near"]
        total=body+4*segments*(4 if lod else 10)
        self.assertLessEqual(total,(1170 if style.body=="jeep" else 1100) if lod else
                                   (2620 if style.body=="jeep" else 2450))

    def check_finish(self,directory,asset,style):
        finish=asset["finish"]
        lamp_recipe=Paint(style,*car(style)).lamp_metadata()
        self.assertEqual({key:finish[key] for key in lamp_recipe},lamp_recipe)
        # The same authored rectangles select only white headlight lenses
        # and red rear lamps from the shipped hardware texture.
        rows,beams=finish["lampRows"],finish["frontBeams"]
        with Image.open(directory/finish["detail"]) as hardware:
            front=rear=0
            for y in range(162,254):
                v=(y+.5)/256
                for x in range(2,254):
                    r,g,b,a=hardware.getpixel((x,y))
                    u=abs(x+.5-64)/62
                    if x<128 and rows[0]<=v<=rows[1] and any(lo<=u<=hi for lo,hi in zip(beams[::2],beams[1::2])):
                        front+=min(r,g,b)>130 and a>200
                    if x>=128 and rows[2]<=v<=rows[3]:
                        rear+=r-max(g,b)>80 and a>200
            self.assertGreater(front,25)
            self.assertGreater(rear,25)
        self.assertAlmostEqual(finish["floor"],min(next(p["positions"][1::3] for p in
            asset["parts"] if p["material"]=="underbody")),places=5)
        for layer in ("shade","detail"):
            with Image.open(directory/finish[layer]) as image:
                self.assertEqual(image.size,(256,256))
                if layer=="shade":
                    for tile in ("side","top"):
                        low,high=image.crop(TILES[tile]).getextrema()
                        self.assertGreater(high-low,40)
                else:
                    self.assertEqual(image.mode,"RGBA")
                    for tile in ("front","rear","side"):
                        self.assertEqual(image.crop(TILES[tile]).getchannel("A").getextrema(),(0,255))
        z,h,width=asset["sideGraphic"]
        self.assertGreater(width,.25)
        for key in ("parts","farParts"):
            hits=trace_x(asset[key],h,z)
            self.assertEqual((hits[0][1],hits[-1][1]),("body","body"))

    def test_art_and_open_cabin(self):
        target=ROOT/"data/vehicles/harbor-panel-sedan.json"
        with tempfile.TemporaryDirectory() as dest:
            cooker.cook(Path(dest))
            for name in (target.name,"harbor-panel-sedan-shade.png","harbor-panel-sedan-detail.png"):
                self.assertEqual((Path(dest)/name).read_bytes(),(target.parent/name).read_bytes())
        spec=json.loads(target.read_text())
        atlas_target=target.with_name(spec["atlas"])
        with tempfile.TemporaryDirectory() as dest:
            rebake=Path(dest)/atlas_target.name
            atlas_cooker.cook(ROOT/"tools/vehicles/vehicle-source/panel-materials",rebake)
            self.assertEqual(rebake.read_bytes(),atlas_target.read_bytes())
            for name in ("shared/upholstery.jpg","shared/window-trim.png","shared/impact.png"):
                self.assertEqual((Path(dest)/name).read_bytes(),(target.parent/name).read_bytes())
            for i in range(10):
                with Image.open(target.parent/f"shared/wheels/{i}.png") as wheel:
                    self.assertEqual(wheel.size,(128,128))
                    self.assertEqual(wheel.tobytes(),panel_car_wheels.wheel(i).tobytes())
        with Image.open(atlas_target) as atlas:
            self.assertEqual(atlas.size,(256,128))
            # Match the crop used by VehicleArt. The two reflectors should
            # read brighter than the grille, with amber at the outboard end.
            trim=atlas.crop((4,4,252,44))
            def average(x):
                return trim.crop((x-8,8,x+8,32)).resize((1,1),Image.Resampling.BOX).getpixel((0,0))
            self.assertGreater(min(average(119)[1],average(168)[1]),average(54)[1]+80)
            red,green,blue=average(218)
            self.assertTrue(red>green>blue and red-blue>100)
            rear=atlas.crop((4,52,252,92))
            for x in (16,50,82,164,197,231):
                red,green,blue=rear.getpixel((x,10))
                self.assertGreater(red-green,100)
                self.assertEqual(rear.getpixel((x,28))[2]>135,x in (50,197))
            self.assertGreater(rear.getpixel((124,14))[2],150)
        for name,width in (("engine-bay.jpg",256),("underbody.jpg",128)):
            with Image.open(target.parent/"shared"/name) as shared:
                self.assertEqual(shared.size,(width,256))
        with Image.open(target.with_name(spec["reflectionMap"])) as probe:
            self.assertEqual(probe.size,(384,64))
        self.assertTrue(spec["solidPanelFinish"])
        self.check_finish(target.parent,spec,layout.BodyStyle())
        for lod in ("parts","farParts"):
            parts=spec[lod]
            self.check_shell(parts)
            self.check_budget(parts,lod=="farParts",spec,layout.BodyStyle())
            for part in parts:
                n=len(part["positions"])//3
                if part["material"] not in ("window","fascia","tail"):
                    ao=part["ambientOcclusion"]
                    self.assertEqual(len(ao),n)
                    self.assertTrue(all(.88<=a<=1 for a in ao))
                    if part["material"]=="molding":
                        # Check contact on the actual cut ends of the strip.
                        # The exposed blade now has its own outward normals.
                        sample=list(zip(triples(part["positions"]),ao))
                        well=[v for (x,y,z),v in sample if 1.55<abs(z)<1.70]
                        free=[v for (x,y,z),v in sample if abs(z)<.5]
                        self.assertLess(min(well),max(free)-.005)
                    else:
                        self.assertLess(min(ao),.99)
            # From outside through the driver's side glass into its own seat.
            # An opaque fake window or sealed cabin puts the wrong surface first.
            hits=trace_x(parts,layout.BodyStyle().fit((0,1.212,0))[1],.394)
            self.assertEqual(hits[0][1],"window")
            self.assertIn("interior",[material for x,material in hits if -.65<x<-.15])
        tris=lambda lod:sum(len(p["indices"]) for p in spec[lod])//3
        self.assertLess(tris("farParts"),tris("parts")*.75)

if __name__ == "__main__":
    unittest.main()
