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
from panel_car import layout, vectors
import panel_car_wheels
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
    def check_shell(self,parts,style=layout.BodyStyle()):
        nose,tail=[style.longitudinal(layout.SECTIONS[i][0]) for i in (1,-2)]
        fascia=next(p for p in parts if p["material"]=="fascia")
        lamp_base=min(fascia["positions"][1::3])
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
                # The blade wraps to the corner station. The remaining
                # strip belongs to the flank and shares its shading.
                zs=[points[t][2] for t in (i,j,k)]
                blade=part["material"] in ("chrome","molding") and (
                    max(zs)<=nose+.00001 or min(zs)>=tail-.00001)
                if style.short_4x4 and part["material"]=="chrome" and min(zs)<nose:
                    # The headlight rim above the bumper belongs to the lamp.
                    blade=all(points[t][1]<=lamp_base for t in (i,j,k))
                for a,b in ((i,j),(j,k),(k,i)):
                    p,q=points[a],points[b]
                    self.assertNotEqual(p,q)
                    self.assertNotIn((p,q),edges)
                    edges.add((p,q))
                    neighbors.setdefault(p,set()).add(q)
                    self.assertEqual(normals.setdefault((p,blade),shading[a]),shading[a])
        for sign in (-1,1):
            # At the lamp sill the blade turns up while the grille stays vertical.
            shared=[vectors.dot(n,normals[p,False]) for (p,blade),n in normals.items()
                    if blade and (p,False) in normals and sign*p[2]>0]
            self.assertTrue(shared and min(shared)<.95)
        # On cars with a chrome or black blade directly below the lamps,
        # verify a hard crease across the full width of both lamp strips.
        if style.body!="van":
            for face in ("fascia","tail"):
                lamps=next(p for p in parts if p["material"]==face)
                # On a recessed grille the painted surround meets the blade.
                if style.short_4x4 and face=="fascia":
                    line=[p for p,blade in normals if not blade and (p,True) in normals
                          and abs(p[0])<.6 and p[1]==lamp_base and p[2]<nose]
                else:
                    line=[p for p in triples(lamps["positions"]) if abs(p[0])<.6 and (p,True) in normals]
                self.assertGreaterEqual(len(line),3,face)
                for p in line:
                    self.assertLess(vectors.dot(normals[p,True],normals[p,False]),.90,face)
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

    def check_panels(self,parts):
        by_name={part["material"]:part for part in parts}
        self.assertEqual(set(by_name),{"body","window","interior","fascia","tail","rubber","chrome","molding","engine","underbody"})
        body=by_name["body"]
        points=triples(body["positions"])
        normals=triples(body["normals"])
        # Leave a fixed rocker under each door and keep the mirrors
        # on the door shoulder, wholly outboard of the windshield.
        for panel in body["panels"]:
            if panel["name"]=="hood":
                continue
            vertices=[points[i] for i in body["indices"][panel["start"]:panel["end"]]]
            self.assertGreaterEqual(min(y for x,y,z in vertices),.367)
            if max(abs(x) for x,y,z in vertices)>1:
                self.assertTrue(panel["name"].startswith("front"))
                self.assertLessEqual(max(z for x,y,z in vertices)-min(z for x,y,z in vertices),.091)
                self.assertGreater(min(abs(x) for x,y,z in vertices),.93)
        # Test the actual glass surface at both ends, including recesses.
        window=by_name["window"]
        glass=triples(window["positions"])
        for sign in (-1,1):
            screen=set()
            for i,j,k in triples(window["indices"]):
                face=[glass[i],glass[j],glass[k]]
                if all(sign*z>0 for x,y,z in face) and any(abs(x)<.4 for x,y,z in face):
                    screen.update(face)
            self.assertEqual(len(screen),8)
            for upper,width in ((False,.79),(True,.59)):
                row=sorted((abs(x),sign*z) for x,y,z in screen if (y>1.33)==upper)
                self.assertEqual(len(row),4)
                self.assertGreater(row[2][0],width)
                for (_,middle),(_,edge) in zip(row,row[2:]):
                    self.assertGreater(middle-edge,.02)
                    self.assertLess(middle-edge,.05)
        # The engine firewall has to stay below even the sides of the hood.
        wall=[y for x,y,z in triples(by_name["rubber"]["positions"]) if z==-.963]
        self.assertLess(max(wall),.94)
        # A vertical closing strip creates a dark ledge above the glass.
        roof=[]
        for i,j,k in triples(body["indices"]):
            a,b,c=points[i],points[j],points[k]
            if min(a[1],b[1],c[1])>1.37:
                roof.append(vectors.unit(vectors.cross(vectors.sub(b,a),vectors.sub(c,a))))
        self.assertTrue(roof and all(n[1]>.75 for n in roof))
        rails=layout.resolve(layout.BodyStyle()).roof
        for rail in (rails[0],rails[-1]):
            point=tuple(round(v,5) for v in layout.BodyStyle().fit(rail[3]))
            self.assertGreater(normals[points.index(point)][1],.95)
        for s in (-1,1):
            for axle in layout.WHEEL_Z:
                # Check the outer sheet above the rolled edge, on both flanks.
                arch=[(s*x,s*nx) for (x,y,z),(nx,ny,nz) in zip(points,normals)
                      if s*x>0 and abs(z-axle)<.24 and .67<y<.90]
                self.assertTrue(arch and all(x>.88 and nx>.97 for x,nx in arch))
        # Narrow grooves at the door cuts used to turn these normals
        # along the car, despite both adjoining panels being nearly flat.
        for seam in layout.DOOR_CUTS:
            edges=[abs(nz) for (x,y,z),(_,_,nz) in zip(points,normals)
                   if abs(x)>.82 and .72<y<1.02 and abs(z-seam)<.012]
            self.assertTrue(edges and max(edges)<.05)
        style=layout.BodyStyle()
        # Confirm both LODs actually sample each new tile at its intended
        # location, including the floor on either side of the wheel wells.
        for name,width in (("engine",256),("underbody",128)):
            part=by_name[name]
            uv=part["uvs"]
            for i,(x,y,z) in enumerate(triples(part["positions"])):
                # UVs are attached before the body is fitted to the axles.
                z=style.station(z)
                u,v=uv[2*i]*width,uv[2*i+1]*256
                if name=="engine":
                    self.assertTrue(-2.23<z<-.91 and .77<y<.9)
                    self.assertAlmostEqual(u,.5+255*(.5-x/1.45),delta=.002)
                    self.assertAlmostEqual(v,.5+255*(-.963-z)/1.237,delta=.002)
                else:
                    rise=.093*vectors.clamp((z-1.89)/.305)
                    self.assertAlmostEqual(y,.262+rise,delta=.00001)
                    self.assertAlmostEqual(u,.5+127*(.5-x/1.68),delta=.001)
                    self.assertAlmostEqual(v,.5+255*(2.205-z)/4.45,delta=.001)
        # The molded dash takes its depth from AO inside the recess.
        trim=by_name["rubber"]
        samples=list(zip(triples(trim["positions"]),trim["ambientOcclusion"]))
        recess=[ao for (x,y,z),ao in samples if z==-.558 and y>.9]
        pad=[ao for (x,y,z),ao in samples if z==-.66 and y>.97]
        self.assertTrue(recess and pad)
        self.assertLess(sum(recess)/len(recess),sum(pad)/len(pad)-.01)
        self.assertTrue(all(y>=.262 for part in parts for y in part["positions"][1::3]))
        # No raised lamp boxes, horizontal grille bars or second bumper skin.
        trim=by_name["fascia"]
        self.assertEqual(len(trim["indices"])//3,16)
        heights={y for x,y,z in triples(trim["positions"])}
        self.assertEqual(heights,{.622,.824})
        self.assertFalse(any(abs(z)>2 and y<.62 for x,y,z in triples(by_name["rubber"]["positions"])))
        self.assertTrue({0,1}.issubset(trim["uvs"][::2]))
        self.assertTrue(all(z>=-2.30 for x,y,z in triples(trim["positions"]) if y>.65))
        self.assertTrue(all(z>=-2.36 for x,y,z in points))
        blade=[y for x,y,z in triples(by_name["chrome"]["positions"]) if z<-2]
        self.assertTrue(blade and max(blade)<min(heights)+.001)
        tail=by_name["tail"]
        self.assertEqual(len(tail["indices"]),36)
        for (x,y,z),u in zip(triples(tail["positions"]),tail["uvs"][::2]):
            self.assertEqual(z,2.22)
            crown=layout.RADIUS+layout.ARCH_RADIUS
            source_y=y+max(0,y-crown)*(1/layout.UPPER_SCALE-1)
            self.assertAlmostEqual(u,.5+.5*x/layout.side_x_at(style.station(z),source_y),delta=.00001)
        # Both endpoints of the strip follow the tire circle, including
        # the shared edge where the door meets the rear arch.
        belt=triples(by_name["molding"]["positions"])
        for axle in layout.WHEEL_Z:
            for side in (-1,1):
                for direction in (-1,1):
                    edge={(y,z) for x,y,z in belt if side*x>0 and 0<direction*(z-axle)<layout.ARCH_RADIUS-.001}
                    self.assertEqual(len(edge),2)
                    for y,z in edge:
                        self.assertAlmostEqual(math.hypot(y-layout.RADIUS,z-axle),layout.ARCH_RADIUS,delta=.00002)
        self.check_overhang(by_name,style)
        self.check_clearance(by_name)
        self.check_rear_pillar(by_name["window"])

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

    def check_corners(self,parts,style,lod):
        # Trace the exposed edges of each moving frame and pane in profile.
        # A square corner concentrates the whole turn at one vertex.
        for part in parts:
            if part["material"] not in ("window","ivory" if style.body=="van" and not style.cargo else "body"):
                continue
            rounded=set()
            points=triples(part["positions"])
            for panel in part["panels"]:
                if panel["name"]=="hood":
                    continue
                indices=part["indices"][panel["start"]:panel["end"]]
                edges={(a,b) for i,j,k in triples(indices) for a,b in ((i,j),(j,k),(k,i))}
                boundary={a:b for a,b in edges if (b,a) not in edges}
                # A vent creates two extra right angles at the roof. Require
                # a matched pair of upright edges on either side of the post.
                post=set()
                if part["material"]=="window" and panel["name"].startswith("front"):
                    uprights=[max((i,j),key=lambda k:points[k][1]) for i,j in boundary.items()
                              if abs(points[i][1]-points[j][1])>.25 and abs(points[i][2]-points[j][2])<.0001]
                    post={i for i in uprights if any(abs(abs(points[i][2]-points[j][2])-.028)<.0001
                                                     for j in uprights)}
                    self.assertIn(len(post),(0,2))
                    if post:
                        self.assertLessEqual(len(indices)//3,8 if lod else 10)
                        center=sum(points[i][2] for i in post)/2
                        for tri in triples(indices):
                            self.assertEqual(len({points[i][2]<center for i in tri}),1)
                turns=[]
                square=[]
                joint=style.longitudinal(style.cuts[1])
                for a,b in boundary.items():
                    if points[b][1]<style.fit((0,style.roof_height,0))[1]-.22:
                        continue
                    c=boundary[b]
                    u=vectors.unit(vectors.sub(points[b],points[a]))
                    v=vectors.unit(vectors.sub(points[c],points[b]))
                    turn=vectors.dot(u,v)
                    if b in post:
                        self.assertLess(abs(turn),.1)
                    elif style.doors==4 and abs(points[b][2]-joint)<.12 and turn<.30:
                        square.append(points[b])
                        self.assertLess(abs(turn),.25)
                    else:
                        turns.append(turn)
                if turns:
                    # Only the outer ends curve. The two leaves meet the
                    # straight roof seam in a T at the centre pillar.
                    frame=part["material"]!="window"
                    self.assertEqual(len(square),(2 if frame else 1) if style.doors==4 else 0)
                    if square and frame:
                        self.assertLess(min(abs(z-joint) for x,y,z in square),.009)
                    self.assertGreater(min(turns),math.cos(math.radians(70 if lod else 42)))
                    rounded.add(panel["name"])
            expected={"frontLeft","frontRight"}
            if style.doors==4:
                expected.update(("rearLeft","rearRight"))
            self.assertEqual(rounded,expected)

    def test_upright_doors(self):
        # A new body with an ordinary grille must inherit the same window,
        # vent and pressing as the short trail body without an ID lookup.
        style=layout.BodyStyle(body="jeep",doors=2,windshield_run=.18,roof_height=1.72,
                               door_corner_run=.095,backlight_run=.11,tire_radius=.39)
        for lod in (False,True):
            parts=cooker.render_mesh(lod,style)
            self.check_shell(parts,style)
            self.check_corners(parts,style,lod)
            self.check_vent(parts,style,lod)

    def check_vent(self,parts,style,lod):
        glass=next(p for p in parts if p["material"]=="window")
        vertices=triples(glass["positions"])
        # Intersect the actual opaque post and both clear openings on
        # each side. The two vertical edges must span the glass height.
        centers=set()
        for panel in glass["panels"]:
            indices=glass["indices"][panel["start"]:panel["end"]]
            self.assertEqual(len(indices)//3,8 if lod else 10)
            levels={}
            for i in indices:
                _,y,z=vertices[i]
                levels.setdefault(z,set()).add(y)
            upright=[z for z,ys in levels.items() if max(ys)-min(ys)>.25]
            pair=[z+.014 for z in upright if any(abs(q-z-.028)<.0001 for q in upright)]
            self.assertEqual(len(pair),1)
            centers.update(pair)
        self.assertEqual(len(centers),1)
        center=centers.pop()
        y=style.fit((0,1.3,0))[1]
        for dz,tile in ((-.04,"window"),(0,"rubber"),(.04,"window")):
            hits=trace_x(parts,y,center+dz)
            self.assertEqual((hits[0][1],hits[-1][1]),(tile,tile))
        if not lod:
            # At the centre of the pressed door the skin sits inboard
            # of the surrounding lip, with equal depth on both sides.
            y=style.fit((0,.69,0))[1]
            a,b=map(style.longitudinal,style.cuts)
            def surface(fraction):
                hits=trace_x(parts,y,a+(b-a)*fraction)
                return (-hits[0][0],hits[-1][0])
            for lip,center in zip(surface(.07),surface(.5)):
                self.assertGreater(lip-center,.01)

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
                self.check_gaps(parts,style)
                self.check_corners(parts,style,lod)

    def check_gaps(self,parts,style):
        # Both sides of the hinge, including the former reveal, must
        # hit the same sheet without a strip of filler geometry.
        for z in style.cuts:
            for y,material in ((.837,"body"),(style.molding_height,"molding")):
                if z>1 and material=="molding":
                    continue  # Wheel opening
                for cut in (z-.003,z,z+.003):
                    hits=trace_x(parts,y,style.longitudinal(cut))
                    for x,surface in (hits[0],hits[-1]):
                        self.assertGreater(abs(x),.83)
                        self.assertEqual(surface,material)

    def check_door_map(self,directory,spec,style):
        detail=spec["doorMap"]
        left,top,w,h=detail["rect"]
        with Image.open(directory/detail["file"]) as image:
            self.assertEqual(image.size,(512,256))
            def sample(z,y):
                return image.getpixel((int(512*(z-left)/w),int(256*(top-y)/h)))
            for cut in style.cuts:
                _,y,z=style.fit((0,layout.section(cut)[1]-.08,cut))
                self.assertGreater(sample(z,y)[0],100)
                self.assertLess(sample(z+.02,y)[0],20)
            # The neutral metal mask must stop before the latch edge.
            for cut in style.cuts[1:]:
                z=style.longitudinal(cut)-.135
                q=style.station(z)
                _,y,_=style.fit((0,layout.section(q)[1]-.078,q))
                self.assertGreater(sample(z,y+.01)[2],180)
                self.assertLess(sample(z+.09,y)[2],20)
                self.assertGreater(sample(z,y-.018)[0],100)

    def check_utility_nose(self,style,by_name):
        # Trace the centre of the nose, from the grille to the cowl.
        body=by_name["body"]
        points=triples(body["positions"])
        if style.body=="van":
            self.assertNotIn("engine",by_name)
            cowl=style.longitudinal(style.cuts[0])
            indices=[i for i in body["indices"] if points[i][1]>1 and points[i][2]<=cowl+.00001]
            trim=by_name["rubber"]
            rubber=triples(trim["positions"])
            self.assertFalse(any(y>1 and abs(x)<.7 and z<cowl-.001
                                 for x,y,z in (rubber[i] for i in trim["indices"][:trim["shellIndexCount"]])))
        else:
            hood=next(panel for panel in body["panels"] if panel["name"]=="hood")
            indices=body["indices"][hood["start"]:hood["end"]]
        line=sorted({(points[i][2],points[i][1]) for i in indices if points[i][0]==0})
        nose,cowl=line[0][0],line[-1][0]
        for (_,front),(_,back) in zip(line,line[1:]):
            self.assertLessEqual(front,back+.001)
        if style.body!="van":
            bay=triples(by_name["engine"]["positions"])
            self.assertTrue(all(nose<z<cowl and y<line[-1][1] for x,y,z in bay))
        if style.body=="van":
            # A van has no belt down the side. The black blades must
            # terminate as full quads at the four bumper corners.
            trim=by_name["molding"]
            blade=triples(trim["positions"])
            ends=[style.longitudinal(layout.SECTIONS[i][0]) for i in (1,-2)]
            for i in trim["indices"][:trim["shellIndexCount"]]:
                z=blade[i][2]
                self.assertTrue(z<=ends[0]+.00001 or z>=ends[1]-.00001)
            for z in ends:
                for side in (-1,1):
                    edge={y for x,y,q in blade if side*x>0 and abs(q-z)<.00001}
                    self.assertEqual(len(edge),2)
            axle=style.longitudinal(layout.WHEEL_Z[0])
            cuts=[style.longitudinal(z) for z in style.cuts]
            self.assertAlmostEqual(cuts[1]-cuts[0],style.van_front_door)
            z,y,width=style.sign()
            if style.cargo:
                _,rail,rear=style.fit(style.roof_ends()[1])
                # The broad painted side has a common tangent under the
                # lettering, independent of the roof and the shoulder.
                shoulder=style.fit(layout.side(style.cuts[-1],1)[-1])[1]
                normals=triples(body["normals"])
                for side in (-1,1):
                    field=[n for (x,h,q),n in zip(points,normals)
                           if side*x>.7 and cuts[-1]+.05<q<rear
                           and shoulder+.02<h<rail-.02]
                    self.assertEqual(len(field),4)
                    self.assertEqual(len(set(field)),1)
                self.assertGreater(z-width/2,cuts[-1])
                self.assertLess(z+width/2,rear)
                self.assertLess(y+width/4,rail)
                self.assertGreater(y-width/4,2*style.tire_radius)
                self.assertGreater(y,style.fit((0,1.03,0))[1])
            else:
                self.assertAlmostEqual(cuts[2]-cuts[1],style.van_rear_door)
                self.assertGreater(z-width/2,cuts[1])
                self.assertLess(z+width/2,cuts[2])
                self.assertLess(y+width/4,style.fit((0,1.03,0))[1])
            wheels,width=style.wheels()
            for x,y,z in wheels:
                self.assertAlmostEqual(abs(x)+width/2,style.width/2-.06,places=4)
                self.assertGreater(abs(x)-width/2,.64*style.width/1.868+.01)
            self.assertGreater(axle-nose,2*style.tire_radius)
            self.assertGreater(axle-cowl,1.8*style.tire_radius)
            self.assertLess(cowl-nose,.26)
            self.assertLess(min(by_name["window"]["positions"][2::3]),axle)
        else:
            # The black belt continues level through both front corners.
            trim=by_name["molding"]
            points=triples(trim["positions"])
            belt=[points[i] for i in trim["indices"][:trim["shellIndexCount"]]]
            heights={y for x,y,z in belt if abs(z)<.5}
            self.assertEqual(len(heights),4)
            self.assertTrue(heights.issubset({y for x,y,z in belt if z<nose}))
            if not style.short_4x4:
                self.assertEqual(len(set(by_name["fascia"]["positions"][1::3])),2)

    def check_trail(self,style,parts,lod):
        fascia=triples(parts["fascia"]["positions"])
        nose=min(z for x,y,z in fascia)
        grille=[(y,z) for x,y,z in fascia if z>nose+.01 and abs(x)<.6]
        self.assertEqual(len({y for y,z in grille}),2)
        for y,z in grille:
            self.assertAlmostEqual(z-nose,.017,places=4)
        # A flat lamp strip cannot supply a rim on both sides of the grille.
        if not lod:
            rims=triples(parts["chrome"]["positions"])
            for s in (-1,1):
                rim=[p for p in rims if s*p[0]>.5 and p[1]>.76 and nose<=p[2]<nose+.02]
                self.assertEqual(len(set(rim)),16)
        # At each crown the lip projects beyond the tire's outer sidewall.
        points=triples(parts["rubber"]["positions"])
        centers,width=style.wheels()
        for x,y,z in centers:
            crown=y+style.tire_radius*layout.ARCH_RADIUS/layout.RADIUS
            self.assertTrue(any(a*x>0 and abs(a)>abs(x)+width/2+.06 and abs(c-z)<.001
                                and abs(b-crown)<.001 for a,b,c in points))
        self.assertTrue(all(0<u<1 for u in parts["spare"]["uvs"]))

    def check_seals(self,style,by_name,lod):
        # The door skin shares the jamb coordinates right up to the
        # belt. Both leaves must meet at the same vertices on the post.
        body=by_name["body"]
        points=triples(body["positions"])
        for s in (-1,1):
            for start,end in zip(style.cuts,style.cuts[1:]):
                name=style.door(s,start)
                door={points[i] for panel in body["panels"] if panel["name"]==name
                      for i in body["indices"][panel["start"]:panel["end"]]}
                for z in (start,end):
                    p=layout.trimmed_side(style,z,s,lod)[-1]
                    self.assertIn(tuple(round(v,5) for v in style.fit(p)),door)
        if style.body=="van":
            return

        normals={p:n for part in by_name.values() for p,n in
                 zip(triples(part["positions"]),triples(part["normals"]))}
        # The lid must have a fixed seam on every boundary edge, including
        # the two short runs across the nose and windshield.
        body=by_name["body"]
        hood=next(r for r in body["panels"] if r["name"]=="hood")
        points=triples(body["positions"])
        triangles=triples(body["indices"][hood["start"]:hood["end"]])
        edges={(points[i],points[j]) for a,b,c in triangles for i,j in ((a,b),(b,c),(c,a))}
        rim={(p,q) for p,q in edges if (q,p) not in edges}
        rubber=by_name["rubber"]
        fixed=triples(rubber["positions"])
        seals=triples(rubber["indices"][:rubber["shellIndexCount"]])
        self.assertTrue(rim)
        links={}
        for a,b,c in seals:
            for i,j in ((a,b),(b,c),(c,a)):
                links.setdefault(fixed[i],set()).add(fixed[j])
        for p,q in rim:
            self.assertIn(p,links[q])

        for p,q in rim:
            # Follow the short link from each lid sample to its fixed mate.
            self.assertTrue(any(v!=q and math.dist(p,v)<style.door_gap*1.6 and
                                normals[p]==normals[v] for v in links[p]))

    def check_arches(self,style,rubber,lod):
        # The transverse edges of the well run from the liner to the lip.
        # Measure the actual cooked opening, including sections under doors.
        points=triples(rubber["positions"])
        lip=set()
        for i,j,k in triples(rubber["indices"][:rubber["shellIndexCount"]]):
            for a,b in ((i,j),(j,k),(k,i)):
                p,q=points[a],points[b]
                liner=style.fit((.64,.262,style.station(p[2])))[0]
                if abs(abs(p[0])-liner)<.00001 and abs(q[0])>.75 and q[1]>style.tire_radius:
                    lip.add(q)
        radius=style.tire_radius
        for axle in layout.WHEEL_Z:
            center=style.longitudinal(axle)
            for sign in (-1,1):
                arc=sorted((z-center,y-radius) for x,y,z in lip if sign*x>0 and abs(z-center)<.6)
                self.assertTrue(arc)
                for dz,dy in arc:
                    self.assertAlmostEqual(math.hypot(dz,dy),radius*.385/.34,delta=.00002)
                angles=[math.degrees(math.atan2(dz,dy)) for dz,dy in arc]
                self.assertLess(angles[0],-84)
                self.assertGreater(angles[-1],84)
                step=max(b-a for a,b in zip(angles,angles[1:]))
                self.assertLess(step,32.01 if lod else 22.01)
                error=radius*layout.ARCH_RADIUS/layout.RADIUS*(1-math.cos(math.radians(step)/2))
                self.assertLessEqual(error,.01703 if lod else .00553)
                self.assertGreater(radius*.385/.34*math.cos(math.radians(step)/2),radius+.021)

    def check_overhang(self,by_name,style):
        centers,_=style.wheels()
        front,rear=centers[0][2],centers[2][2]
        self.assertAlmostEqual(front-min(by_name["fascia"]["positions"][2::3]),style.overhang,places=4)
        self.assertAlmostEqual(max(by_name["tail"]["positions"][2::3])-rear,style.overhang,places=4)
        # Compare actual bumper ends, excluding the externally mounted spare.
        trim=by_name["molding"]
        edge=[trim["positions"][3*i+2] for i in trim["indices"][:trim["shellIndexCount"]]]
        self.assertAlmostEqual(front-min(edge),max(edge)-rear,places=4)
        self.assertAlmostEqual(front-min(edge),style.overhang+style.bumper_depth+style.molding_depth,places=4)

    def check_rear_pillar(self,glass):
        # Exclude the rear windshield by its face direction. The rear
        # side pane may lean slightly, but must not follow the roof rake.
        points=triples(glass["positions"])
        sides={-1:set(),1:set()}
        for i,j,k in triples(glass["indices"]):
            a,b,c=points[i],points[j],points[k]
            nx,ny,nz=vectors.cross(vectors.sub(b,a),vectors.sub(c,a))
            if abs(nx)>max(abs(ny),abs(nz)):
                sides[1 if a[0]>0 else -1].update([a,b,c])
        for pane in sides.values():
            low=min(y for x,y,z in pane)
            high=max(y for x,y,z in pane)
            base=max(z for x,y,z in pane if y<low+.25*(high-low))
            top=max(z for x,y,z in pane if y>high-.25*(high-low))
            self.assertLess(base-top,.08)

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
        directory = ROOT/"Data/Vehicles/Lineup"
        fleet = json.loads((directory/"buses.json").read_text())
        budgets = {"bus1":(1796,684),"bus2":(2380,820)}
        self.assertEqual({car["id"] for car in fleet},set(budgets))
        for car in fleet:
            name = car["id"]
            body = json.loads((directory/(name+".json")).read_text())
            self.check_wheels(body)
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

    def check_passenger_shoulder(self,parts,style):
        # A horizontal highlight needs a real return on both sides of
        # the shoulder, even where the door centre is a single quad.
        z=sum(style.cuts[:2])/2
        shoulder=layout.side(z,1)[3][1]
        def extent(offset):
            _,y,depth=style.fit((0,shoulder+offset,z))
            return max(x for x,material in trace_x(parts,y,depth) if material=="body")
        self.assertGreater(extent(0),max(extent(-.05),extent(.05))+.008)
        # At either end of each wheel opening the top of the strip and
        # the painted lip must have matching rake on both sides.
        body=next(p for p in parts if p["material"]=="body")
        samples=list(zip(triples(body["positions"]),triples(body["normals"])))
        for edge in layout.ARCH_EDGES:
            _,y,z=style.fit((0,style.trim_rows()[3][0],edge))
            for s in (-1,1):
                band=[ny for (x,h,q),(_,ny,_) in samples
                      if s*x>.7 and abs(h-y)<.001 and abs(q-z)<.15]
                self.assertGreaterEqual(len(band),2)
                self.assertLess(max(band)-min(band),.04)

    def test_lineup(self):
        styles=dict(cooker.lineup())
        self.assertEqual(len(styles),10)
        directory=ROOT/"Data/Vehicles/Lineup"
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
            self.check_door_map(directory,shipped,style)
            self.assertEqual(model["centers"],shipped["wheelCenters"])
            self.assertEqual(model["radius"],style.tire_radius)
            self.assertEqual(model["halfSize"][0],style.width/2)
            self.assertEqual(model["halfSize"][1],max(abs(z) for part in shipped["farParts"]
                                                       for z in part["positions"][2::3]))
            for lod in (False,True):
                with self.subTest(model=name,far=lod):
                    parts=cooker.render_mesh(lod,style)
                    self.check_shell(parts,style)
                    body=sum(len(part["indices"])//3 for part in parts if part["material"]!="engine")
                    trim=sum(p.get("trimIndexCount",0) for p in parts)//3
                    # Count all four mounted wheels. Utility bodies include a
                    # fifth tire, the running boards and pressed side panels.
                    if style.body=="jeep":
                        base_limit,total_limit=(880,1130) if lod else (1280,2300)
                    else:
                        base_limit,total_limit=(880,1100) if lod else (1120,1950)
                    segments=shipped["wheelSegments"]["far" if lod else "near"]
                    self.assertLessEqual(body-trim,base_limit)
                    self.assertLessEqual(body+4*segments*(4 if lod else 10),total_limit)
                    self.assertEqual(parts,[{k:v for k,v in p.items() if k!="ambientOcclusion"}
                                            for p in shipped["farParts" if lod else "parts"]])
                    self.check_corners(parts,style,lod)
                    by_name={part["material"]:part for part in parts}
                    if style.passenger and not lod:
                        self.check_passenger_shoulder(parts,style)
                    if style.short_4x4:
                        self.check_trail(style,by_name,lod)
                        self.check_vent(parts,style,lod)
                        self.assertTrue(shipped["smokedGlass"])
                    if style.body in ("van","jeep"):
                        self.check_utility_nose(style,by_name)
                    if not style.cargo:
                        self.check_clearance(by_name,style)
                        self.check_rear_pillar(by_name["window"])
                    # In a long cabin the rear quarter is fixed glass or a
                    # solid cargo panel. Neither can hinge with the door.
                    if style.body=="sedan" and style.doors==4:
                        self.assertGreater(style.rear-style.cuts[-1],.18)
                    else:
                        z=(style.cuts[-1]+style.rear-style.backlight_run)*.5
                        _,height,depth=style.fit((0,(1.02+style.roof_height)*.5,z))
                        hits=trace_x(parts,height,depth)
                        for x,material in (hits[0],hits[-1]):
                            self.assertEqual(material,"body" if style.cargo else "window")
                    # At mid-height both sides have solid metal ahead of
                    # the rear windshield, even with the near mesh hidden.
                    _,rail=style.roof_ends()
                    belt=layout.side(style.rear,1)[-1]
                    _,y,z=style.fit(vectors.lerp(belt,rail,.5))
                    hits=trace_x(parts,y,z-.12)
                    for x,material in (hits[0],hits[-1]):
                        self.assertEqual(material,"ivory" if style.body=="van" and not style.cargo else "body")
                    self.check_overhang(by_name,style)
                    self.check_arches(style,by_name["rubber"],lod)
                    self.check_seals(style,by_name,lod)
                    self.assertAlmostEqual(style.longitudinal(layout.WHEEL_Z[1])-
                                           style.longitudinal(layout.WHEEL_Z[0]),style.wheelbase)

    def test_art_and_open_cabin(self):
        target=ROOT/"Data/Vehicles/harbor-panel-sedan.json"
        with tempfile.TemporaryDirectory() as dest:
            cooker.cook(Path(dest))
            for name in (target.name,"harbor-panel-sedan-doors.png"):
                self.assertEqual((Path(dest)/name).read_bytes(),(target.parent/name).read_bytes())
        spec=json.loads(target.read_text())
        atlas_target=target.with_name(spec["atlas"])
        with tempfile.TemporaryDirectory() as dest:
            rebake=Path(dest)/atlas_target.name
            atlas_cooker.cook(ROOT/"Tools/VehicleSource/PanelMaterials",rebake)
            self.assertEqual(rebake.read_bytes(),atlas_target.read_bytes())
            for name in ("Shared/upholstery.jpg","Shared/window-trim.png"):
                self.assertEqual((Path(dest)/name).read_bytes(),(target.parent/name).read_bytes())
            for i in range(10):
                with Image.open(target.parent/f"Shared/Wheels/{i}.png") as wheel:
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
            with Image.open(target.parent/"Shared"/name) as shared:
                self.assertEqual(shared.size,(width,256))
        with Image.open(target.with_name(spec["reflectionMap"])) as probe:
            self.assertEqual(probe.size,(384,64))
        self.assertTrue(spec["solidPanelFinish"])
        self.check_door_map(target.parent,spec,layout.BodyStyle())
        for lod in ("parts","farParts"):
            parts=spec[lod]
            self.check_shell(parts)
            self.check_panels(parts)
            self.check_gaps(parts,layout.BodyStyle())
            self.check_corners(parts,layout.BodyStyle(),lod=="farParts")
            for part in parts:
                n=len(part["positions"])//3
                self.assertEqual(len(part["normals"]),3*n)
                if part["material"] in ("interior","engine","underbody","fascia","tail","rubber"):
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
