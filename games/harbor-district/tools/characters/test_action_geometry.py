"""Synthetic disjoint, intersecting, coplanar and broad-phase fixtures."""
import unittest
import numpy as np
from action_geometry import TriangleGrid, triangle_overlaps, projected_support_clearance

class GeometryTests(unittest.TestCase):
    def test_intersections_and_parallel_planes(self):
        tri=np.array([[0.,0,0],[1,0,0],[0,1,0]])
        cross=np.array([[.2,.2,-1],[.2,.2,1],[.6,.2,0]])
        self.assertTrue(triangle_overlaps(tri[None],cross[None])[0])
        self.assertFalse(triangle_overlaps(tri[None],(tri+[0,0,.01])[None])[0])
        self.assertTrue(triangle_overlaps(tri[None],(tri+[.25,.25,0])[None])[0])
        # Same plane and overlapping AABB, but triangles lie on opposite sides.
        outer=np.array([[.8,.8,0],[1.4,.8,0],[.8,1.4,0]])
        self.assertFalse(triangle_overlaps(tri[None],outer[None])[0])

    def test_grid_matches_all_pairs(self):
        rng=np.random.default_rng(42);a=rng.normal(size=(25,3,3));b=rng.normal(size=(31,3,3))
        i,j=np.meshgrid(np.arange(len(a)),np.arange(len(b)),indexing='ij');i=i.ravel();j=j.ravel()
        expected=set(zip(i[triangle_overlaps(a[i],b[j])],j[triangle_overlaps(a[i],b[j])]))
        for cell in (.15,.9,2):
            found=set(map(tuple,TriangleGrid(a,cell).contacts(b)))
            self.assertEqual(found,expected)

    def test_actual_support_projection(self):
        floor=np.array([[[0.,0,0],[1,.2,0],[0,0,1]]])
        actor=np.array([[[.1,.3,.1],[.6,.15,.1],[.2,.3,.5]]])
        self.assertAlmostEqual(projected_support_clearance(actor,floor),.03,places=7)
        self.assertAlmostEqual(projected_support_clearance(actor-[0,.04,0],floor),-.01,places=7)
        self.assertTrue(np.isinf(projected_support_clearance(actor+[2,0,0],floor)))
        # Actor projected edge crossing the physical support although its
        # projected vertices lie outside. Use actual triangle intersection.
        crossing=np.array([[[-.5,-.05,.2],[1.5,-.05,.2],[.5,.1,-.5]]])
        self.assertLess(projected_support_clearance(crossing,floor),-.1)

    def test_nonfinite_and_degenerate(self):
        with self.assertRaises(ValueError):TriangleGrid(np.zeros((1,2,3)))
        with self.assertRaises(ValueError):TriangleGrid(np.full((1,3,3),float('nan')))
        d=np.zeros((1,3,3));self.assertFalse(triangle_overlaps(d,d)[0]);self.assertEqual(len(TriangleGrid(d).contacts(d)),0)

if __name__=='__main__':unittest.main()
