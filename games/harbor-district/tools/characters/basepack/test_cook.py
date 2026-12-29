"""Focused owner-local Harbor cook contract checks, with no BaseMesh inputs."""
import json
from pathlib import Path
import plistlib
import struct
from tempfile import TemporaryDirectory
from types import SimpleNamespace
import unittest
from unittest.mock import patch

import cook


class HarborBasePackTests(unittest.TestCase):
    def test_head_source_mapping_must_exist_and_match_current_hash_and_scale(self):
        with TemporaryDirectory() as work:
            folder = Path(work)
            heads = folder / '.local/harbor-district/heads'
            heads.mkdir(parents=True)
            data = b'fictional head fixture'
            (heads / 'head-a.plist').write_bytes(data)
            group = dict(family='female', headScale=1.0, heads={'island': 'head-a'})
            receipt = dict(family='female', model='island', headScale=1.0, headSHA256=cook.digest(data))
            cook.basemesh.check_head(folder, group, receipt, 1.2, {}, folder)
            with self.assertRaisesRegex(ValueError, 'Stale family or head scale'):
                cook.basemesh.check_head(folder, group, dict(receipt, headScale=1.2), 1.2, {}, folder)
            with self.assertRaisesRegex(ValueError, 'Missing or invalid head assignment'):
                cook.basemesh.check_head(folder, dict(group, heads={}), receipt, 1.2, {}, folder)
            with self.assertRaisesRegex(ValueError, 'inconsistent source head'):
                cook.basemesh.check_head(folder, group, dict(receipt, headSHA256='0'*64), 1.2, {}, folder)

    def test_roles_and_movement_are_native(self):
        cast = [dict(key=key, height=1.82, motion='male') for key in cook.ROLES.values()]
        families = {family: {'movement': {'walk': dict(strides=1, leftStance=0.1, metresPerSecond=speed)}}
                    for family, speed in (('male', 1.2), ('female', 1.4))}
        metadata = cook.motion_manifest(cast, families)
        self.assertEqual(metadata['player'], 'male-clay')
        self.assertEqual(metadata['ward'], 'male-ocean')
        self.assertEqual(metadata['pike'], 'male-blazer')
        self.assertEqual(metadata['female']['walk']['take'], 'walk-female')
        self.assertEqual(metadata['female']['walk']['metresPerSecond'], 1.4)
        with self.assertRaisesRegex(ValueError, 'Missing a story role'):
            cook.motion_manifest(cast[:-1], families)

    def test_staged_metadata_and_receipt_pin_match(self):
        cast = [dict(key=key, height=1.82, motion='male') for key in cook.ROLES.values()]
        frame = struct.pack('<16d', 1, 0, 0, 0, 0, 1, 0, 0, 0, 0, 1, 0, 0, 0, 0, 1)
        idle = dict(frames=[frame, frame], fps=30, duration=2/30, loop=True)
        gait = dict(idle, distanceMetresPerCycle=0.2, stancePhase=0.0, contactPhases=[0.0])
        bench = dict(frames=[frame], fps=30, duration=1/30, loop=False)
        rig = dict(privateLocalOnly=True, names=['fixture'], parents=[-1], bindWorld=frame,
                   clips=dict(idle=idle, walk=gait, run=gait))
        model = dict(privateLocalOnly=True, names=rig['names'], parents=rig['parents'],
                     bindWorldSHA256=cook.digest(frame), rawToScene=frame, vertexCount=1, triangleCount=1,
                     starts=struct.pack('<2I', 0, 1), records=struct.pack('<I7f', 0, 1, 0, 0, 0, 0, 1, 0),
                     uv=bytes(8), elements=[dict(triangles=bytes(12))])
        fit = dict(version=2, vehicles={'sedan': {}})
        fake_bench = SimpleNamespace(calibrate=lambda *args: (
            {'male-blazer': 'bench-a', 'male-ocean': 'bench-a'}, {'male': {'bench-a': {'bench': bench}}}))
        with TemporaryDirectory() as work:
            folder = Path(work)
            profiles = {}
            for row in cast:
                key = row['key']
                packet = folder / (key + '.plist')
                data = plistlib.dumps(model)
                packet.write_bytes(data)
                profiles[key] = dict(path=str(packet), sha256=cook.digest(data), sourceReceiptSHA256='a'*64)
            families = {'male': dict(document=rig, models=profiles, height=1.82, movement={},
                                     action_hashes={'punch': 'b'*64})}
            with (patch.dict('sys.modules', {'bench': fake_bench}),
                  patch.object(cook.basemesh, 'load', return_value=(cast, families, {})),
                  patch.object(cook.fit_vehicle_cast, 'catalog', return_value=fit)):
                staged, pin = cook.stage_authored_pack(folder, folder, folder)

            manifest = json.loads((staged/'manifest.json').read_bytes())
            receipt = json.loads((staged/'source-receipt.json').read_bytes())
            self.assertEqual(pin, cook.digest((staged/'manifest.json').read_bytes()))
            self.assertEqual(receipt['manifestSHA256'], pin)
            self.assertEqual(manifest['harbor']['vehicleMotion'], fit)
            self.assertEqual(manifest['appearances']['male-clay']['variants'], ['male-clay'])
            self.assertEqual(manifest['appearances']['male-blazer']['actionSet'], 'bench-a')
            self.assertEqual(manifest['profiles']['male-blazer']['height'], 1.82)
            self.assertEqual(receipt['nativeActionReceipts']['male']['punch'], 'b'*64)


if __name__ == '__main__':
    unittest.main()
