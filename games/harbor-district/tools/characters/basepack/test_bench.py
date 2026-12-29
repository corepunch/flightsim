from pathlib import Path
import sys
import unittest

import numpy as np

sys.path.insert(0, str(Path(__file__).resolve().parents[1]))
from bench import LIFT_STEP, align, assess, bounded_lift, sample_skin, solve_limb


class BenchTests(unittest.TestCase):
    def test_midpoint_uses_local_rotation_and_parent_translation(self):
        world = np.broadcast_to(np.eye(4), (2, 2, 4, 4)).copy()
        world[0, 1, 0, 3] = 1
        world[1, 0, :3, :3] = [[0, -1, 0], [1, 0, 0], [0, 0, 1]]
        world[1, 1] = world[1, 0]
        world[1, 1, 1, 3] = 1
        rig = dict(parents=[-1, 0], bind=np.broadcast_to(np.eye(4), (2, 4, 4)))
        samples = sample_skin(world, np.asarray([[0, 0], [.2, .4]]), rig)
        q = np.sqrt(.5)
        np.testing.assert_allclose(samples[2, 1, :3, 3], [q + .1, q, .2], atol=1e-8)
        np.testing.assert_allclose(samples[2, 0, :3, :3],
                                   [[q, -q, 0], [q, q, 0], [0, 0, 1]], atol=1e-8)

    def test_two_bone_fit_preserves_lengths_and_bend_direction(self):
        origin = np.array([[0., 0, 0], [0., 0, 0]])
        knee = np.array([[1., 0, 0], [1., 0, 0]])
        ankle = np.array([[1., -1, 0], [1., -1, 0]])
        target = np.array([[0., -1.5, 0], [0., -1.6, 0]])
        middle, end = solve_limb(origin, knee, ankle, target, (1., 1.))
        np.testing.assert_allclose(np.linalg.norm(middle - origin, axis=1), 1)
        np.testing.assert_allclose(np.linalg.norm(end - middle, axis=1), 1)
        np.testing.assert_allclose(end, target)
        self.assertTrue(np.all(middle[:, 0] > 0))
        rotation = align(knee - origin, middle - origin)
        np.testing.assert_allclose(np.einsum('fij,fj->fi', rotation, knee - origin),
                                   middle - origin, atol=1e-8)

    def test_lift_clearance_is_held_without_a_step_discontinuity(self):
        required = np.array([0., 0, .05, 0, 0])
        lift = bounded_lift(required, np.full_like(required, .1))
        self.assertTrue(np.all(lift >= required))
        self.assertLessEqual(np.max(np.abs(np.diff(lift))), LIFT_STEP + 1e-8)
        np.testing.assert_allclose(lift, lift[::-1])

    def test_contact_and_triangle_interior_collision(self):
        points = np.array([[-.1, 0, .45], [.1, 0, .45],
                           [-.1, .456, .1], [.1, .456, .1], [0, .456, -.1]])
        joints = np.zeros((len(points), 1), dtype=int)
        weights = np.ones_like(joints)
        frames = np.broadcast_to(np.eye(4), (5, 1, 4, 4))
        faces = np.array([[2, 3, 4]])
        result = assess(frames, (points, joints, weights), faces, slice(5), .455, [0, .5, 0])
        self.assertTrue(result[0], result)

        points[2:] = [[-1.0, .44, -.4], [1.0, .44, -.4], [0, .44, 1.0]]
        result = assess(frames, (points, joints, weights), faces, slice(5), .455, [0, .5, 0])
        self.assertFalse(result[0])
        self.assertEqual(result[2], ('board', 0))

    def test_repeated_pose_requires_real_seat_support(self):
        points = np.array([[-.1, 0, .45], [.1, 0, .45],
                           [-.1, .49, .1], [.1, .49, .1], [0, .49, -.1]])
        joints = np.zeros((len(points), 1), dtype=int)
        weights = np.ones_like(joints)
        frames = np.broadcast_to(np.eye(4), (5, 1, 4, 4))
        result = assess(frames, (points, joints, weights), np.array([[2, 3, 4]]), slice(5), .455, [0, .5, 0])
        self.assertFalse(result[0])
        self.assertIsNone(result[2])


if __name__ == '__main__':
    unittest.main()
