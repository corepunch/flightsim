"""Fast deterministic City residual packet tests, no native renderer."""
from pathlib import Path
import hashlib
import tempfile
import unittest
import struct
from pack_authored_sections import compact_residual


def sha(b):return hashlib.sha256(b).hexdigest()


class SectionResidualTests(unittest.TestCase):
    def test_exact_residual_and_original_slot_order(self):
        with tempfile.TemporaryDirectory() as d:
            p=Path(d);out=p/'out';out.mkdir()
            verts=b''.join(struct.pack('<8f',float(i),0,1,1,0,0,.1,.2)for i in range(6))
            colors=b''.join(struct.pack('<4f',.25,2.,.5,float(i))for i in range(6))
            (p/'v').write_bytes(verts);(p/'c').write_bytes(colors)
            triples={7:(0,1,2),75:(3,4,5),4:(5,4,3)};groups={}
            for k,tri in triples.items():
                b=struct.pack('<3I',*tri);name=str(k);(p/name).write_bytes(b)
                groups[k]={'slot':k,'indices':name,'sha256':sha(b),'triangles':1}
            source={'id':'building-shell','role':'shell','palette':'building','vertexCount':6,
                    'vertices':'v','verticesSHA256':sha(verts),'colors':'c','colorsSHA256':sha(colors),
                    'selectedTriangles':1,'retainedTriangles':2,'groups':[groups[7]],
                    'excludedGroups':[dict(groups[75],reason='decal'),dict(groups[4],reason='damage-sensitive')]}
            residual=compact_residual(p/'manifest.json',source,out)
            self.assertEqual(residual['vertexCount'],3)
            self.assertEqual(residual['sharedSourceVertices'],0)
            self.assertEqual((out/residual['vertices']).read_bytes(),verts[3*32:])
            self.assertEqual((out/residual['colors']).read_bytes(),colors[3*16:])
            self.assertEqual([g['slot']for g in residual['groups']],[4,75])
            self.assertEqual([struct.unpack('<3I',(out/g['indices']).read_bytes())for g in residual['groups']],[(2,1,0),(0,1,2)])
            self.assertFalse(residual['groups'][1]['castsShadow']);self.assertEqual(residual['groups'][1]['renderingOrder'],2)
            self.assertNotIn('building-shell-slot-007.indices.u32',[f.name for f in out.iterdir()])
            source['colorsSHA256']='0'*64
            with self.assertRaises(ValueError):compact_residual(p/'manifest.json',source,out)


if __name__=='__main__':unittest.main()
