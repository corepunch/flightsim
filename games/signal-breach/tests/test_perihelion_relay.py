"""Original second tactical map: source contracts before actual Q3/native proof."""
import hashlib,json,math,os,re,sys,tempfile,unittest
from collections import Counter
from pathlib import Path
from PIL import Image

GAME=Path(__file__).resolve().parents[1]
sys.path.insert(0,str(GAME/'tools'))
import perihelion_relay as orbit
from cold_return_tactics import compile_grid,component,WALKABLE,supported
from cold_return import load as cold_load
from tactical_bsp_cook import build,stage_cook_materials,write_cooked_level
from tactical_scener import export_scener,replay_scener_exports,read_faces
from scener_annulus import indexed_annulus
from make_perihelion_signs import make_signs

SCENER=os.environ.get('COLD_RETURN_SCENER');SCENER_EXPORTS=os.environ.get('PERIHELION_SCENER_EXPORTS')


class RelayContracts(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        cls.level=orbit.load();cls.grid=compile_grid(cls.level,cls.level['actorSlots'],cls.level['enemySlotsPerGate'])
        cls.width=cls.grid['width'];cls.free={(i%cls.width,i//cls.width)for i,t in enumerate(cls.grid['tiles'])if t in WALKABLE}
        cls.start=tuple(cls.grid['units'][0][:2]);cls.destinations={tuple(v[:2])for v in cls.grid['destinations']}
    def point(self,c):return tuple(v+1.5*k for v,k in zip(self.grid['origin'],c))
    def reachable(self,forbidden=frozenset()):return component(self.start,self.free,self.grid['edges'],self.width,forbidden)

    def test_original_connected_ring_and_real_spokes(self):
        self.assertEqual((self.grid['width'],self.grid['height']),(35,35))
        self.assertEqual(len(self.free),547)
        self.assertEqual(self.reachable(),self.free)
        self.assertTrue(self.destinations<=self.free)
        self.assertEqual(len(self.grid['destinations']),5)
        self.assertEqual(hashlib.sha256(json.dumps(self.grid,sort_keys=True,separators=(',',':')).encode()).hexdigest(),'67dc46a8ea1b03b2b2de6a6f43f75d41135836a18ec5ddbb896830795f3c631c')
        self.assertEqual(self.grid['destinations'][-1],self.grid['exit'])
        self.assertEqual(len(self.grid['units']),8)
        self.assertEqual(len({tuple(c[:3])for c in self.grid['units']}),8)
        self.assertEqual([len(x)for x in self.grid['encounters']],[3]*4)
        self.assertEqual([row[:3]for row in self.grid['units']if row[3]], [v[0]for v in self.grid['encounters']])
        self.assertEqual(len(self.level['route']['gates']),4)
        self.assertEqual(self.grid['levels'],1)
        cold=cold_load();self.assertNotEqual(self.grid['tiles'],compile_grid(cold)['tiles'])
        # No fake floor in the four genuinely open quadrants; all real radial
        # bridge cells and the center platform are inside the actual support.
        for x,z in ((-7.5,-7.5),(-7.5,7.5),(7.5,-7.5),(7.5,7.5)):
            self.assertFalse(supported((x,z),(x,z),self.level['deck']))
        for x,z in ((-9,0),(9,0),(0,-9),(0,7.5)):
            self.assertTrue(supported((x,z),(x,z),self.level['deck']))
        # The ring works even if the central platform is completely blocked.
        central={c for c in self.free if max(map(abs,self.point(c)))<5.0}
        self.assertGreater(len(central),8)
        self.assertTrue(self.destinations<=self.reachable(central))
        # Block a cross-section of northern ring: genuine central spokes
        # still give the east destination a route through the same deck.
        north={c for c in self.free if abs(self.point(c)[0])<.1 and self.point(c)[1]<-11.0}
        self.assertGreater(len(north),2)
        self.assertTrue(self.destinations<=self.reachable(north))

    def test_floor_partition_and_clips_are_the_same_physical_support(self):
        deck=self.level['deck']
        for i,a in enumerate(deck):
            for b in deck[i+1:]:self.assertFalse(max(a[0],b[0])<min(a[2],b[2]) and max(a[1],b[1])<min(a[3],b[3]))
        actual=[(r[0],r[2],r[3],r[5])for r in self.level['solids']if r[1]==-.30 and r[4]==0]
        self.assertEqual(actual,[tuple(v)for v in deck])
        self.assertEqual(len(self.level['props']),19)
        self.assertTrue(all(p['solid']in self.level['navBoxes']for p in self.level['props']))
        self.assertEqual(len(self.level['signs']),4)
        # Distinct fixed-aspect flush trim skins exactly partition original
        # support. No second opaque floor or lost physical patch.
        skins=[r for r in self.level['art']if r[0].startswith(('andromeda-floor/','andromeda-trim/')) and r[3]<0 and r[6]==0]
        rectangles=[(r[2],r[4],r[5],r[7])for r in skins]
        area=lambda r:(r[2]-r[0])*(r[3]-r[1])
        self.assertAlmostEqual(sum(map(area,rectangles)),sum(map(area,deck)),places=6)
        self.assertGreater(sum(r[1]=='deckTrim'for r in skins),80)
        for i,a in enumerate(rectangles):
            for b in rectangles[i+1:]:
                self.assertFalse(max(a[0],b[0])<min(a[2],b[2])-1e-7 and max(a[1],b[1])<min(a[3],b[3])-1e-7)
        for x,z in map(self.point,self.free):self.assertTrue(supported((x,z),(x,z),deck))

    def test_original_cold_return_unchanged_shared_cook_sidecar(self):
        # The existing shipped sidecar retains the original exact authoring
        # inputs: no level catalog migration rewrites its tactical board.
        old=json.loads((GAME/'environment/cold-return/battlefield.json').read_text())
        cold=cold_load();self.assertEqual(compile_grid(cold),old['tactics'])
        colors={e['material']:[.7,.8,1.] for e in cold['emitters']}
        world,side,ase=build(cold,colors)
        self.assertEqual(side,old)
        self.assertEqual(hashlib.sha256(ase.encode()).hexdigest(),'2dfd6ae31fd6a98ea6f6667347dd2a4d794f1043f89e5292651cf633497973fe')

    def test_explicit_mission_catalog_and_compiled_pair_if_present(self):
        catalog=json.loads((GAME/'environment/levels.json').read_text())
        self.assertEqual(catalog['schema'],1)
        self.assertEqual(catalog['default'],'cold-return')
        self.assertEqual([row['id']for row in catalog['levels']],['cold-return','perihelion-relay'])
        toolbar=json.loads((GAME/'ui/screens/breach-tactics.json').read_text())['children'][0]
        buttons=[node for node in toolbar['children']if node['type']=='Button']
        self.assertTrue(all(node.get('icon')for node in buttons))
        self.assertEqual(next(node['icon']for node in buttons if node['action']=='missions'),'missions')
        new=GAME/'environment/perihelion-relay'; bsp=new/'perihelion-relay.bsp';side=new/'battlefield.json'
        self.assertEqual(bsp.exists(),side.exists(),'A compiled level and its sidecar are one unit')
        if bsp.exists():
            meta=json.loads(side.read_text());self.assertEqual(meta['levelID'],'perihelion-relay')
            self.assertEqual(meta['bspSHA256'],hashlib.sha256(bsp.read_bytes()).hexdigest())
            self.assertEqual(meta['tactics'],self.grid)

    def test_output_basename_is_independent_of_material_filename(self):
        # Exercise only the actual final writer, not a purported compiler.
        # A non-emissive last material has no '-emit' filename, which once
        # overwrote the requested level basename after a long, valid Q3 bake.
        lib=GAME.parents[1]/'resources/industrial-surfaces'
        registry=json.loads((lib/'materials.json').read_text())
        with tempfile.TemporaryDirectory()as tmp:
            out=Path(tmp);stage_cook_materials(self.level,lib,registry,out/'textures','perihelion')
            fixture=b'IBSP'+bytes(140);side={'levelID':'perihelion-relay'}
            write_cooked_level(out/'level','perihelion-relay',fixture,side)
            self.assertEqual((out/'level/perihelion-relay.bsp').read_bytes(),fixture)
            self.assertEqual(json.loads((out/'level/battlefield.json').read_text())['bspSHA256'],hashlib.sha256(fixture).hexdigest())
            self.assertNotIn('bspSHA256',side)
            with self.assertRaisesRegex(ValueError,'basename'):write_cooked_level(out/'level','../other',fixture,side)
            with self.assertRaisesRegex(ValueError,'actual Q3'):write_cooked_level(out/'level','bad',b'',side)

    def test_wall_signs_have_no_backing_panel(self):
        with tempfile.TemporaryDirectory() as tmp:
            root=Path(tmp);make_signs(root)
            self.assertEqual({p.stem for p in root.glob('*.png')},{row[0]for row in self.level['signs']})
            for p in root.glob('*.png'):
                with Image.open(p)as image:
                    self.assertEqual(image.mode,'RGBA');self.assertEqual(image.size,(384,60))
                    self.assertEqual(image.getchannel('A').getextrema(),(0,255))
                    self.assertEqual(image.getpixel((0,0))[3],0)

    def test_annular_source_is_a_closed_tube_without_center_fans(self):
        samples=[(5.,-2.),(7.,-2.),(7.,-.5),(5.,-.5)]
        vertices,faces=indexed_annulus(samples,24)
        self.assertEqual(len(vertices),96);self.assertEqual(len(faces),96)
        self.assertEqual(len(set(vertices)),96)
        self.assertGreaterEqual(min(math.hypot(p[0],p[2])for p in vertices),5-1e-8)
        edges=Counter(tuple(sorted((a,b)))for row in faces for a,b in zip(row,row[1:]+row[:1]))
        self.assertTrue(all(n==2 for n in edges.values()))
        self.assertEqual(len(faces)-len(edges)+len(vertices),0)  # closed annulus genus one
        with self.assertRaisesRegex(ValueError,'strictly positive'):indexed_annulus([(0.,0.),(1.,0.),(1.,1.)],24)

    @unittest.skipUnless(SCENER or SCENER_EXPORTS,'Set COLD_RETURN_SCENER or PERIHELION_SCENER_EXPORTS for actual original Scener source export')
    def test_real_scener_shapes_and_new_q3_input(self):
        with tempfile.TemporaryDirectory() as tmp:
            directory=Path(SCENER_EXPORTS)if SCENER_EXPORTS else Path(tmp)
            static=replay_scener_exports(self.level,directory)if SCENER_EXPORTS else export_scener(self.level,SCENER,directory)
            faces,lights,receipts=static
            self.assertEqual(len(receipts),3);self.assertEqual(len(faces),4036);self.assertEqual(len(lights),2)
            self.assertTrue(all(r['contactVertices']>0 for r in receipts))
            hull,_,_,_=read_faces(directory/'PerihelionHull.obj')
            core,_,_,_=read_faces(directory/'PerihelionCore.obj')
            radius=lambda p:math.hypot(p[0],p[2])
            self.assertGreaterEqual(min(radius(p)for _,tri,_ in hull for p in tri),16.3)
            self.assertFalse(any(min(map(radius,tri))<1 and max(map(radius,tri))>5 for _,tri,_ in core))
            colors={e['material']:[.7,.8,1.]for e in self.level['emitters']};colors['lights/strip-cyan']=[.3,.7,1.]
            world,side,ase=build(self.level,colors,prefix='perihelion',scener=static)
            self.assertEqual(side['tactics'],self.grid);self.assertEqual(side['levelID'],'perihelion-relay')
            self.assertEqual(side['orbitalBackdrop'],self.level['orbitalBackdrop']);self.assertEqual(side['spots'],self.level['spots'])
            self.assertEqual(len(world['clip_boxes']),len(self.level['solids']))
            self.assertEqual(world['modelEntity'],'models/perihelion.ase')
            self.assertTrue(all(k.startswith('perihelion/')for k in side['shaders']))
            self.assertEqual({side['shaders'][k] for k in side['propPaint']},{'industrial/prop-detail'})
            self.assertEqual(side['bakeRecipe'],self.level['bakeRecipe'])
            self.assertEqual(set(world['vertexModelNames']),set(side['propPaint']))
            self.assertTrue(all(not k.startswith('perihelion/floor_')for k in world['vertexModelNames']))
            self.assertGreater(world['sun'][2],0)  # actual warm exterior key above deck
            self.assertLess(world['ambient'],.05)
            self.assertEqual(side['bakeRecipe']['radiosityBounces'],4)
            self.assertLess(sum(map(int,re.findall(r'\*MESH_NUMFACES (\d+)',ase))),35000)
            self.assertEqual(len(world['spotlights']),36)
            self.assertEqual(len(self.level['spots']),30)
            self.assertEqual(len(world['clip_boxes']),114)
            self.assertTrue(world['singleSky'])
            self.assertGreater(len(world['solids']),40)
            with self.assertRaisesRegex(ValueError,'explicitly exported'):build(self.level,colors,prefix='perihelion')


if __name__=='__main__':unittest.main()
