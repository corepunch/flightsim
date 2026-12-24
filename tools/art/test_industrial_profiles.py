"""Profile boundaries use synthetic fixtures only. No private source is needed for CI."""
import hashlib, json, os, struct, tempfile, unittest
from pathlib import Path
from unittest.mock import patch
import industrial_profile as a
class ProfileTests(unittest.TestCase):
    def test_release_default_has_verified_roles(self):
        with patch.dict(os.environ,{},clear=True):self.assertEqual(a.prepare(),a.CLEAN)
    def test_wip_requires_explicit_development_not_release_or_archive(self):
        for env in ({},{'CONFIGURATION':'Release','FLIGHT_PRIVATE_DEVELOPMENT':'1'},{'ACTION':'archive','FLIGHT_PRIVATE_DEVELOPMENT':'1'}):
            with patch.dict(os.environ,env,clear=True):
                with self.assertRaises(ValueError):a.assert_dev()
    def test_source_and_output_are_confined(self):
        with tempfile.TemporaryDirectory() as tmp,patch.dict(os.environ,{'FLIGHT_PRIVATE_ASSET_CACHE':tmp,'FLIGHT_SURFACE_PROFILE':'andromeda-wip','FLIGHT_PRIVATE_DEVELOPMENT':'1'},clear=True):
            with self.assertRaises(FileNotFoundError):a.source()
            pack=a.private_root()/'ts_andromeda';pack.mkdir(parents=True);(pack/'x').write_bytes(b'unknown')
            with self.assertRaisesRegex(ValueError,'does not match'):a.source()
            (pack/'intruder').symlink_to('/dev/null')
            with self.assertRaisesRegex(ValueError,'symlink'):a.source()
            with patch.dict(os.environ,{'FLIGHT_PRIVATE_ASSET_CACHE':str(a.ROOT/'build')}):
                with self.assertRaisesRegex(ValueError,'outside'):a.private_root()
    def test_clean_restored_even_if_private_has_same_size(self):
        with tempfile.TemporaryDirectory() as t,patch.dict(os.environ,{},clear=True),patch.object(a,'ROOT',Path(t)/'repo'):
            src=a.ROOT/'games/signal-breach/environment/cold-return';out=Path(t)/'app/environment/cold-return'
            src.mkdir(parents=True);out.mkdir(parents=True);(src/'cold-return.bsp').write_bytes(b'good');(out/'cold-return.bsp').write_bytes(b'evil')
            a.stage_worlds(Path(t)/'app','signal-breach');self.assertEqual((out/'cold-return.bsp').read_bytes(),b'good')
    def test_source_geometry_changes_invalidate_both_world_receipts(self):
        with tempfile.TemporaryDirectory() as work, patch.object(a,'ROOT',Path(work)/'repo'):
            inputs={'cold':a.cold_inputs(None)}
            module=a.ROOT/'games/driftline/art/station_future.py';module.parent.mkdir(parents=True);module.write_bytes(b'v1')
            inputs['drift']=a.drift_inputs('drift',a.ROOT/'games/driftline/maps')
            for table in inputs.values():
                for p in table.values():p.parent.mkdir(parents=True,exist_ok=True);p.write_bytes(b'v1')
            stale=lambda table:{k:a.sha(p) for k,p in table.items()}
            before={k:stale(v) for k,v in inputs.items()}
            (a.ROOT/'games/signal-breach/tools/cold-return.json').write_bytes(b'v2')
            self.assertNotEqual(before['cold'],stale(inputs['cold']))
            self.assertEqual(before['drift'],stale(inputs['drift']))
            module.write_bytes(b'v2')
            self.assertNotEqual(before['drift'],stale(inputs['drift']))
            for name,table in inputs.items():
                self.assertIn(a.ROOT/'tools/bsp/compile_world.py',table.values(),name)
    def test_static_prop_source_and_texture_invalidates_drift_not_cold(self):
        with tempfile.TemporaryDirectory() as work, patch.object(a,'ROOT',Path(work)/'repo'):
            game=a.ROOT/'games/driftline';maps=game/'maps';maps.mkdir(parents=True)
            side=maps/'helix.json'
            side.write_text(json.dumps({'props':[{'mesh':'TestStatic','baked':True},
                                                {'mesh':'DynamicCargo','cargo':True},
                                                {'mesh':'WallInk','sign':'TEST'}]}))
            obj=game/'models/props/TestStatic.obj';obj.parent.mkdir(parents=True);obj.write_text('fixture')
            obj.with_suffix('.mtl').write_text('newmtl Fixture\nmap_Kd ../../textures/fixture.png\n')
            tex=game/'textures/fixture.png';tex.parent.mkdir();tex.write_bytes(b'initial')
            inputs=a.drift_inputs('helix',maps)
            self.assertIn(obj,inputs.values());self.assertIn(obj.with_suffix('.mtl'),inputs.values());self.assertIn(tex,inputs.values())
            self.assertFalse(any('DynamicCargo' in str(p)for p in inputs.values()))
            self.assertIn(a.ROOT/'tools/bsp/static_model_obj.py',inputs.values())
            self.assertNotIn(obj,a.cold_inputs(None).values())
            old=a.sha(tex);tex.write_bytes(b'changed');self.assertNotEqual(old,a.sha(tex))
    def test_unknown_profile_and_partial_receipt_refused(self):
        with patch.dict(os.environ,{'FLIGHT_SURFACE_PROFILE':'dev'}):
            with self.assertRaisesRegex(ValueError,'unknown'):a.profile()
        with tempfile.TemporaryDirectory() as t:
            p=Path(t)/'x.bsp'; p.write_bytes(b'IBSP'+struct.pack('<i',46)+bytes(8*17))
            with self.assertRaisesRegex(ValueError,'Missing light/visibility'):a.stamp_world(p,Path(t),{})
if __name__=='__main__':unittest.main()

