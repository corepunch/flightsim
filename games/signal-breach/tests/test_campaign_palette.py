"""Station source aliases must not permit alternate pixels or samplers in an authored mission."""
import json
import shutil
import sys
import tempfile
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parents[3]
sys.path.insert(0, str(ROOT / 'tools/art'))
from level_surface_palette import CLEAN_ALIASES, read

class CampaignPalette(unittest.TestCase):
    def test_exact_published_clean_aliases_and_fail_closed_on_drift(self):
        src = ROOT / 'resources/industrial-surfaces'
        source, roles, credit = read(src)
        self.assertEqual(len(roles), 58)
        self.assertEqual(len(credit['outputs']), 49)
        self.assertEqual(len(CLEAN_ALIASES), 9)
        for alias, primary in CLEAN_ALIASES.items():
            self.assertEqual(roles[alias], roles[primary])
            self.assertEqual(source['samplers'][alias], source['samplers'][primary])
        alias = 'andromeda-ceiling/observation-cross'
        for fault in ('unknown', 'other canonical texture', 'sampler', 'pixels'):
            with self.subTest(fault=fault), tempfile.TemporaryDirectory() as tmp:
                p=Path(tmp)/'lib';shutil.copytree(src,p)
                plan=json.loads((p/'materials.json').read_text())
                if fault=='unknown':
                    plan['rogue/unreviewed']=plan[alias]
                    plan['samplers']['rogue/unreviewed']=plan['samplers'][alias]
                elif fault=='other canonical texture':plan[alias]=plan['andromeda-wall/observation-accent']
                elif fault=='sampler':plan['samplers'][alias]=['repeat','clamp']
                else:(p/plan[alias]).write_bytes(b'changed source image')
                (p/'materials.json').write_text(json.dumps(plan))
                with self.assertRaisesRegex(ValueError,'checksum'):read(p)
