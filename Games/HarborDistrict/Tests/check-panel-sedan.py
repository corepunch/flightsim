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
src = ROOT/"Tools/cook-panel-sedan.py"
sys.path.insert(0,str(src.parent))
module = importlib.util.spec_from_file_location("panel_cooker",src)
cooker = importlib.util.module_from_spec(module)
module.loader.exec_module(cooker)
atlas_module = importlib.util.spec_from_file_location("atlas_cooker",ROOT/"Tools/cook-panel-car-atlas.py")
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
    def check_shell(self,parts):
        # Trace the actual cooked triangles across draw materials, including
        # the glass and floor. Each directed edge must have exactly one twin.
        normals={}
        edges=set()
        neighbors={}
        panels=set()
        for part in parts:
            points=triples(part["positions"])
            shading=triples(part["normals"])
            indices=part["indices"]
            for panel in part.get("panels",[]):
                panels.add(panel["name"])
                self.assertTrue(0<=panel["start"]<panel["end"]<=len(indices))
            shell=indices[:part.get("shellIndexCount",0)]
            if part["material"]=="body":
                self.assertEqual(len(set(points)),len(points))
            for i,j,k in triples(shell):
                for a,b in ((i,j),(j,k),(k,i)):
                    p,q=points[a],points[b]
                    self.assertNotEqual(p,q)
                    self.assertNotIn((p,q),edges)
                    edges.add((p,q))
                    neighbors.setdefault(p,set()).add(q)
                    self.assertEqual(normals.setdefault(p,shading[a]),shading[a])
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
        self.assertEqual(panels,{"frontLeft","frontRight","rearLeft","rearRight","hood"})

    def check_panels(self,parts):
        by_name={part["material"]:part for part in parts}
        self.assertEqual(set(by_name),{"body","window","interior","fascia","tail","rubber","chrome","engine","underbody"})
        body=by_name["body"]
        points=triples(body["positions"])
        normals=triples(body["normals"])
        # A vertical closing strip creates a dark ledge above the glass.
        roof=[]
        for i,j,k in triples(body["indices"]):
            a,b,c=points[i],points[j],points[k]
            if min(a[1],b[1],c[1])>1.43:
                roof.append(cooker.unit(cooker.cross(cooker.sub(b,a),cooker.sub(c,a))))
        self.assertTrue(roof and all(n[1]>.75 for n in roof))
        for s in (-1,1):
            for axle in cooker.WHEEL_Z:
                # Check the outer sheet above the rolled edge, on both flanks.
                arch=[(s*x,s*nx) for (x,y,z),(nx,ny,nz) in zip(points,normals)
                      if s*x>0 and abs(z-axle)<.24 and .73<y<.90]
                self.assertTrue(arch and all(x>.88 and nx>.97 for x,nx in arch))
        # Narrow grooves at the door cuts used to turn these normals
        # along the car, despite both adjoining panels being nearly flat.
        for seam in cooker.DOOR_CUTS:
            edges=[abs(nz) for (x,y,z),(_,_,nz) in zip(points,normals)
                   if abs(x)>.82 and .72<y<1.02 and abs(z-seam)<.012]
            self.assertTrue(edges and max(edges)<.05)
        # Confirm both LODs actually sample each new tile at its intended
        # location, including the floor on either side of the wheel wells.
        for name,width in (("engine",256),("underbody",128)):
            part=by_name[name]
            uv=part["uvs"]
            for i,(x,y,z) in enumerate(triples(part["positions"])):
                u,v=uv[2*i]*width,uv[2*i+1]*256
                if name=="engine":
                    self.assertTrue(-2.23<z<-.91 and .77<y<.9)
                    self.assertAlmostEqual(u,.5+255*(.5-x/1.45),delta=.002)
                    self.assertAlmostEqual(v,.5+255*(-.928-z)/1.272,delta=.002)
                else:
                    self.assertEqual(y,.262)
                    self.assertAlmostEqual(u,.5+127*(.5-x/1.68),delta=.001)
                    self.assertAlmostEqual(v,.5+255*(2.205-z)/4.45,delta=.001)
        # The molded dash takes its depth from AO inside the recess.
        trim=by_name["rubber"]
        samples=list(zip(triples(trim["positions"]),trim["ambientOcclusion"]))
        recess=[ao for (x,y,z),ao in samples if z==-.558 and y>.9]
        pad=[ao for (x,y,z),ao in samples if z==-.66 and y>1.02]
        self.assertTrue(recess and pad)
        self.assertLess(sum(recess)/len(recess),sum(pad)/len(pad)-.01)
        self.assertTrue(all(y>=.262 for part in parts for y in part["positions"][1::3]))
        # No raised lamp boxes, horizontal grille bars or second bumper skin.
        trim=by_name["fascia"]
        self.assertEqual(len(trim["indices"])//3,16)
        heights={y for x,y,z in triples(trim["positions"])}
        self.assertEqual(heights,{.622,.835})
        self.assertFalse(any(abs(z)>2 and y<.62 for x,y,z in triples(by_name["rubber"]["positions"])))
        self.assertTrue({0,1}.issubset(trim["uvs"][::2]))
        self.assertTrue(all(z>=-2.28 for x,y,z in triples(trim["positions"]) if y>.65))
        self.assertTrue(all(z>=-2.34 for x,y,z in points))
        self.assertFalse(any(z<-2 for x,y,z in triples(by_name["chrome"]["positions"])))

    def test_art_and_open_cabin(self):
        target=ROOT/"Data/Vehicles/harbor-panel-sedan.json"
        with tempfile.TemporaryDirectory() as dest:
            cooker.cook(Path(dest))
            self.assertEqual((Path(dest)/target.name).read_bytes(),target.read_bytes())
        spec=json.loads(target.read_text())
        atlas_target=target.with_name(spec["atlas"])
        with tempfile.TemporaryDirectory() as dest:
            rebake=Path(dest)/atlas_target.name
            atlas_cooker.cook(ROOT/"Tools/VehicleSource/PanelMaterials",rebake)
            self.assertEqual(rebake.read_bytes(),atlas_target.read_bytes())
        with Image.open(atlas_target) as atlas:
            self.assertEqual(atlas.size,(512,128))
            # Match the crop used by VehicleArt. The two reflectors should
            # read brighter than the grille, with amber at the outboard end.
            trim=atlas.crop((260,4,508,44))
            def average(x):
                return trim.crop((x-8,8,x+8,32)).resize((1,1),Image.Resampling.BOX).getpixel((0,0))
            self.assertGreater(min(average(119)[1],average(168)[1]),average(54)[1]+80)
            red,green,blue=average(218)
            self.assertTrue(red>green>blue and red-blue>100)
            rear=atlas.crop((260,52,380,84))
            self.assertGreater(rear.getpixel((14,10))[2],130)
            self.assertGreater(rear.getpixel((93,10))[1],70)
            self.assertLess(rear.getpixel((93,22))[1],50)
        for name,width in (("engine-bay.jpg",256),("underbody.jpg",128)):
            with Image.open(target.parent/"Shared"/name) as shared:
                self.assertEqual(shared.size,(width,256))
        with Image.open(target.with_name(spec["reflectionMap"])) as probe:
            self.assertEqual(probe.size,(384,64))
        self.assertTrue(spec["solidPanelFinish"])
        for lod in ("parts","farParts"):
            parts=spec[lod]
            self.check_shell(parts)
            self.check_panels(parts)
            for part in parts:
                n=len(part["positions"])//3
                self.assertEqual(len(part["normals"]),3*n)
                if part["material"] in ("interior","engine","underbody","fascia","tail"):
                    self.assertEqual(len(part["uvs"]),2*n)
                    if part["material"] in ("fascia","tail"):
                        self.assertTrue(all(0<=u<=1 for u in part["uvs"]))
                    else:
                        self.assertTrue(all(0<u<1 for u in part["uvs"]))
                else:
                    self.assertNotIn("uvs",part)
                self.assertTrue(all(0<=i<n for i in part["indices"]))
                self.assertTrue(all(math.isfinite(x) for x in part["positions"]))
                if part["material"] not in ("window","fascia","tail"):
                    ao=part["ambientOcclusion"]
                    self.assertEqual(len(ao),n)
                    self.assertTrue(all(.88<=a<=1 for a in ao))
                    self.assertLess(min(ao),.99)
            # From outside through the driver's side glass into its own seat.
            # An opaque fake window or sealed cabin puts the wrong surface first.
            hits=trace_x(parts,1.212,.394)
            self.assertEqual(hits[0][1],"window")
            self.assertIn("interior",[material for x,material in hits if -.65<x<-.15])
        tris=lambda lod:sum(len(p["indices"]) for p in spec[lod])//3
        self.assertLess(tris("farParts"),tris("parts")*.75)

if __name__ == "__main__":
    unittest.main()
