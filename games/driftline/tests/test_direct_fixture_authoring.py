"""Asset-free tests for authored spotlight selection and cooked output integrity."""
import hashlib
import json
from pathlib import Path
import sys
import tempfile
import unittest
from unittest.mock import patch

sys.path.insert(0, str(Path(__file__).resolve().parents[1] / 'art'))
import build_interiors as build
import extract_direct_spot


def lamp(world, x=0, *, direct=False):
    world.spot((x, 4, 0), (x, .1, 0), cast_actor_shadow=direct)


class DirectFixtureAuthoring(unittest.TestCase):
    def test_follow_actual_spot_and_override(self):
        world = build.World('freeport', (0, 0, 0))
        lamp(world)
        self.assertIsNone(world.direct_fixture())
        lamp(world, 1, direct=True)
        lamp(world, 2)
        self.assertEqual(world.direct_fixture(), 1)
        self.assertEqual(world.direct_fixture(2), 2)
        for invalid in (-1, 3, 1.5, True):
            with self.assertRaises(ValueError):
                world.direct_fixture(invalid)
        with self.assertRaisesRegex(ValueError, 'one authored'):
            lamp(world, 3, direct=True)
        self.assertEqual(len(world.spotlights), 3)
        self.assertNotIn('cast_actor_shadow', world.world_json()['spotlights'][1])

    def test_only_real_freeport_docking_fixture_is_authored(self):
        worlds = [build.build_drift(),
                  build.outpost('sluice', 'andromeda-floor/loading-lane', 'industrial/ceramic'),
                  build.outpost('cinder', 'industrial/grate', 'industrial/ochre'),
                  build.outpost('helix', 'andromeda-floor/pressure', 'industrial/ceramic'),
                  build.outpost('freeport', 'andromeda-floor/loading-lane', 'industrial/oxide'),
                  build.build_ship()]
        for world in worlds:
            index = world.direct_fixture()
            if world.name != 'freeport':
                self.assertIsNone(index, world.name)
                continue
            self.assertIsNotNone(index)
            authored = world.world_json()['spotlights'][index]
            self.assertEqual(authored['origin'], list(build.scene_to_map((0, 4.6, 4))))
            self.assertEqual(authored['target'], list(build.scene_to_map((0, .1, 4))))

    def setUp(self):
        temp = tempfile.TemporaryDirectory()
        self.addCleanup(temp.cleanup)
        self.output = Path(temp.name)
        self.world = build.World('freeport', (0, 0, 0))
        lamp(self.world)
        self.bsp = b'synthetic compiled BSP bytes'
        self.choice = []

    def outputs(self):
        return {p.name: p.read_bytes() for p in self.output.iterdir()}

    def emit(self, *, override=None, failure=None, malformed=False):
        def direct(stage, source, index, q3map2):
            self.choice.append(index)
            if failure:
                raise failure
            return {'bspSHA256': 'wrong' if malformed else hashlib.sha256(self.bsp).hexdigest(),
                    'sourceWorldSHA256': hashlib.sha256(source).hexdigest(),
                    'spotIndex':index}
        with patch.object(build, 'MAPS', self.output), \
             patch.object(build, 'stage_static_models', return_value=None), \
             patch.object(build, 'compile_world', return_value=self.bsp), \
             patch.object(extract_direct_spot, 'direct_cook', side_effect=direct):
            build.emit_map(self.world, Path('/synthetic-q3map2'), self.output, override)

    def test_default_cook_selected_and_deterministic(self):
        lamp(self.world, 1, direct=True)
        source = (json.dumps(self.world.world_json(), indent=2)+'\n').encode()
        self.emit()
        first = self.outputs()
        self.assertEqual(first['freeport.world.json'], source)
        self.assertEqual(first['freeport.bsp'], self.bsp)
        sidecar = json.loads(first['freeport.direct.json'])
        self.assertEqual(sidecar['spotIndex'], 1)
        self.assertEqual(sidecar['bspSHA256'], hashlib.sha256(self.bsp).hexdigest())
        self.emit()
        self.assertEqual(first, self.outputs())
        self.assertEqual(self.choice, [1, 1])
        self.emit(override=0)
        self.assertEqual(self.choice[-1], 0)

    def test_failed_or_mismatched_cook_preserves_existing_outputs(self):
        lamp(self.world, 1, direct=True)
        for suffix in ('.bsp', '.world.json', '.json', '.direct.json'):
            (self.output / ('freeport'+suffix)).write_bytes(('prior '+suffix).encode())
        before = self.outputs()
        with self.assertRaisesRegex(ValueError, 'unsupported'):
            self.emit(failure=ValueError('unsupported direct channel'))
        self.assertEqual(before, self.outputs())
        with self.assertRaisesRegex(ValueError, 'must match'):
            self.emit(malformed=True)
        self.assertEqual(before, self.outputs())

    def test_unmarked_ordinary_cook_discards_only_prior_experiment(self):
        self.emit(override=0)
        self.assertTrue((self.output/'freeport.direct.json').is_file())
        unrelated = self.output/'other.direct.json'
        unrelated.write_bytes(b'other world')
        self.emit()
        self.assertFalse((self.output/'freeport.direct.json').exists())
        self.assertEqual(unrelated.read_bytes(), b'other world')
        self.assertEqual(self.choice, [0])


if __name__ == '__main__':
    unittest.main()
