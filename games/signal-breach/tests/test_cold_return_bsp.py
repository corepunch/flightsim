"""Checks for the shipped binary, independently of the Q3 compiler."""
import array, json, math, os, struct, sys, unittest
from collections import Counter
from pathlib import Path
ROOT=Path(__file__).resolve().parents[3]
sys.path.insert(0,str(ROOT/'games/signal-breach/tools'))
from cold_return import load
from cold_return_tactics import compile_grid, CONTACT_HEIGHT, UNIT_RADIUS, DIRECTIONS, CELL, swept_interval

class Compiled:
    def __init__(self,path):
        blob=path.read_bytes()
        assert struct.unpack_from('<4sI',blob)==(b'IBSP',46)
        self.lumps=[]
        for start,size in struct.iter_unpack('<II',blob[8:8+17*8]):
            assert start%4==0 and start+size<=len(blob)
            self.lumps.append(memoryview(blob)[start:start+size])
        self.shaders=[(name.split(bytes(1),1)[0].decode(),flags,contents) for name,flags,contents in self.rows(1,'64sii')]
        self.verts=list(self.rows(10,'10f4B'));self.faces=list(self.rows(13,'8i72x'))
        self.solid=[]
        planes=list(self.rows(2,'4f'));sides=list(self.rows(9,'ii'));brushes=list(self.rows(8,'iii'))
        world=next(self.rows(7,'6f4i'))
        for first,count,shader in brushes[world[-2]:world[-2]+world[-1]]:
            if not self.shaders[shader][2]&0x10001:continue
            lo,hi=[-math.inf]*3,[math.inf]*3
            for i,_ in sides[first:first+count]:
                *n,d=planes[i];assert n.count(0.)==2, 'expected authored axial collision'
                j=next(j for j,k in enumerate(n) if k); (hi if n[j]>0 else lo)[j]=d/32/n[j]
            self.solid.append((self.shaders[shader][0],(lo[0],lo[2],-hi[1],hi[0],hi[2],-lo[1])))
    def rows(self,i,fmt):return struct.iter_unpack('<'+fmt,self.lumps[i])
    def open_edges(self,grid):
        solid=[(name,(x,z,X,Z)) for name,(x,y,z,X,Y,Z) in self.solid if y<=CONTACT_HEIGHT<=Y]
        errors=[];n=0
        for i,mask in enumerate(grid['edges']):
            if grid['tiles'][i] not in '.E':continue
            x,z=i%grid['width'],i//grid['width'];p=(grid['origin'][0]+CELL*x,grid['origin'][1]+CELL*z)
            for k,(dx,dz) in enumerate(DIRECTIONS[:2]):
                if mask&1<<k:continue
                q=p[0]+CELL*dx,p[1]+CELL*dz;n+=1
                for name,r in solid:
                    if swept_interval(p,q,r,UNIT_RADIUS-.004) is not None:
                        errors.append((x,z,k,name,r))
        return n,errors

class ProductionBSP(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        bundle=ROOT/'games/signal-breach/environment/cold-return'
        cls.b=Compiled(Path(os.getenv('BSP_FILE',bundle/'cold-return.bsp')))
        cls.meta=json.loads(Path(os.getenv('BSP_SIDECAR',bundle/'battlefield.json')).read_text())
        cls.grid=cls.meta['tactics']

    def test_authored_campaign_not_a_replacement_board(self):
        src=load()
        self.assertEqual(self.grid,compile_grid(src))
        self.assertEqual(self.meta['route'],src['route'])
        self.assertEqual(self.grid['destinations'],[[4,19,0],[24,9,0],[31,22,0],[49,12,0]])
        self.assertEqual(self.grid['exit'],self.grid['destinations'][-1])
        self.assertEqual(self.meta['unitsPerMeter'],32)
        self.assertFalse(any(k in self.meta for k in ('art','solids','props','mesh','radiosity')))

    def test_complete_real_geometry_lightmaps_pvs(self):
        b=self.b; roles=self.meta['shaders']; paints=self.meta['propPaint']
        rows,num=struct.unpack_from('<ii',b.lumps[16]);self.assertEqual(rows*num,len(b.lumps[16])-8)
        seen=[sum(byte.bit_count() for byte in b.lumps[16][8+i*num:8+(i+1)*num]) for i in range(rows)]
        self.assertGreater(rows,1);self.assertLess(min(seen),rows)
        self.assertGreater(max(seen),min(seen))
        n_pages=len(b.lumps[14])//(128*128*3);self.assertGreater(n_pages,1)
        self.assertEqual(len(b.lumps[14]),n_pages*128*128*3)
        # Some importer diagnostics refer to intermediates, not the emitted IBSP.
        # Each actual vertex entering the runtime still needs a unit normal.
        self.assertTrue(all(.99 < math.sqrt(sum(x*x for x in v[7:10])) < 1.01 for v in b.verts))
        visible=set();tiled=set();pages=set();luxels=[]
        indices=array.array('i');indices.frombytes(b.lumps[11])
        if sys.byteorder!='little':indices.byteswap()
        for shader,_,kind,first,count,idx,icount,page in b.faces:
            name,flags,_=b.shaders[shader]
            if flags&(4|128) or kind not in (1,2,3):continue
            self.assertTrue(name.startswith('textures/'));role=name[9:];self.assertIn(role,roles)
            self.assertTrue(0<=page<n_pages,(role,page));pages.add(page);visible.add(role)
            self.assertTrue(icount>0 and icount%3==0)
            self.assertTrue(all(0<=i<count for i in indices[idx:idx+icount]))
            verts=b.verts[first:first+count]
            self.assertTrue(all(0<=v[5]<=1 and 0<=v[6]<=1 for v in verts))
            if max(v[3] for v in verts)-min(v[3] for v in verts)>.1 or max(v[4] for v in verts)-min(v[4] for v in verts)>.1:tiled.add(role)
            if 'floor_' in role:
                u,v=verts[0][5:7];j=(page*128*128+int(v*128)*128+int(u*128))*3
                luxels.append(sum(b.lumps[14][j:j+3])//3)
        self.assertEqual(visible,set(roles));self.assertEqual(pages,set(range(n_pages)))
        self.assertTrue(set(paints)<=tiled);self.assertGreater(len(paints),15)
        self.assertTrue(any(lens for rgb,lens in paints.values()))
        self.assertGreater(max(luxels)-min(luxels),40)
        self.assertGreater(len(set(luxels)),24)

    def test_clearance_every_legal_grid_edge_and_physical_support(self):
        b=self.b;g=self.grid;n,errors=b.open_edges(g)
        self.assertGreater(n,900);self.assertFalse(errors,errors[:6])
        for i,t in enumerate(g['tiles']):
            if t not in '.E':continue
            x=g['origin'][0]+i%g['width']*CELL;z=g['origin'][1]+i//g['width']*CELL
            supports=[h for _,(l,bot,f,r,h,k) in b.solid if l<=x<=r and f<=z<=k and h<CONTACT_HEIGHT]
            self.assertTrue(supports and abs(max(supports))<.03,(x,z,supports))
        # Actual reactor pit bottom, not a cosmetic texture or a second floor.
        pit=next(row for row in load()['solids'] if row[4]<-4 and row[3]-row[0]>8)
        self.assertTrue(any(max(abs(a-c) for a,c in zip(pit,r))<.01 for _,r in b.solid))
        # Above-ground physical interlock between the authored route and BSP at fire height.
        high=[r for name,r in b.solid if name.endswith('_solidclip') and r[1]<1.26<r[4]]
        self.assertGreater(len(high),30)
    
if __name__=='__main__':unittest.main()
