"""Small actual v46 records, including non-position constraints and shared edges."""
import hashlib
import struct
import unittest
import numpy as np
from patch_grids import HEAD, plan, overlay


def surface(x0=0,x1=1,y0=0,y1=1,fn=None):
    out=[]
    for j in range(3):
        for i in range(3):
            u,v=i/2,j/2;x=x0+(x1-x0)*u;y=y0+(y1-y0)*v
            z,s,t,l,n,c=fn(i,j,u,v) if fn else (0,u,v,(u,v),(0,0,1),(255,255,255,255))
            out.append((32*x,32*y,32*z,s,t,*l,*n,*c))
    return out


def bsp(surfaces):
    lumps=[b'']*17;vs=b'';fs=b''
    for k,data in enumerate(surfaces):
        vs+=b''.join(struct.pack('<10f4B',*r) for r in data)
        f=[0]*26;f[2]=2;f[3]=9*k;f[4]=9;f[7]=0;f[24:26]=(3,3);fs+=struct.pack('<26i',*f)
    lumps[7]=struct.pack('<6f4i',0,0,0,64,64,64,0,len(surfaces),0,0)
    lumps[10]=vs;lumps[13]=fs
    o=8+8*17;header=b'IBSP'+struct.pack('<I',46)
    for x in lumps:header+=struct.pack('<II',o,len(x));o+=len(x)
    return header+b''.join(lumps)


def levels(payload):
    return [(1<<(code&3),1<<((code>>2)&3)) for code in payload[HEAD.size:]]


class Grids(unittest.TestCase):
    def test_affine_and_digest(self):
        src=bsp([surface()]);pkt,rr=plan(src);self.assertEqual(levels(pkt),[(1,1)])
        self.assertEqual(HEAD.unpack_from(pkt),(b'Q3PG',1,HEAD.size,32.,1,hashlib.sha256(src).digest(),hashlib.sha256(pkt[HEAD.size:]).digest()))
        self.assertEqual(rr['curveTriangles'],2)
    def test_saddle_has_two_straight_axes_but_needs_subdivision(self):
        def fn(i,j,u,v):return (.5*u*v,u,v,(u,v),(0,0,1),(255,255,255,255))
        pkt,_=plan(bsp([surface(fn=fn)]));self.assertNotEqual(levels(pkt),[(1,1)])
    def test_diffuse_uv_alone_can_force_a_dense_axis(self):
        def fn(i,j,u,v):return (0,u+(.6 if i==1 else 0),v,(u,v),(0,0,1),(255,255,255,255))
        pkt,r=plan(bsp([surface(fn=fn)]));u,v=levels(pkt)[0]
        self.assertEqual(v,1);self.assertGreater(u,1);self.assertLessEqual(r['maximumDeviation'][1],.5/512)
    def test_reversed_edge_across_distinct_faces(self):
        def fn(i,j,u,v):return (0,u+(.4 if i==1 else 0),v,(u,v),(0,0,1),(255,255,255,255))
        # Their y=1 edges coincide with opposite u orientation.
        pkt,_=plan(bsp([surface(fn=fn),surface(1,0,1,2)]));a,b=levels(pkt)
        self.assertEqual(a[0],b[0]);self.assertGreater(a[0],1)
    def test_lightmap_curve_cannot_be_flattened(self):
        def fn(i,j,u,v):return (0,u,v,(u,v+(.4 if j==1 else 0)),(0,0,1),(255,255,255,255))
        pkt,r=plan(bsp([surface(fn=fn)]));u,v=levels(pkt)[0]
        self.assertEqual(u,1);self.assertGreater(v,1);self.assertLessEqual(r['maximumDeviation'][2],.35)
    def test_unlit_vertex_color_cannot_be_flattened(self):
        def fn(i,j,u,v):return (0,u,v,(u,v),(0,0,1),(255 if i==1 else 0,10,20,255))
        raw=bytearray(bsp([surface(fn=fn)]));faceAt=struct.unpack_from('<i',raw,8+13*8)[0]
        struct.pack_into('<i',raw,faceAt+7*4,-1)  # vertex-lit instead of a lightmap
        pkt,r=plan(bytes(raw));u,v=levels(pkt)[0]
        self.assertGreater(u,1);self.assertEqual(v,1);self.assertLessEqual(r['maximumDeviation'][4],1)
    def test_normal_change_alone_can_prevent_flattening(self):
        def fn(i,j,u,v):return (0,u,v,(u,v),(.8 if i==1 else 0,0,1),(255,255,255,255))
        pkt,r=plan(bsp([surface(fn=fn)]));u,v=levels(pkt)[0]
        self.assertGreater(u,1);self.assertEqual(v,1);self.assertLessEqual(r['maximumDeviation'][3],.025)
    def test_submillimetre_seams_across_materials_share_levels(self):
        def fn(i,j,u,v):return (0,u+(.4 if i==1 else 0),v,(u,v),(0,0,1),(255,255,255,255))
        pkt,_=plan(bsp([surface(fn=fn),surface(1.0001,.0001,1.0001,2.0001)]))
        a,b=levels(pkt);self.assertEqual(a[0],b[0]);self.assertGreater(a[0],1)
    def test_two_subedges_meet_long_patch(self):
        pkt,r=plan(bsp([surface(),surface(0,.5,1,2),surface(.5,1,1,2)]))
        self.assertEqual([u for u,v in levels(pkt)],[8,8,8]);self.assertGreater(r['ambiguousEdgeOwnersKeptAtEight'],0)
    def test_anisotropic_crossings_are_not_just_fine_vertices(self):
        ids,w=overlay(2,8);self.assertGreater(len(ids),81)
        self.assertTrue(np.allclose(w.sum(axis=1),0))
    def test_empty_and_malformed(self):
        self.assertEqual(plan(bsp([]))[0],b'')
        with self.assertRaises((ValueError,struct.error)):plan(b'wrong')
        with self.assertRaises((ValueError,struct.error)):plan(bsp([surface()])[:-50])


if __name__=='__main__':unittest.main()
