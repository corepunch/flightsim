"""Fast compiler interchange contracts; actual q3map2 tested separately."""
import json
from pathlib import Path
import struct
import tempfile
import unittest
from cook_authored_section import read_section, compare, obj_color, quantize
from partition_authored_section import partition


class AuthoredSectionTests(unittest.TestCase):
    def setUp(self):
        self.tmp = tempfile.TemporaryDirectory()
        self.root = Path(self.tmp.name)
        vertices = [(10.,20.,30.,0.,1.,0.,-410.8125,15.743187),
                    (10.,20.,31.,0.,1.,0.,-409.8125,15.743187),
                    (11.,20.,30.,0.,1.,0.,-410.8125,14.743187),
                    (0.,0.,0.,0.,0.,0.,0.,0.)]
        (self.root/'v').write_bytes(b''.join(struct.pack('<8f',*v) for v in vertices))
        self.colors = [(0.2,.501960784,.749019608,1.),(.8,.4,.101960784,1.),(.301960784,.901960784,.6,1.),(2.,2.,2.,.5)]
        self.write_colors()
        (self.root/'i').write_bytes(struct.pack('<3I',0,1,2))
        self.manifest=self.root/'section.json'
        self.manifest.write_text(json.dumps({'schema':1,'key':0,'origin':[10,20,30],
            'streams':[{'role':'opaque','id':'sample','vertices':'v','colors':'c','selectedTriangles':1,'retainedTriangles':0,'excludedGroups':[],'groups':[{'slot':3,'indices':'i','triangles':1}]}]}))

    def tearDown(self):
        self.tmp.cleanup()

    def write_colors(self):
        (self.root/'c').write_bytes(b''.join(struct.pack('<4f',*row) for row in self.colors))

    def source(self):
        doc,streams=read_section(self.manifest)
        role,rows,colors,groups=streams[0]
        name,tris=groups[0]
        return {'textures/'+name:[tuple(rows[i] for i in tri) for tri in tris]}

    def test_selected_vertices_and_unorm(self):
        # Unused residual index can carry HDR/shader metadata; it must not
        # leak into the authored UNORM section or be rejected by that path.
        expected=self.source()
        self.assertEqual(len(expected),1)
        rows=next(iter(expected.values()))[0]
        self.assertEqual(rows[0][0],(0.,0.,0.))
        self.assertEqual(rows[0][3],(51,128,191,255))
        self.assertEqual(int(obj_color(.501960784)*255),quantize(.501960784))
        self.colors[0]=(0.,2.,0.,1.);self.write_colors()
        with self.assertRaises(ValueError):self.source()

    def test_exact_oriented_triangle(self):
        expected=self.source();name=next(iter(expected));tri=expected[name][0]
        rev=(tri[0],tri[2],tri[1])
        self.assertEqual(compare(expected,{name:[rev]})['triangles'],1)
        self.assertEqual(compare(expected,{name:[rev[1:]+rev[:1]]})['triangles'],1)
        with self.assertRaises(ValueError):compare(expected,{name:[tri]})
        # Even if the source shading normal conflicts with its winding,
        # the imported-model winding convention preserves that source.
        self.assertEqual(compare({name:[rev]},{name:[tri]})['triangles'],1)
        # UV bias and a lost RGB component are rejected, even when geometry
        # and triangle counts are otherwise identical.
        p,n,uv,c=tri[0]
        for row in ((p,n,(uv[0],uv[1]-1),c),(p,n,uv,(c[0],c[1]+1,c[2],c[3]))):
            with self.assertRaises(ValueError):compare(expected,{name:[(row,rev[1],rev[2])]})

    def test_partition_hdr_leaves_exact_source_group(self):
        data=self.manifest.read_bytes()
        original=partition(self.manifest)
        self.assertEqual(original['representability']['selectedTriangles'],1)
        self.colors[0]=(0.,2.,0.,1.);self.write_colors()
        out=partition(self.manifest)
        self.assertEqual(self.manifest.read_bytes(),data)
        self.assertEqual(out['representability']['selectedTriangles'],0)
        self.assertEqual(out['representability']['retainedTriangles'],1)
        self.assertEqual(out['streams'][0]['excludedGroups'][0]['indices'],'i')
        self.assertEqual(out['streams'][0]['excludedGroups'][0]['reason'],'float-color-out-of-unorm8')

    def test_invalid_indices(self):
        (self.root/'i').write_bytes(struct.pack('<3I',0,1,100))
        with self.assertRaises(ValueError):self.source()


if __name__=='__main__':unittest.main()
