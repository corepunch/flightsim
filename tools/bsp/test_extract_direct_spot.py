"""Asset-free sparse direct-light extraction contract."""
import json
import struct
import tempfile
from pathlib import Path
import unittest
from extract_direct_spot import direct_cook, sparse_channel, TILE, RGB_BYTES


def synthetic(*, shifted=0, lit=True, over=False, alias=False, changed_geometry=False,
              sharp=False, indirect=False, empty=False):
    """Two tiny world faces, explicitly separate RGB lightmaps unless aliased."""
    chunks=[bytearray() for _ in range(17)]
    for face in range(2):
        for i,(x,y) in enumerate(((0,0),(2,0),(0,2))):
            ax=10+x+(shifted if face==0 else 0)
            ay=10+y
            if sharp and face==0 and i==1:
                ax+=.3
            qx=x*32+4*32*face
            if changed_geometry and face==0 and i==1:
                qx+=1
            color=(5 if indirect else 4,4,4,255) if face==1 else (4,4,4,255)
            chunks[10]+=struct.pack('<10f4B',qx,y*32,0,x/2,y/2,(ax+.5)/TILE,(ay+.5)/TILE,0,0,1,*color)
        chunks[11]+=struct.pack('<3i',0,1,2)
        f=[0]*26
        f[:8]=[0,-1,1,face*3,3,face*3,3,0 if alias else face]
        chunks[13]+=struct.pack('<26i',*f)
    for page in range(1 if alias else 2):
        chunks[14]+=bytes([4 if empty else 20])*RGB_BYTES
    if lit:
        offset=((10+1)*TILE+(10+1+shifted))*3
        chunks[14][offset:offset+3]=bytes((30,21,24) if over else (16,8,12))
    hdr=bytearray(b'IBSP'+struct.pack('<i',46)+bytes(17*8))
    for i,chunk in enumerate(chunks):
        struct.pack_into('<ii',hdr,8+i*8,len(hdr),len(chunk))
        hdr.extend(chunk)
    return bytes(hdr)


WORLD=json.dumps({'spotlights':[{'origin':[1,1,3],'target':[1,1,0],
                                 'cone':55,'strength':300,'color':[1,1,1]}]}).encode()


class DirectSpotTests(unittest.TestCase):
    def extract(self,base=None,spot=None,empty=None):
        return sparse_channel(base or synthetic(lit=False),
                              spot or synthetic(shifted=1,empty=True),
                              empty or synthetic(lit=False,empty=True),WORLD,0)
    def test_missing_compiler_surface_metadata(self):
        with tempfile.TemporaryDirectory() as work:
            maps = Path(work) / 'baseq3/maps'
            maps.mkdir(parents=True)
            (maps/'world.map').write_text('synthetic')
            (maps/'world.bsp').write_bytes(synthetic())
            with self.assertRaisesRegex(ValueError, 'genuine world.srf'):
                direct_cook(Path(work), WORLD, 0, Path('/synthetic-q3map2'))

    def test_exact_integral_remap(self):
        d=self.extract()
        self.assertEqual(d['faces'],[0])
        self.assertEqual(d['fixture']['origin'],[1,3,-1])
        self.assertEqual(d['fixture']['target'],[1,0,-1])
        self.assertEqual(d['lightmaps'],[{'index':0,'texels':[[11,11,12,4,8]]}])

    def test_geometry_disagrees(self):
        with self.assertRaisesRegex(ValueError,'physical vertex'):
            self.extract(spot=synthetic(shifted=1,changed_geometry=True,empty=True))

    def test_nonintegral_chart(self):
        with self.assertRaisesRegex(ValueError,'integral chart remap'):
            self.extract(spot=synthetic(shifted=1,sharp=True,empty=True))

    def test_baked_total_budget(self):
        with self.assertRaisesRegex(ValueError,'exceeds baked total'):
            self.extract(spot=synthetic(shifted=1,over=True,empty=True))

    def test_no_source_contribution(self):
        with self.assertRaisesRegex(ValueError,'no supported direct'):
            self.extract(spot=synthetic(lit=False,empty=True))

    def test_shared_atlas_ambiguous(self):
        with self.assertRaises(ValueError):
            self.extract(base=synthetic(lit=False,alias=True),
                         spot=synthetic(shifted=1,empty=True),
                         empty=synthetic(lit=False,empty=True))


if __name__=='__main__':
    unittest.main()
