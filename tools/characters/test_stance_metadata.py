import unittest
import numpy as np
from stance_metadata import estimate_stance


class StanceMetadataTests(unittest.TestCase):
    def fixture(self):
        # Independent mathematical witness: one foot physically planted while
        # the in-place body travels backwards at 1.5 m/s, then a raised swing.
        n = 20
        bind = np.array([[-.1, 0, -.07], [-.1, 0, .07], [-.1, .2, 0],
                         [.1, 0, -.07], [.1, 0, .07], [.1, .2, 0]])
        feet = np.array([[1, 1, 1, 0, 0, 0], [0, 0, 0, 1, 1, 1]])
        poses = np.repeat(bind[None, :, :], n, axis=0)
        for side in range(2):
            for i in range(n):
                t = (i+side*10) % n
                if t <= 9:
                    z = .3375-.075*t
                    y = 0
                else:
                    z = -.3375 + ((t-9)/11)*.675
                    y = .2
                poses[i, side*3:(side+1)*3, 1] += y
                poses[i, side*3:(side+1)*3, 2] += z
        return bind, poses, feet

    def test_exact_common_stance_fit(self):
        bind, poses, feet = self.fixture()
        result = estimate_stance(bind, poses, feet, fps=20, height=1.8,
                                 authored_distance=2)
        self.assertAlmostEqual(result["stanceFitMetresPerSecond"], 1.5)
        self.assertAlmostEqual(result["fittedStanceSlipRmsMps"], 0)
        self.assertAlmostEqual(result["authoredStanceSlipRmsMps"], .5)
        self.assertEqual(result["contactPhases"], [0, .5])
        self.assertEqual(result["stancePhase"], 0)

    def test_real_multi_stride_keeps_each_alternating_contact(self):
        bind, poses, feet = self.fixture()
        result = estimate_stance(bind, np.concatenate([poses, poses, poses]), feet,
                                 fps=20, height=1.8, authored_distance=6,
                                 multi_stride=True)
        self.assertEqual(result["stridesPerClip"], 3)
        self.assertEqual(result["contactPhases"], [i/6 for i in range(6)])
        self.assertAlmostEqual(result["distanceMetresPerCycle"], 4.5)

    def test_uv_duplicates_do_not_bias_physical_fit(self):
        bind, poses, feet = self.fixture()
        a = estimate_stance(bind, poses, feet, fps=20, height=1.8,
                            authored_distance=2)
        bind = np.concatenate([bind, bind[:1]], axis=0)
        poses = np.concatenate([poses, poses[:, :1]], axis=1)
        feet = np.concatenate([feet, feet[:, :1]], axis=1)
        b = estimate_stance(bind, poses, feet, fps=20, height=1.8,
                            authored_distance=2)
        self.assertEqual(a, b)

    def test_rejects_missing_stance_or_invalid_weights(self):
        bind, poses, feet = self.fixture()
        with self.assertRaises(ValueError):
            estimate_stance(bind, np.repeat(bind[None], 20, 0), feet,
                            fps=20, height=1.8, authored_distance=2)
        feet[0, 0] = 2
        with self.assertRaises(ValueError):
            estimate_stance(bind, poses, feet, fps=20, height=1.8,
                            authored_distance=2)


if __name__ == "__main__":
    unittest.main()
