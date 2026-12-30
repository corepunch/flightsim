import math
import os
import unittest

from inspect_ant import audit, state_flow
from validate import Validation, _relative_hip


class Asset:
    def __init__(self, kind, **fields):
        self.kind, self.fields = kind, fields

    def scalar(self, name):
        return self.fields.get(name, bytes(16))

    def refs(self, name):
        return self.fields.get(name, ())


class ControllerTests(unittest.TestCase):
    def test_graph_entry_masks_and_ownership(self):
        controller = Asset("StateFlowControllerAsset", StartNode=1, StateFlowNodeAssets=(1, 2),
                           StateFlowTransitionAssets=(3,))
        objects = {
            1: Asset("StateFlowNodeControllerAsset", Transitions=(3,), IsConduit=0),
            2: Asset("StateFlowNodeControllerAsset", EntryConditionsRequiredFalse=(4,), IsConduit=0),
            3: Asset("StateFlowTransitionAsset", From=1, To=2, ConditionsRequiredTrue=(5,),
                     BranchInWindowTypeAsset=6),
        }
        graph = state_flow(controller, objects)
        self.assertEqual(graph[0], (False, [(1, {5, ("BranchInWindowTypeAsset", 6)}, {4})]))
        objects[3].fields["From"] = 2
        with self.assertRaises(ValueError):
            state_flow(controller, objects)

    def test_trajectory_rotation_in_sequence_space(self):
        q, p = _relative_hip((0, 0, 0, 1), (0, 1, 2), math.pi/2)
        self.assertAlmostEqual(q[1], math.sqrt(.5))
        self.assertAlmostEqual(p[0], 2)
        self.assertAlmostEqual(p[1], 1)
        self.assertAlmostEqual(p[2], 0)

    def test_binding_follows_slot_indices_and_checks_types(self):
        catalog = Validation()
        catalog.layouts[1] = (2,)
        catalog.slots[2] = (("root.t", 12, 2), ("root.q", 13, 3))
        catalog.maps[3] = bytes([1, 0])
        clip, base = Asset("clip", Target=1), Asset("base", ChannelToDofAsset=3)
        self.assertEqual(catalog._bind(clip, base, (1, 1, 0)), {"root.q": (0, 0), "root.t": (1, 0)})
        catalog.maps[3] = bytes([0, 1])
        with self.assertRaises(ValueError):
            catalog._bind(clip, base, (1, 1, 0))

    @unittest.skipUnless(os.environ.get("FNC_BLUS30608"), "optional local PS3 reference")
    def test_complete_local_reference(self):
        from native import Native
        validation = Validation()
        report = audit(os.environ["FNC_BLUS30608"], Native(), validation)
        for label, expected in {
            "banks": 489, "objects": 105765, "mapped clips": 4639, "unbound layouts": 0,
            "state flows": 18, "nodes": 136, "transitions": 346, "native locomotion routing checks": 214848,
            "native sync tracks": 3706, "native mask weights": 880, "hip marker comparisons": 6600,
            "unresolved clip targets": 0, "unresolved sync targets": 0, "unresolved hip markers": 0,
            "decoded VBR blocks": 40322, "decoded DCT blocks": 23263, "raw keys": 175,
        }.items():
            self.assertEqual(report[label], expected, label)
        # Compare actual paired measurements. No per-clip exceptions.
        self.assertLess(max(validation.angle_errors), 2)
        self.assertLess(max(validation.position_errors), .025)


if __name__ == "__main__":
    unittest.main()
