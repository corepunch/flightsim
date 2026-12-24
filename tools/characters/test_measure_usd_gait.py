import unittest
import numpy as np
from measure_usd_gait import array, samples, rotation_matrices


class UsdGaitInputTests(unittest.TestCase):
    def test_exact_column_rotation(self):
        q = np.array([[2**-.5, 0, 0, 2**-.5]])
        r = rotation_matrices(q)[0]
        np.testing.assert_allclose(r @ [1, 0, 0], [0, 1, 0], atol=1e-14)
        with self.assertRaises(ValueError):
            rotation_matrices(np.array([[2., 0, 0, 0]]))

    def test_requires_consistent_ordered_joint_fields(self):
        line = 'uniform token[] joints = ["root", "root/child"]'
        np.testing.assert_array_equal(array(line+"\n"+line, "uniform token[] joints"),
                                      ["root", "root/child"])
        with self.assertRaises(ValueError):
            array(line+'\nuniform token[] joints = ["root"]', "uniform token[] joints")

    def test_reads_real_declared_key_numbers_not_invented_frames(self):
        keys, values = samples('float3[] translations.timeSamples = {0: [(0, 1, 2)], 3: [(3, 4, 5)]}',
                               "float3[] translations.timeSamples")
        np.testing.assert_array_equal(keys, [0, 3])
        np.testing.assert_array_equal(values[:, 0], [[0, 1, 2], [3, 4, 5]])
        with self.assertRaises(ValueError):
            samples("unrelated", "float3[] translations.timeSamples")


if __name__ == "__main__":
    unittest.main()
