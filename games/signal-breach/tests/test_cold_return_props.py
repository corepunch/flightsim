"""Headless contracts for the character-style static equipment on Cold Return."""
from base64 import b64decode
from pathlib import Path
import sys
import tempfile
import unittest
from PIL import Image

sys.path.insert(0,str(Path(__file__).resolve().parents[1]/"tools"))
import cold_return
import cold_return_props as props
from cold_return_radiosity import srgb_linear
from cold_return_tactics import SIGHT_HEIGHT, compile_grid
from enemy_mesh import cross, dot, sub, unit


class ColdReturnProps(unittest.TestCase):
    def test_broad_panels_sample_the_interior_without_stretching_the_texture(self):
        plane=[(0,0,0),(2,0,0),(2,0,1),(0,0,1)]
        uv=[(0,0),(1,0),(1,1),(0,1)]
        faces=list(props.lighting_faces(plane,uv))
        self.assertTrue(any((1,0,.5) in face for face,_ in faces))
        for face,coords in faces:
            for axis in zip(*face):
                self.assertLessEqual(max(axis)-min(axis),.5)
            for (x,_,z),st in zip(face,coords):
                self.assertEqual(st,(x/2,z))

    def test_painted_highlights_keep_their_hue_and_headroom(self):
        paint=(.8,.4,.2)
        self.assertEqual(props.matte_color(paint,(.25,)*3),(.2,.1,.05))
        hot=props.matte_color(paint,(4,)*3)
        self.assertLess(max(hot),1)
        self.assertGreater(hot[0],props.matte_color(paint,(1,)*3)[0])
        self.assertAlmostEqual(hot[0],4*hot[2])

    def test_landmarks_span_multiple_cells_on_their_own_mounts(self):
        deck=cold_return.load()
        pieces={p["model"]:p for p in deck["props"]}
        for name,minimum in (("substation",5.8),("accelerator",8.8),("press",6.3)):
            with self.subTest(model=name):
                points=[v for _,face,_,_ in props.placed_faces(deck,pieces[name]) for v in face]
                x,_,z=zip(*points)
                self.assertGreater(max(max(x)-min(x),max(z)-min(z)),minimum)
                self.assertGreater(min(max(x)-min(x),max(z)-min(z)),2)

    def test_mounted_controls_stay_on_their_hosts(self):
        deck=cold_return.load()
        fittings=[p for p in deck["props"] if "mount" in p]
        self.assertEqual({p["model"] for p in fittings},{"valve","terminal"})
        for p in fittings:
            x,z,X,Z=props.footprint(deck,p)
            for _,points,_,_ in props.placed_faces(deck,p):
                self.assertTrue(all(x<a<X and z<b<Z for a,_,b in points))
        invalid=dict(fittings[0],mount=[100,0,1,1])
        with self.assertRaises(ValueError): props.footprint(deck,invalid)

    def test_terminal_screens_face_up_and_sample_the_scope(self):
        deck=cold_return.load()
        for p in deck["props"]:
            if p["model"] not in ("terminal","workstation"): continue
            faces=[(normal,uv) for paint,points,normal,uv in props.placed_faces(deck,p)
                   if paint=="scope" and len(points)==8 and normal[1]>0]
            self.assertEqual(len(faces),1)
            normal,uv=faces[0]
            self.assertGreater(normal[1],.4)
            self.assertTrue(all(128<u*props.ATLAS_SIZE<256 and 128<v*props.ATLAS_SIZE<210 for u,v in uv))

    def test_pressure_panels_face_the_operator_and_keep_their_texture_gutters(self):
        used=set()
        for name in ("toolBench","supplyRack","powerCabinet"):
            _,faces=props.model(name)
            for paint,points,uv in faces:
                if paint not in props.PANELS: continue
                self.assertNotIn(paint,used)
                used.add(paint)
                a,b,c=points[:3]
                normal=unit(cross(sub(b,a),sub(c,a)))
                top=paint in ("tools","fan","rackLid")
                self.assertAlmostEqual(normal[1 if top else 2],1)
                x,y,X,Y=props.PANELS[paint][1]
                for u,v in uv:
                    self.assertTrue(x+props.PAD<=u*props.ATLAS_SIZE<=X-props.PAD)
                    self.assertTrue(y+props.PAD<=v*props.ATLAS_SIZE<=Y-props.PAD)
                self.assertGreater(uv[1][0],uv[0][0])  # Left to right
                self.assertLess(uv[2][1],uv[1][1])     # Front to back or bottom to top
        self.assertEqual(used,set(props.PANELS))
        with tempfile.TemporaryDirectory() as tmp:
            path=Path(tmp)/"atlas.png"
            props.paint_atlas(path)
            with Image.open(path) as atlas:
                for _,(x,y,X,Y) in props.PANELS.values():
                    self.assertEqual(atlas.getpixel((x,y)),atlas.getpixel((x+props.PAD,y+props.PAD)))
                    panel=atlas.crop((x,y,X,Y))
                    self.assertNotEqual(panel.getchannel("R").tobytes(),panel.getchannel("B").tobytes())

    def test_equipment_fits_its_cover_after_folding(self):
        deck=cold_return.load()
        self.assertEqual({p["model"] for p in deck["props"]},set(props.MODELS))
        for p in deck["props"]:
            with self.subTest(model=p["model"],solid=p["solid"]):
                self.assertIn(p["solid"],deck["navBoxes"])
                x,_,z,X,h,Z=deck["solids"][p["solid"]]
                points=[v for _,face,_,_ in props.placed_faces(deck,p) for v in face]
                self.assertTrue(all(x<a<X and z<b<Z for a,_,b in points))
                heights=[v[1] for v in points]
                self.assertAlmostEqual(min(heights),p["base"])
                self.assertAlmostEqual(max(heights),p["top"])
                if "upperSolid" in p:
                    u,low,v,U,high,V=deck["solids"][p["upperSolid"]]
                    self.assertEqual(low,h)
                    self.assertLess(h,SIGHT_HEIGHT)
                    self.assertEqual(high,p["top"])
                    self.assertTrue(all(u<=a<=U and v<=b<=V for a,y,b in points if y>=SIGHT_HEIGHT))
                else:
                    self.assertEqual(max(heights)>=SIGHT_HEIGHT,h>=SIGHT_HEIGHT)

    def test_uprights_block_sight_only_above_part_of_their_bases(self):
        deck=cold_return.load()
        grid=compile_grid(deck)
        towers=[p for p in deck["props"] if "upperSolid" in p]
        self.assertEqual({p["model"] for p in towers},{"accelerator","press"})
        for prop in towers:
            i=prop["upperSolid"]
            low=compile_grid(dict(deck,solids=deck["solids"][:i]+deck["solids"][i+1:]))
            self.assertEqual(grid["edges"],low["edges"])
            self.assertEqual(grid["units"],low["units"])
            self.assertNotEqual(grid["sightEdges"],low["sightEdges"])
            self.assertEqual({(a,b) for a,b in zip(low["tiles"],grid["tiles"]) if a!=b},{("C","#")})
            x,z,X,Z=props.footprint(deck,prop)
            a,_,b,A,_,B=deck["solids"][i]
            self.assertLess((A-a)*(B-b),(X-x)*(Z-z)/2)

    def test_packed_geometry_has_consistent_winding_and_no_duplicate_triangles(self):
        deck=cold_return.load()
        props.bake_props(deck,lambda p,n:(.4,.4,.4),srgb_linear)
        self.assertLess(len(deck["propMeshes"]),len(deck["props"]))
        seen=set()
        for mesh in deck["propMeshes"]:
            vertices=list(props.VERTEX.iter_unpack(b64decode(mesh["vertices"])))
            self.assertTrue(all(0<u<1 and 0<v<1 for *_,u,v,r,g,b in vertices))
            for indices in props.TRIANGLE.iter_unpack(b64decode(mesh["indices"])):
                a,b,c=(vertices[i][:3] for i in indices)
                normal=unit(cross(sub(b,a),sub(c,a)))
                self.assertGreater(dot(normal,vertices[indices[0]][3:6]),.999)
                key=tuple(sorted((a,b,c)))
                self.assertNotIn(key,seen)
                seen.add(key)
        self.assertTrue(seen)

    def test_direct_color_modulates_paint_but_leaves_lenses_lit(self):
        deck=cold_return.load()
        prop=next(p for p in deck["props"] if p["model"]=="tug")
        deck["props"]=[prop]
        def colors(light):
            props.bake_props(deck,lambda p,n:light,srgb_linear)
            data=b64decode(deck["propMeshes"][0]["vertices"])
            return [vertex[-3:] for vertex in props.VERTEX.iter_unpack(data)]
        before=colors((0,0,0))
        after=colors((.8,0,0))
        self.assertTrue(any(a[0]<b[0] for a,b in zip(before,after)))
        self.assertTrue(all(a[1:]==b[1:] for a,b in zip(before,after)))
        self.assertTrue(any(a==b and max(a)>1 for a,b in zip(before,after)))
