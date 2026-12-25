"""Independent compiled Perihelion BSP oracle; requires the actual cooked pair.

Run against an isolated candidate via PERIHELION_BSP_DIR before staging it.
Source tests may run before a cook; this compiled-world test cannot.
"""
import array,hashlib,json,math,os,struct,sys,unittest
from pathlib import Path
from test_cold_return_bsp import Compiled
from cold_return_tactics import CELL,CONTACT_HEIGHT,SIGHT_HEIGHT,DIRECTIONS,UNIT_RADIUS,swept_interval,compile_grid
import perihelion_relay as orbit

GAME=Path(__file__).resolve().parents[1]


class CompiledPerihelion(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        bundle=Path(os.environ.get('PERIHELION_BSP_DIR',GAME/'environment/perihelion-relay'))
        cls.path=bundle/'perihelion-relay.bsp';cls.meta=json.loads((bundle/'battlefield.json').read_text());cls.b=Compiled(cls.path)
        cls.grid=cls.meta['tactics'];cls.plan=orbit.load()

    def test_exact_paired_world_and_board(self):
        self.assertEqual(self.meta['levelID'],'perihelion-relay')
        self.assertEqual(self.meta['bspSHA256'],hashlib.sha256(self.path.read_bytes()).hexdigest())
        self.assertEqual(self.grid,compile_grid(self.plan,self.plan['actorSlots'],self.plan['enemySlotsPerGate']))
        self.assertEqual(self.meta['orbitalBackdrop'],self.plan['orbitalBackdrop'])
        self.assertEqual(self.meta['bakeRecipe'],self.plan['bakeRecipe'])
        self.assertEqual(self.meta['route'],self.plan['route'])
        self.assertEqual(self.meta.get('surfacePalette'),self.plan['surfacePalette'])
        sys.path.insert(0,str(GAME.parents[1]/'tools/art'))
        from level_surface_palette import resolve,pins
        lib=GAME.parents[1]/'resources/industrial-surfaces';overlay=GAME/'environment/perihelion-relay/surfaces'
        self.assertEqual(self.meta.get('surfacePins'),pins(resolve(set(self.meta['shaders'].values()),lib,overlay,lib)))
        self.assertEqual(self.meta['unitsPerMeter'],32)
        self.assertFalse(any(k in self.meta for k in ('art','solids','props','mesh','radiosity')))

    def test_every_real_floor_and_move_and_sight_edge(self):
        b,g=self.b,self.grid;w,h=g['width'],g['height']
        n,errors=b.open_edges(g);self.assertGreater(n,850);self.assertFalse(errors,errors[:8])
        point=lambda x,z:(g['origin'][0]+x*CELL,g['origin'][1]+z*CELL)
        opaque=[(l,f,r,k)for _,(l,bot,f,r,top,k)in b.solid if bot<=SIGHT_HEIGHT<=top]
        visible=0;blocked=0
        for i,t in enumerate(g['tiles']):
            if t not in '.EC':continue
            x,z=i%w,i//w;p=point(x,z)
            if t in '.E':
                floors=[top for _,(l,bot,f,r,top,k)in b.solid if l<=p[0]<=r and f<=p[1]<=k and top<CONTACT_HEIGHT]
                self.assertTrue(floors and abs(max(floors))<.03,(x,z,floors))
            for d,(dx,dz)in enumerate(DIRECTIONS[:2]):
                X,Z=x+dx,z+dz
                if not(0<=X<w and 0<=Z<h)or g['tiles'][Z*w+X]not in '.EC':continue
                q=point(X,Z);actual=any(swept_interval(p,q,r)is not None for r in opaque)
                expected=bool(g['sightEdges'][i]&(1<<d));self.assertEqual(actual,expected,(x,z,d,p,q))
                visible+=not actual;blocked+=actual
        self.assertGreater(visible,850)
        solid=[(l,f,r,k)for _,(l,bot,f,r,top,k)in b.solid if bot<=CONTACT_HEIGHT<=top]
        def edge(x,z,d):
            X,Z=x+DIRECTIONS[d][0],z+DIRECTIONS[d][1]
            return 0<=X<w and 0<=Z<h and g['tiles'][z*w+x]in '.E' and g['tiles'][Z*w+X]in '.E' and not(g['edges'][z*w+x]&(1<<d))
        diagonals=0
        for z in range(h):
            for x in range(w):
                for dx,d in ((1,1),(-1,3)):
                    if not(edge(x,z,d)and edge(x,z,2)and edge(x+dx,z,2)and edge(x,z+1,d)):continue
                    p,q=point(x,z),point(x+dx,z+1);diagonals+=1
                    self.assertFalse(any(swept_interval(p,q,r,UNIT_RADIUS-.004)is not None for r in solid),(p,q))
        self.assertEqual(diagonals,702)
        # Four intentional through-apertures, no cosmetic dark floor/brush.
        for p in ((-7.5,-7.5),(-7.5,7.5),(7.5,-7.5),(7.5,7.5)):
            self.assertFalse(any(l<=p[0]<=r and f<=p[1]<=k and top>=-.32 and bot<=.02
                for _,(l,bot,f,r,top,k)in b.solid),p)
        print(f'physical movement edges={n}+{diagonals} diagonals, adjacent open/blocked sight={visible}/{blocked}',flush=True)

    def test_real_baked_faces_atlas_lightmaps_and_visibility(self):
        b=self.b;roles=self.meta['shaders'];paints=self.meta['propPaint']
        clusters,row=struct.unpack_from('<ii',b.lumps[16]);self.assertEqual(clusters*row,len(b.lumps[16])-8)
        self.assertGreater(clusters,1)
        seen=[sum(bin(byte).count('1')for byte in b.lumps[16][8+i*row:8+(i+1)*row])for i in range(clusters)]
        self.assertLess(min(seen),max(seen));self.assertLess(min(seen),clusters)
        n_pages=len(b.lumps[14])//(128*128*3);self.assertGreater(n_pages,1);self.assertEqual(len(b.lumps[14]),n_pages*128*128*3)
        indices=array.array('i');indices.frombytes(b.lumps[11]);
        if sys.byteorder!='little':indices.byteswap()
        visible=set();pages=set();floor_brightness=[];props=0;prop_triangles=0;prop_colors=set()
        for shader,_,kind,first,count,idx,icount,page in b.faces:
            name,flags,_=b.shaders[shader]
            if flags&(4|128)or kind not in (1,2,3):continue
            self.assertTrue(name.startswith('textures/'));role=name[9:];self.assertIn(role,roles)
            visible.add(role)
            if role in paints:self.assertLess(page,0,(role,page))
            else:self.assertTrue(0<=page<n_pages,(role,page));pages.add(page)
            self.assertTrue(icount>0 and icount%3==0)
            self.assertTrue(all(0<=i<count for i in indices[idx:idx+icount]))
            verts=b.verts[first:first+count]
            if role not in paints:self.assertTrue(all(0<=v[5]<=1 and 0<=v[6]<=1 for v in verts))
            self.assertTrue(all(.99<math.sqrt(sum(x*x for x in v[7:10]))<1.01 for v in verts))
            if role in paints:
                props+=1;prop_triangles+=icount//3;prop_colors.update(v[10:13]for v in verts)
            if role.startswith('perihelion/floor_'):
                for _,_,_,_,_,u,v,*_ in verts[:9]:
                    j=(page*128*128+min(127,int(v*128))*128+min(127,int(u*128)))*3
                    floor_brightness.append(sum(b.lumps[14][j:j+3])//3)
        self.assertEqual(visible,set(roles));self.assertEqual(pages,set(range(n_pages)))
        self.assertTrue(set(paints)<=visible);self.assertGreater(prop_triangles,4000)
        self.assertGreater(len(prop_colors),32);self.assertTrue(any(max(c)-min(c)>3 for c in prop_colors))
        self.assertTrue(any(max(c)>40 for c in prop_colors));self.assertTrue(any(max(c)<180 for c in prop_colors))
        self.assertTrue(any(lens for rgb,lens in paints.values()))
        self.assertGreater(len(set(floor_brightness)),24);self.assertGreater(max(floor_brightness)-min(floor_brightness),40)
        print(f'actual PVS={clusters} lightmap pages={n_pages} vertex-lit prop surfaces={props} triangles={prop_triangles} vertex RGB values={len(prop_colors)} shaders={len(roles)}',flush=True)


if __name__=='__main__':unittest.main()
