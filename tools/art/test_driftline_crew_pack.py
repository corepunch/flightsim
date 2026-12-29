"""Pure source/pack staging tests; mock byte fixtures are NOT gameplay models.

Set explicit FLIGHT_CREW_PACK and FLIGHT_PRIVATE_ASSET_CACHE only for the
optional exact owner pack verification. No test creates a public playable
app or uploads a file, and the fixture never uses licensed input bytes.
"""
from pathlib import Path
from unittest.mock import patch
import hashlib, json, os, tempfile, unittest, zipfile
import stage_driftline_crew as crew

class CrewStaging(unittest.TestCase):
    def test_public_manifest_has_exact_runtime_allowlist(self):
        _,manifest=crew.pinned()
        self.assertEqual(len(manifest['files']),12)
        self.assertEqual(sum(f['bytes'] for f in manifest['files'].values()),1_938_208)
        self.assertFalse(any('mixamo-' in x or 'run-civi' in x or '.png' in x or '.fbx' in x for x in manifest['files']))
        self.assertEqual(manifest['jointCount'],22)
        self.assertEqual(crew.ROOT.joinpath('games/driftline/art/crew/runtime-pack-v3.json'),crew.PINNED)
        old_raw,old=crew.pinned(crew.LEGACY_VERSION)
        self.assertEqual(hashlib.sha256(old_raw).hexdigest(),'46a3927fc9ebbd68073ecfab8fd4dfb2b5ac74384b0716428bc4acd99ee2278c')
        self.assertEqual(manifest['provenance']['priorManifestSha256'],hashlib.sha256(old_raw).hexdigest())
        self.assertEqual(set(old['files']),set(manifest['files']))
        changed={k for k in old['files'] if old['files'][k]!=manifest['files'][k]}
        self.assertEqual(changed,{'people/player.usdz'})
        self.assertLess(sum(f['bytes'] for f in manifest['files'].values()),sum(f['bytes'] for f in old['files'].values()))

    def setUp(self):
        self.tmp=tempfile.TemporaryDirectory(prefix='crew-public-source-test-')
        self.addCleanup(self.tmp.cleanup)
        root=Path(self.tmp.name).resolve();self.cache=root/'owner-cache';self.pack=self.cache/'driftline-crew'/crew.VERSION
        self.people=self.pack/'people';self.people.mkdir(parents=True)
        self.dest=root/'Witness.app/Contents/Resources/games/driftline';(self.dest/'data/people').mkdir(parents=True)
        (self.dest/'game.json').write_text('{"title":"Driftline"}')
        (self.dest/'data/people/run-civi.usdz').write_bytes(b'stale fixture')
        (self.dest/'data/people/private-master.png').write_bytes(b'old staged junk fixture')
        motion=(crew.ROOT/'games/driftline/data/people/motions.json').read_bytes()
        self.payload={p:(motion if p.endswith('/motions.json') else ('NOT A GAME MODEL, staging fixture: '+p).encode()) for p in crew.FILES}
        self.oracle=root/'public-manifest-fixture.json'
        self.manifest={'schema':1,'version':crew.VERSION,'jointCount':22,'files':{p:{'bytes':len(v),'sha256':hashlib.sha256(v).hexdigest()} for p,v in self.payload.items()}}
        raw=json.dumps(self.manifest,sort_keys=True).encode();(self.pack/'manifest.json').write_bytes(raw);self.oracle.write_bytes(raw)
        for p,v in self.payload.items():(self.pack/p).write_bytes(v)
        self.env={'FLIGHT_CREW_PACK':crew.VERSION,'FLIGHT_PRIVATE_ASSET_CACHE':str(self.cache)}

    def test_absence_or_wrong_version_cleanly_fails(self):
        with patch.dict(os.environ,{},clear=True):
            with self.assertRaisesRegex(ValueError,'explicit'):
                crew.cache_root()
        with patch.dict(os.environ,{'FLIGHT_CREW_PACK':'wrong'},clear=True):
            with self.assertRaisesRegex(ValueError,'explicit'):
                crew.cache_root()
        with patch.dict(os.environ,{'FLIGHT_CREW_PACK':crew.VERSION},clear=True):
            with self.assertRaisesRegex(ValueError,'FLIGHT_PRIVATE_ASSET_CACHE'):
                crew.cache_root()
        with patch.dict(os.environ,{'FLIGHT_CREW_PACK':crew.VERSION,'FLIGHT_PRIVATE_ASSET_CACHE':str(crew.ROOT/'build')},clear=True):
            with self.assertRaisesRegex(ValueError,'outside'):
                crew.cache_root()

    def test_explicit_legacy_rollback_never_silent_fallback(self):
        legacy=self.pack.with_name(crew.LEGACY_VERSION)
        self.pack.rename(legacy)
        receipt=legacy/'manifest.json'
        manifest=dict(self.manifest,version=crew.LEGACY_VERSION)
        raw=json.dumps(manifest,sort_keys=True).encode()
        receipt.write_bytes(raw);self.oracle.write_bytes(raw)
        with patch.object(crew,'LEGACY_PINNED',self.oracle),patch.dict(os.environ,self.env,clear=True):
            with self.assertRaisesRegex(ValueError,'No valid'):crew.verified_pack()
            os.environ['FLIGHT_CREW_PACK']=crew.LEGACY_VERSION
            selected,payload,loaded=crew.verified_pack()
            self.assertEqual(selected,legacy);self.assertEqual(payload,self.payload);self.assertEqual(loaded,manifest)

    def test_exact_replacement_and_no_scope_leak(self):
        with patch.object(crew,'PINNED',self.oracle),patch.dict(os.environ,self.env,clear=True):
            sibling=self.cache/'andromeda-wip';sibling.mkdir();(sibling/'private-marker').write_text('must stay')
            out=crew.stage(self.dest)
            self.assertEqual({p.name for p in out.iterdir()},{Path(p).name for p in crew.FILES})
            self.assertEqual((sibling/'private-marker').read_text(),'must stay')
            self.assertFalse((out/'manifest.json').exists())
            for k,v in self.payload.items():self.assertEqual((out/Path(k).name).read_bytes(),v)
            crew.stage(self.dest)  # repeat deterministically and replace a previously valid pack

    def test_same_size_corruption_refused_before_any_mutation(self):
        old=(self.dest/'data/people/run-civi.usdz').read_bytes();p=self.people/'idle.usdz';raw=p.read_bytes();p.write_bytes(bytes([raw[0]^1])+raw[1:]);self.assertEqual(len(raw),p.stat().st_size)
        with patch.object(crew,'PINNED',self.oracle),patch.dict(os.environ,self.env,clear=True):
            with self.assertRaisesRegex(ValueError,'hash mismatch'):crew.stage(self.dest)
        self.assertEqual((self.dest/'data/people/run-civi.usdz').read_bytes(),old)

    def test_missing_extra_or_symbolic_link_source_rejected(self):
        with patch.object(crew,'PINNED',self.oracle),patch.dict(os.environ,self.env,clear=True):
            p=self.people/'run.usdz';raw=p.read_bytes();p.unlink()
            with self.assertRaisesRegex(ValueError,'extra or missing'):crew.verified_pack()
            p.write_bytes(raw); extra=self.people/'mixamo-run-male.usdz';extra.write_bytes(b'raw master not allowed')
            with self.assertRaisesRegex(ValueError,'extra or missing'):crew.verified_pack()
            extra.unlink();p.unlink();p.symlink_to(self.oracle)
            with self.assertRaisesRegex(ValueError,'nonregular'):crew.verified_pack()

    def test_receipt_mutation_or_redirect_rejected(self):
        with patch.object(crew,'PINNED',self.oracle),patch.dict(os.environ,self.env,clear=True):
            receipt=self.pack/'manifest.json';old=receipt.read_bytes();receipt.write_bytes(old+b' ')
            with self.assertRaisesRegex(ValueError,'unmodified manifest'):crew.verified_pack()
            receipt.write_bytes(old);self.people.rename(self.pack/'real-people');self.people.symlink_to(self.pack/'real-people',target_is_directory=True)
            with self.assertRaisesRegex(ValueError,'exactly'):crew.verified_pack()

    def test_unsafe_destination_refused(self):
        with patch.object(crew,'PINNED',self.oracle),patch.dict(os.environ,self.env,clear=True):
            with self.assertRaisesRegex(ValueError,'staged bundle'):crew.stage(crew.ROOT/'games/driftline')
            sentinel=self.cache/'unrelated/games/driftline';sentinel.mkdir(parents=True);(sentinel/'game.json').write_text('{"title":"Driftline"}')
            with self.assertRaisesRegex(ValueError,'staged bundle'):crew.stage(sentinel)

    @unittest.skipUnless(os.getenv('FLIGHT_CREW_PACK'),'Actual binary witness is owner-cache opt-in, not public CI')
    def test_optional_actual_owner_cache(self):
        pack,files,manifest=crew.verified_pack();self.assertEqual(len(files),12)
        out=crew.stage(self.dest)
        for f in manifest['files']:
            if f.endswith('.usdz'):
                with zipfile.ZipFile(out/Path(f).name) as z:
                    names=set(z.namelist());self.assertEqual(names,{'Actor.usdc','Body.jpg'} if Path(f).stem in crew.MODELS else {'Actor.usdc'})
                    self.assertTrue(all(i.compress_type==zipfile.ZIP_STORED for i in z.infolist()))
            self.assertEqual((out/Path(f).name).read_bytes(),(pack/f).read_bytes())

if __name__=='__main__':unittest.main()
