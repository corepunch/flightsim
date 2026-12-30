import hashlib
import json
from pathlib import Path
import struct
import tempfile
import unittest
import zlib
from unittest.mock import patch

import texture_sets as ts


def digest(p):
    return hashlib.sha256(p.read_bytes()).digest()


class TextureSets(unittest.TestCase):
    def setUp(self):
        self.catalog = ts.library()

    def test_isolation_and_union_of_real_game_manifests(self):
        for g, expected in {
            'HarborDistrict': {'ts_urban_facades','ts_urban_graffiti','ts_urban_sky'},
            'Driftline': {'ts_people_crew'}, 'Crosswind1944': {'ts_flight_buildings'},
            'SignalBreach': set(), 'KestrelFrontier': set(), 'Arcline': {'ts_vehicle_wheels','ts_meridian_facades','ts_meridian_signs','ts_race_surfaces'}
        }.items():
            self.assertEqual(set(ts.selected([g], self.catalog)), expected, g)
        self.assertEqual(ts.selected(['Driftline','HarborDistrict','HarborDistrict'], self.catalog),
                         ['ts_people_crew','ts_urban_facades','ts_urban_graffiti','ts_urban_sky'])

    def test_vehicle_wheels_stage_only_allowlisted_shared_faces(self):
        with tempfile.TemporaryDirectory() as tmp:
            root = Path(tmp)
            ts.stage(root, ['ts_vehicle_wheels'], self.catalog)
            out = root / 'plugins/mesh/wheels'
            self.assertEqual({p.name for p in out.iterdir()}, {'3.png', '4.png', '8.png'})
            for name in ('3.png', '4.png', '8.png'):
                self.assertEqual((out / name).read_bytes(),
                                 (ts.ROOT / 'games/harbor-district/data/vehicles/shared/wheels' / name).read_bytes())

    def assert_rgb_tiles(self, set_id, expected):
        # Product selection runs on a clean Python installation. Verify the
        # PNG header, chunk checksums and uncompressed RGB row sizes here.
        assets = ts.files(self.catalog[set_id])
        self.assertEqual(set(assets), set(expected))
        self.assertEqual(len({digest(p) for p in assets.values()}), len(assets))
        for name, path in assets.items():
            with self.subTest(tile=name), path.open('rb') as image:
                self.assertEqual(image.read(8), b'\x89PNG\r\n\x1a\n')
                width, height = expected[name]
                self.assertEqual(image.peek(8)[:8], struct.pack('>I4s', 13, b'IHDR'))
                data = bytearray()
                while True:
                    length, kind = struct.unpack('>I4s', image.read(8))
                    payload = image.read(length)
                    self.assertEqual(image.read(4), struct.pack('>I', zlib.crc32(kind + payload)))
                    if kind == b'IHDR':
                        self.assertEqual(struct.unpack('>IIBBBBB', payload), (width, height, 8, 2, 0, 0, 0))
                    elif kind == b'IDAT':
                        data.extend(payload)
                    elif kind == b'IEND':
                        break
                self.assertEqual(len(zlib.decompress(data)), height * (1 + width * 3))

    def test_meridian_prepainted_walls(self):
        names = ('indigo.png', 'bronze.png', 'service.png')
        self.assert_rgb_tiles('ts_meridian_facades', dict.fromkeys(names, (256, 256)))

    def test_race_surfaces(self):
        names = ('asphalt.png', 'ember.png', 'cryo.png', 'acid.png', 'trim.png')
        self.assert_rgb_tiles('ts_race_surfaces', dict.fromkeys(names, (256, 256)))

    def test_meridian_signs(self):
        self.assert_rgb_tiles('ts_meridian_signs', {
            'boards.png': (256, 256), 'sponsors.png': (256, 128),
            'gantry.png': (256, 256), 'digits.png': (128, 64),
        })

    def test_any_game_can_select_facades_without_city_code(self):
        with tempfile.TemporaryDirectory() as tmp:
            d = Path(tmp)
            (d/'game.json').write_text('{"textureSets":["ts_urban_facades"]}')
            with patch.dict(ts.packages.GAME_DIRS, {'Fixture':d}):
                self.assertEqual(ts.selected(['Fixture'], self.catalog), ['ts_urban_facades'])
                (d/'game.json').write_text('{"textureSets":["ts_typo"]}')
                with self.assertRaisesRegex(ValueError,'unknown'): ts.selected(['Fixture'], self.catalog)

    def test_actual_city_catalog_and_provenance(self):
        records = ts.materials('ts_urban_facades', self.catalog['ts_urban_facades'])['materials']
        by_id = {r['id']:r for r in records}
        self.assertEqual(len(by_id),len(records))
        row = by_id['ts_urban_facades/facade/cc0-dock-arches']
        self.assertEqual(row['provenance']['license'], 'CC0-1.0')
        self.assertEqual(row['provenance']['author'], 'Scouser')
        key = 'ts_urban_facades/panel/villa-roof'
        self.assertEqual(by_id[key]['tileMetres'], 2.5)
        self.assertEqual(by_id[key]['provenance']['author'], 'Amal Kumar')
        self.assertTrue(by_id['ts_urban_facades/storefront/market']['record']['glass'])
        self.assertEqual(by_id['ts_urban_facades/storefront/market']['wrap'],'clamp')
        self.assertEqual(by_id['ts_urban_facades/panel/photo_brick']['wrap'],'repeat')

    def test_storefront_survey_credits_and_unverified_fallback(self):
        rows = ts.materials('ts_urban_facades', self.catalog['ts_urban_facades'])['materials']
        by_file = {r['file']:r for r in rows}
        credit = by_file['cc0-old-cleaners.jpg']['provenance']
        self.assertEqual(credit['author'],'Michael Prewett')
        self.assertEqual(credit['license'],'CC0-1.0')
        self.assertEqual(credit['sourceSha256'],
                         '788eb2f796959e52ee679c129a02e71a1594f2fed8d6e38b88ca263f2c61d9f7')
        self.assertEqual(by_file['market.jpg']['provenance']['status'],'unverified')
        self.assertNotIn('license',by_file['market.jpg']['provenance'])

    def test_raster_is_not_calibration(self):
        spec = self.catalog['ts_urban_facades']
        orig = ts.read
        def resized(path):
            result = orig(path)
            if path.name == spec['catalog']:
                row = next(r for r in result['facades'] if r['name']=='facade_center')
                row.update(calibrationSize=[1024,1024],size=[512,512])
            return result
        with patch.object(ts, 'read', side_effect=resized):
            row = next(r for r in ts.materials('ts_urban_facades',spec)['materials']
                       if r['id'].endswith('/facade/facade_center'))
            self.assertEqual(row['rasterPx'],[512,512])
            self.assertEqual(row['calibrationPx'],[1024,1024])
            self.assertTrue(row['record']['floorStrips'])

    def test_person_sets_never_stage_raw_files(self):
        with tempfile.TemporaryDirectory() as tmp:
            for name in ('ts_people_civilian','ts_people_crew'):
                ts.stage(Path(tmp), [name], self.catalog)
                self.assertEqual(list(Path(tmp).iterdir()), [])
                spec = ts.materials(name,self.catalog[name])['atlas']
                self.assertEqual(spec['derived']['targets'],{'pedestrian':[256,256],'hero':[512,512]})
                self.assertEqual(spec['derived']['footwearRegionMax'],[64,64])
                self.assertEqual(spec['runtimeCopiesOfSources'],0)

    def test_actor_source_resolution_is_explicit_and_never_opens_image(self):
        with tempfile.TemporaryDirectory() as tmp:
            path = Path(tmp)/'private.json'
            spec = self.catalog['ts_people_civilian']
            source = '1' * 64
            fixture = {'schemaVersion':1, 'id':'ts_people_civilian','workingOnly':True,
                       'bindingsByProfileAndSlot':{'fixture/2':{'source':source,'role':'shirt'}},
                       'sourcesBySHA256':{source:{'role':'clothing','sourcePixels':[512,256]}}}
            path.write_text(json.dumps(fixture))
            m = ts.actor_material('ts_people_civilian',spec,path,'fixture/2')
            self.assertEqual(m['sha256'],source)
            self.assertEqual(m['id'],'ts_people_civilian/fixture/2')
            with self.assertRaises(ValueError): ts.actor_material('ts_people_crew',spec,path,'fixture/2')
            fixture['workingOnly'] = False; path.write_text(json.dumps(fixture))
            with self.assertRaises(ValueError): ts.actor_material('ts_people_civilian',spec,path,'fixture/2')

    def test_same_bytes_as_preexisting_bundle_layout_and_stale_pruning(self):
        source=ts.ROOT/'plugins/buildings/textures'
        original={p.name for p in source.iterdir() if p.is_file() and not p.name.startswith('.')}
        flight={'Entrance.png','Front.png','Side.png','Roof.png'}
        with tempfile.TemporaryDirectory() as tmp:
            root=Path(tmp); city=root/'plugins/buildings/textures'; terrain=root/'terrain/buildings'
            ts.stage(root, ['ts_urban_facades','ts_urban_graffiti','ts_urban_sky','ts_flight_buildings'],self.catalog)
            self.assertEqual({p.name for p in city.iterdir()}, original-flight)
            self.assertEqual({p.name for p in terrain.iterdir()},flight)
            for p in [*city.iterdir(),*terrain.iterdir()]:
                self.assertEqual(digest(p),digest(source/p.name),p.name)
            (city/'retired.jpg').write_bytes(b'obsolete')
            (root/'unrelated.bin').write_bytes(b'preserve')
            ts.stage(root, ['ts_urban_facades'],self.catalog)
            self.assertFalse(terrain.exists()); self.assertFalse((city/'retired.jpg').exists())
            self.assertFalse((city/'nx.png').exists()); self.assertFalse(any(city.glob('street-art*')))
            self.assertTrue((city/'gallery-facade.jpg').is_file())
            self.assertEqual((root/'unrelated.bin').read_bytes(),b'preserve')

    def test_ambiguous_filename_ownership_fails_before_writing(self):
        registry = dict(self.catalog)
        registry['ts_duplicate'] = dict(registry['ts_urban_sky'])
        with tempfile.TemporaryDirectory() as tmp:
            with self.assertRaisesRegex(ValueError, 'overlapping filenames'):
                ts.stage(Path(tmp), ['ts_urban_sky','ts_duplicate'], registry)
            self.assertEqual(list(Path(tmp).iterdir()), [])

    def test_no_path_traversal_or_symlink_destinations(self):
        for path in ('/tmp/a','a/../b','a//b','./b',''):
            with self.assertRaises(ValueError): ts.safe_relative(path)
        with tempfile.TemporaryDirectory() as tmp:
            root=Path(tmp); (root/'keep').mkdir(); (root/'plugins').symlink_to(root/'keep')
            with self.assertRaisesRegex(ValueError,'unsafe'): ts.stage(root, [], self.catalog)
            self.assertTrue((root/'keep').is_dir())


if __name__ == '__main__':
    unittest.main()
