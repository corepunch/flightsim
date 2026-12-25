#!/usr/bin/env python3
"""Public/offline verification of the private facade authoring source contract."""
import hashlib
import json
from pathlib import Path
from runpy import run_path
import tempfile
import unittest

api = run_path(str(Path(__file__).resolve().parents[1]/'tools/textures/facade_masters.py'))


class FacadeMasters(unittest.TestCase):
    def test_all_archived_groups_still_match_real_runtime_bytes_and_metadata(self):
        rows = api['lock']()
        textures = api['KIT']/'textures'
        catalog = json.loads((textures/'catalog.json').read_bytes())
        total=0
        for name, row in rows.items():
            items = [r for k in ('facades','bays') for r in catalog[k] if r.get('source')==name]
            if name == 'windows.png':
                items = [r for r in catalog['shared'] if r['name']=='panes']
            self.assertTrue(items,name)
            self.assertEqual(len(items),row['products'],name)
            self.assertEqual(api['cooked_digest'](items,textures),row['productsSHA256'],name)
            api['check_products'](name,items,textures,rows)
            self.assertGreater(max(row['pixels']),512)
            total += len(items)
        self.assertEqual((len(rows),total),(12,125))
        self.assertEqual(sum(r['bytes'] for r in rows.values()),22634263)

    def test_refuses_missing_and_changed_inputs_before_creating_destinations(self):
        with tempfile.TemporaryDirectory() as work:
            root=Path(work); src=root/'download'; dest=root/'assets';src.mkdir();dest.mkdir()
            rows={}
            for n, data in [('one.png',b'one'),('two.png',b'two')]:
                rows[n]={'bytes':len(data),'sha256':hashlib.sha256(data).hexdigest()}
                (src/n).write_bytes(data)
            (dest/'two.png').write_bytes(b'changed')
            with self.assertRaisesRegex(ValueError,'two.png'): api['restore'](src,dest,rows)
            self.assertFalse((dest/'one.png').exists());self.assertEqual((dest/'two.png').read_bytes(),b'changed')
            (dest/'two.png').unlink(); (src/'two.png').unlink()
            with self.assertRaisesRegex(ValueError,'two.png'): api['restore'](src,dest,rows)
            self.assertFalse((dest/'one.png').exists())
            (src/'two.png').write_bytes(b'two')
            api['restore'](src,dest,rows);api['restore'](src,dest,rows)
            self.assertEqual((dest/'one.png').read_bytes(),b'one')

    def test_edited_runtime_or_calibration_invalidates_approved_receipt(self):
        with tempfile.TemporaryDirectory() as work:
            p=Path(work); jpeg=p/'sample.jpg';jpeg.write_bytes(b'approved')
            rows=[{'name':'sample','size':[2,2]}]
            sealed=api['cooked_digest'](rows,p)
            self.assertNotEqual(sealed,api['cooked_digest']([dict(rows[0],size=[1,1])],p))
            jpeg.write_bytes(b'altered');self.assertNotEqual(sealed,api['cooked_digest'](rows,p))


if __name__ == '__main__':
    unittest.main()
