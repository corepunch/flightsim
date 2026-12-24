"""Independent synthetic kinematic fixtures, no assets or external input."""
import unittest
import numpy as np
from action_retarget import Rig,Retarget,rotation_between,rigid,solve_chain,blend_pose,transfer_relative_rotation,smooth_state_path,smooth_state_path_lazy


def fixture(points,names=('base','upper','middle','end','tip')):
    B=np.broadcast_to(np.eye(4),(len(points),4,4)).copy()
    B[:,:3,3]=points
    return Rig(names,(-1,0,1,2,3)[:len(points)],B)


class RetargetTests(unittest.TestCase):
    def test_alignment_and_target_lengths(self):
        source=fixture([[0,0,0],[0,1,0],[1,1,0],[2,1,0],[2.5,1,0]])
        target=fixture([[0,0,0],[0,2,0],[0,3.5,0],[0,5.25,0],[0,5.5,0]])
        transform=source.local.copy()
        transform[1,:3,:3]=rotation_between([1,0,0],[0,0,1])
        G=source.world(transform)
        mapping={'upper':'upper','middle':'middle','base':'base'}
        result=Retarget(source,target,mapping,{'upper':('middle','middle'),'middle':('end','end')}).pose(G)
        for a,b in [(1,2),(2,3)]:
            expected=(G[b,:3,3]-G[a,:3,3])/np.linalg.norm(G[b,:3,3]-G[a,:3,3])
            direction=result[b,:3,3]-result[a,:3,3]
            np.testing.assert_allclose(direction/np.linalg.norm(direction),expected,atol=1e-8)
        np.testing.assert_allclose(target.local_pose(result)[:,:3,3],target.local[:,:3,3],atol=1e-8)

    def test_ik_exact_reach_and_descendants(self):
        rig=fixture([[0,0,0],[0,1,0],[0.2,2,0],[0,3,0],[0,3.2,0]])
        endpoint=np.array([.7,2.1,.3]);G,miss=solve_chain(rig,rig.bind,('upper','middle','end'),endpoint)
        self.assertAlmostEqual(miss,0,places=8)
        np.testing.assert_allclose(G[3,:3,3],endpoint,atol=1e-8)
        np.testing.assert_allclose(rig.local_pose(G)[:,:3,3],rig.local[:,:3,3],atol=1e-8)
        np.testing.assert_allclose(G[3,:3,:3],rig.bind[3,:3,:3],atol=1e-8)
        far=np.array([0,5,0]);_,miss=solve_chain(rig,rig.bind,('upper','middle','end'),far)
        self.assertGreater(miss,1.9)

    def test_relative_small_chain_preserves_own_rest_axis(self):
        source=fixture([[0,0,0],[0,1,0],[1,1,0],[2,1,0],[3,1,0]])
        target=fixture([[0,0,0],[0,1,0],[0,2,0],[0,3,0],[0,4,0]])
        source_local=source.local.copy()
        source_local[2,:3,:3]=rotation_between([1,0,0],[0,0,1])
        posed=source.world(source_local)
        result=transfer_relative_rotation(source,target,posed,target.bind,'middle','middle',[1,0,0],[0,1,0])
        np.testing.assert_allclose(result[3,:3,3]-result[2,:3,3],[0,0,1],atol=1e-8)
        np.testing.assert_allclose(target.local_pose(result)[:,:3,3],target.local[:,:3,3],atol=1e-8)

    def test_physical_trajectory_rejects_bad_swept_edge(self):
        states=np.array([[0.],[.1],[.2],[-.1],[-.2]])
        allowed=np.ones((5,len(states)),dtype=bool)
        allowed[2,0]=False
        first=smooth_state_path(states,allowed,0,0,.11)
        self.assertIsNotNone(first)
        self.assertEqual(first[0],0);self.assertEqual(first[-1],0)
        # A continuous midpoint collision can invalidate a previously
        # allowed transition, even though its two endpoint states are safe.
        edge=(int(first[1]),int(first[2]))
        next_path=smooth_state_path(states,allowed,0,0,.11,forbidden_edges={2:{edge}})
        self.assertIsNotNone(next_path)
        self.assertNotEqual((next_path[1],next_path[2]),edge)
        self.assertTrue(np.all(np.max(abs(np.diff(states[next_path],axis=0)),axis=1)<=.11))
        self.assertIsNone(smooth_state_path(states,allowed,0,0,.01))

    def test_lazy_trajectory_same_feasible_minimum(self):
        rng = np.random.default_rng(411)
        states = np.array([(a, b) for a in range(-2, 3) for b in range(-1, 2)], dtype=float) / 10
        zero = len(states) // 2
        for _ in range(50):
            allowed = rng.random((9, len(states))) > .36
            allowed[0, zero] = allowed[-1, zero] = True
            edges = {4: {(int(a), int(b)) for a, b in rng.integers(0, len(states), (8, 2))}}
            calls = set()

            def physical(i, k):
                self.assertNotIn((i, k), calls)
                calls.add((i, k))
                return allowed[i, k]

            a = smooth_state_path(states, allowed, zero, zero, .11, forbidden_edges=edges)
            b = smooth_state_path_lazy(states, len(allowed), zero, zero, .11, physical, forbidden_edges=edges)
            if a is None:
                self.assertIsNone(b)
                continue
            self.assertIsNotNone(b)
            self.assertEqual((b[0], b[-1]), (zero, zero))
            self.assertTrue(np.all(allowed[np.arange(len(b)), b]))
            self.assertTrue(np.all(np.max(abs(np.diff(states[b], axis=0)), axis=1) <= .11))
            self.assertNotIn(tuple(b[3:5]), edges[4])
            objective = lambda path: np.sum(states[path] ** 2) + 5 * np.sum(np.diff(states[path], axis=0) ** 2)
            self.assertAlmostEqual(objective(a), objective(b), places=11)
        # A larger articulation lattice with a zero-cost route need not
        # physically evaluate every distant state at every time sample.
        large = np.array([(a, b) for a in range(-5, 6) for b in range(-5, 6)], dtype=float) / 10
        center = len(large) // 2
        seen = set()

        def clear(i, k):
            seen.add((i, k))
            return True

        path = smooth_state_path_lazy(large, 20, center, center, .11, clear)
        self.assertTrue(np.all(path == center))
        self.assertLess(len(seen), 20 * len(large) // 2)

    def test_lazy_trajectory_invalid_and_impossible(self):
        states = np.array([[0.], [1.]])
        good = lambda i, k: True
        self.assertIsNone(smooth_state_path_lazy(states, 2, 0, 1, .1, good))
        self.assertIsNone(smooth_state_path_lazy(states, 1, 0, 1, 1., good))
        np.testing.assert_array_equal(smooth_state_path_lazy(states, 1, 0, 0, 1., good), [0])
        for args in [(0, 0, 0, 1., good), (2, 0, 2, 1., good), (2, 0, 0, 0., good),
                     (2, 0, 0, 1., None), (2, 0, 0, 1., lambda i, k: 1)]:
            with self.assertRaises(ValueError):
                smooth_state_path_lazy(states, *args)
        with self.assertRaises(ValueError):
            smooth_state_path_lazy(states, 2, 0, 0, 1., good, forbidden_edges={2: {(0, 1)}})
        with self.assertRaises(ValueError):
            smooth_state_path_lazy(states, 2, 0, 0, 1., good, forbidden_edges={1: {(0, 2)}})

    def test_antiparallel_and_malformed(self):
        R=rotation_between([0,1,0],[0,-1,0]);np.testing.assert_allclose(R@[0,1,0],[0,-1,0],atol=1e-8)
        self.assertAlmostEqual(np.linalg.det(R),1)
        with self.assertRaises(ValueError):rigid(np.diag([-1,1,1,1]))
        with self.assertRaises(ValueError):rigid(np.empty((0,4,4)))
        with self.assertRaises(ValueError):Rig(('a','b'),(-1,1),np.broadcast_to(np.eye(4),(2,4,4)))

    def test_local_blend(self):
        rig=fixture([[0,0,0],[0,1,0],[0,2,0],[0,3,0],[0,3.2,0]])
        L=rig.local.copy();L[1,:3,:3]=rotation_between([0,1,0],[0,-1,0]);other=rig.world(L)
        mid=blend_pose(rig,rig.bind,other,.5)
        np.testing.assert_allclose(rig.local_pose(mid)[:,:3,3],rig.local[:,:3,3],atol=1e-8)
        self.assertAlmostEqual(mid[2,1,3],1,places=7)
        np.testing.assert_allclose(blend_pose(rig,rig.bind,other,1),other,atol=1e-7)

if __name__=='__main__':unittest.main()
