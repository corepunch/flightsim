"""Profile boundaries use synthetic fixtures only. No private source is needed for CI."""
import hashlib, json, os, struct, tempfile, unittest
from pathlib import Path
from unittest.mock import patch
import industrial_profile as a
class ProfileTests(unittest.TestCase):
    def test_only_andromeda_is_allowed(self):
        with patch.dict(os.environ,{},clear=True):
            self.assertEqual(a.profile(),'andromeda-wip')
            a.assert_dev()
            os.environ['FLIGHT_SURFACE_PROFILE']='cc0'
            with self.assertRaisesRegex(ValueError,'only ts_andromeda'):a.prepare()

    def fixture(self):
        tmp=tempfile.TemporaryDirectory()
        self.addCleanup(tmp.cleanup)
        env=patch.dict(os.environ,{'FLIGHT_PRIVATE_ASSET_CACHE':tmp.name},clear=True)
        env.start();self.addCleanup(env.stop)
        art=a.private_root()/'industrial-surfaces'
        art.mkdir(parents=True)
        reg=a.private_registry(json.loads((a.CLEAN/'materials.json').read_text()))
        (art/'materials.json').write_text(json.dumps(reg))
        for name in set(v for v in reg.values() if isinstance(v,str))|{'speedys_andromeda.txt','speedys_andromeda2.txt'}:
            (art/name).write_text('fixture/'+name)
        record={'profile':a.profile(),'source':a.SOURCE_DIGEST,'outputs':a.hashes(art,reg)}
        (art/'PRIVATE-PROFILE.json').write_text(json.dumps(record))
        return art

    def test_staging_replaces_old_palette_and_rejects_tampering(self):
        art=self.fixture()
        dest=art.parent/'app/industrial-surfaces';dest.mkdir(parents=True)
        (dest/'stale.jpg').touch();(dest/'provenance.json').touch()
        with patch.object(a,'prepare',return_value=art):
            a.stage_materials(dest)
            self.assertEqual(set(dest.iterdir()),{dest/p.name for p in art.iterdir()})
            registry=json.loads((dest/'materials.json').read_text())
            self.assertEqual(registry['profile'],a.profile())
            tile=registry['industrial/prop-detail']
            self.assertEqual(a.sha(dest/tile),a.sha(art/tile))
            (art/tile).write_bytes(b'tampered')
            with self.assertRaisesRegex(ValueError,'stale'):a.stage_materials(dest)
            self.assertNotEqual(a.sha(dest/tile),a.sha(art/tile))

    def test_clean_author_regenerates_exact_checked_in_station_aliases(self):
        import station_surface_roles as roles
        current=json.loads((a.CLEAN/'materials.json').read_text())
        rebuilt=dict(current);samplers=dict(current['samplers']);rebuilt['samplers']=samplers
        aliases=[row[0] for row in roles.SURFACES]+[role for role,_ in roles.lens_aliases()]
        self.assertEqual(len(set(aliases)),9)
        for role in aliases:
            del rebuilt[role];del samplers[role]
        roles.add_clean_roles(rebuilt,samplers)
        self.assertEqual(rebuilt,current)
        with self.assertRaisesRegex(ValueError,'duplicate'):
            roles.add_clean_roles(rebuilt,samplers)

    def test_wip_distinct_role_pixels_and_clean_alias_reuse(self):
        clean=json.loads((a.CLEAN/'materials.json').read_text())
        local=a.private_registry(clean)
        self.assertEqual(set(clean),set(local))
        self.assertEqual(clean['samplers'],local['samplers'])
        for role,base in (
            ('andromeda-wall/observation-service','industrial/oxide'),
            ('andromeda-wall/observation-accent','industrial/ochre'),
            ('andromeda-ceiling/observation-cross','masonry/basalt')):
            self.assertEqual(clean[role],clean[base])
            self.assertNotEqual(local[role],local[base])
        for suffix in ('','-emit'):
            self.assertEqual(local['andromeda-lamp/observation-work'+suffix],local['andromeda-lamp/work'+suffix])
            self.assertEqual(local['andromeda-lamp/observation-exterior'+suffix],local['andromeda-lamp/work'+suffix])
    def test_private_defaults_require_the_real_pack(self):
        with tempfile.TemporaryDirectory() as t,patch.dict(os.environ,{
                'FLIGHT_PRIVATE_ASSET_CACHE':t,'FLIGHT_ANDROMEDA_SOURCE':t+'/missing'},clear=True):
            self.assertEqual(a.profile(),'andromeda-wip')
            with self.assertRaises(FileNotFoundError):a.prepare()
            archive=Path(t)/'other.zip';archive.write_bytes(b'wrong pack')
            with patch.dict(os.environ,{'FLIGHT_ANDROMEDA_SOURCE':str(archive)}):
                with self.assertRaisesRegex(ValueError,'checksum'):a.source()
            self.assertFalse(a.private_root().exists())
            with self.assertRaisesRegex(ValueError,'source tree'):a.assert_dev(a.CLEAN)
            link=Path(t)/'link';link.symlink_to(a.CLEAN)
            with self.assertRaisesRegex(ValueError,'symlink'):a.assert_dev(Path(t))

    def test_private_campaign_uses_only_bound_pack_outputs(self):
        import andromeda_campaign as campaign
        source=a.ROOT/'games/signal-breach/environment'
        with tempfile.TemporaryDirectory() as tmp:
            root=Path(tmp);dest=root/'environment'
            # Stand in for a verified private pack, without loading its pixels.
            base=a.private_registry(json.loads((a.CLEAN/'materials.json').read_text()))
            (root/'materials.json').write_text(json.dumps(base))
            outputs={file:hashlib.sha256(('fixture/'+file).encode()).hexdigest()
                     for file in base.values() if isinstance(file,str)}
            registry=campaign.bindings(root)
            stale=dest/'memory-archive/surfaces/clean-base'
            stale.mkdir(parents=True);(stale/'old.jpg').touch()
            campaign.stage(source,dest,root,outputs,{},a.sha)
            self.assertFalse(stale.exists())
            catalog=json.loads((dest/'levels.json').read_text())
            self.assertIn('outer-habitat',[row['id'] for row in catalog['levels']])
            for row in catalog['levels']:
                key=row['id']
                self.assertEqual(row['surfacePalette'],campaign.PROFILE)
                side=json.loads((dest/key/'battlefield.json').read_text())
                original=json.loads((source/key/'battlefield.json').read_text())
                if key=='cold-return':
                    authored=json.loads((a.ROOT/'games/signal-breach/tools/cold-return.json').read_text())
                    self.assertEqual(side['wallEquipment'],authored['wallEquipment'])
                else:
                    self.assertNotIn('wallEquipment',side)
                self.assertEqual(side['tactics'],original['tactics'])
                self.assertEqual(side['shaders'],original['shaders'])
                self.assertEqual(side['bspSHA256'],a.sha(dest/key/(key+'.bsp')))
                self.assertEqual(side['surfacePalette'],campaign.PROFILE)
                roles=set(side['shaders'].values())
                roles.update(r+'-emit' for r in list(roles) if r+'-emit' in registry)
                self.assertEqual(side['surfacePins'],{r:outputs[registry[r]] for r in roles})
                if original.get('surfacePalette'):
                    overlay=json.loads((source/key/'surfaces/materials.json').read_text())
                    for role,sampler in overlay['samplers'].items():
                        self.assertEqual(registry['samplers'][role],sampler,role)
            with self.assertRaisesRegex(ValueError,'missing Andromeda role'):
                campaign.pins({'a':'industrial/missing'},registry,outputs)

    def test_private_campaign_rejects_malformed_wall_equipment(self):
        import andromeda_campaign as campaign
        with tempfile.TemporaryDirectory() as tmp:
            root=Path(tmp);source=root/'environment';(root/'tools').mkdir();source.mkdir()
            path=root/'tools'/'cold-return.json'
            for value in (
                    {'wallEquipment':[{'model':'lower_bank','origin':[0,0,0],'quarterTurns':0}]*5},
                    {'wallEquipment':[{'model':'lower_bank','origin':[0,0,float('nan')],'quarterTurns':0}]},
                    {'wallEquipment':[{'model':'lower_bank','origin':[0,0,0],'quarterTurns':4}]},
                    {'wallEquipment':[{'model':'unknown','origin':[0,0,0],'quarterTurns':0}]}):
                path.write_text(json.dumps(value))
                with self.assertRaisesRegex(ValueError,'wall equipment'):
                    campaign.wall_equipment(source)

    def test_station_extensions_do_not_modify_the_tactical_material_set(self):
        import sys
        sys.path.insert(0,str(a.ROOT/'games/signal-breach/tools'))
        import andromeda_wip as cold
        original=cold.files()
        full=a.native_profile_files(original)
        self.assertEqual(original,cold.files())
        self.assertFalse(any('observation-' in role for role in original))
        self.assertEqual(len(full)-len(original),9)
        for k,v in original.items():self.assertEqual(full[k],v)
        for source in full.values():self.assertFalse(Path(source).is_absolute())

    def test_wip_refuses_disabled_private_builds_ci_release_and_archive(self):
        for env in ({'FLIGHT_PRIVATE_DEVELOPMENT':'0'},{'GITHUB_ACTIONS':'true'},{'CONFIGURATION':'Release'},{'ACTION':'archive'}):
            with patch.dict(os.environ,env,clear=True):
                with self.assertRaises(ValueError):a.assert_dev()
    def test_source_and_output_are_confined(self):
        with tempfile.TemporaryDirectory() as tmp,patch.object(a,'ROOT',Path(tmp).resolve()/'repo'),patch.dict(os.environ,{'FLIGHT_PRIVATE_ASSET_CACHE':tmp},clear=True):
            with self.assertRaises(FileNotFoundError):a.source()
            pack=a.private_root()/'ts_andromeda';pack.mkdir(parents=True);(pack/'x').write_bytes(b'unknown')
            with self.assertRaisesRegex(ValueError,'does not match'):a.source()
            (pack/'intruder').symlink_to('/dev/null')
            with self.assertRaisesRegex(ValueError,'symlink'):a.source()
            with patch.dict(os.environ,{'FLIGHT_PRIVATE_ASSET_CACHE':str(a.ROOT/'build')}):
                with self.assertRaisesRegex(ValueError,'outside'):a.private_root()
    def test_only_matching_private_bakes_replace_same_size_worlds(self):
        art=self.fixture()
        src=a.world_dir('driftline')/'drift.bsp';src.parent.mkdir(parents=True)
        dest=art.parent/'app';out=dest/'maps/drift.bsp';out.parent.mkdir(parents=True)
        bsp=bytearray(b'IBSP'+struct.pack('<i',46)+bytes(8*17)+b'xx')
        for i in (14,16):struct.pack_into('<ii',bsp,8+i*8,len(bsp)-2,2)
        out.write_bytes(bytes(len(bsp)))
        with patch.object(a,'prepare',return_value=art),patch.object(a,'NAMES',('drift',)),patch.object(a,'drift_inputs',return_value={}):
            with self.assertRaises(FileNotFoundError):a.stage_worlds(dest,'driftline')
            src.write_bytes(bsp)
            a.sign_world(src,art,{})
            a.stage_worlds(dest,'driftline')
            self.assertEqual(out.read_bytes(),bsp)
            src.write_bytes(bsp[:-1]+b'y')
            with self.assertRaisesRegex(ValueError,'stale'):a.stage_worlds(dest,'driftline')
            self.assertEqual(out.read_bytes(),bsp)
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
            baked={k:stale(v) for k,v in inputs.items()}
            (a.ROOT/'tools/art/service_bay.py').write_bytes(b'v2')
            for name,table in inputs.items():
                self.assertNotEqual(baked[name],stale(table),name)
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

