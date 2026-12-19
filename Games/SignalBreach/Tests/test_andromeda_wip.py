"""Private study contracts, using synthetic tiles. Does not build or run the game."""
import json
from pathlib import Path
import re
import subprocess
import sys
import tempfile
import unittest
from PIL import Image

GAME = Path(__file__).resolve().parents[1]
ROOT = GAME.parents[1]
sys.path.insert(0,str(GAME/"Tools"))
import andromeda_wip as kit


class AndromedaWIP(unittest.TestCase):
    def test_only_local_simulator_can_select_pack(self):
        source = (GAME/"Native/BreachDepot.m").read_text()
        mode=(GAME/"Native/BreachMode.m").read_text()
        self.assertRegex(source, r'#if TARGET_OS_SIMULATOR && TARGET_OS_IOS\s+BOOL BreachDepotStudyRequested')
        self.assertRegex(mode, r'#if TARGET_OS_SIMULATOR && TARGET_OS_IOS\s+study=BreachDepotStudyRequested\(\)')
        self.assertIn('if (!study)',mode)
        self.assertIn('if (!study)',source)
        self.assertIn('NSApplicationSupportDirectory',source)
        self.assertIn('DepotServiceSheet(study[@"industrial/service-panels"])',source)
        self.assertNotIn('DepotImage(@"industrial/service-panels")',source)
        self.assertIn("discard_fragment()",source)
        bundler=(ROOT/"Tools/bundle-resources.sh").read_text()
        self.assertIn("--exclude '/Art/'",bundler)
        ignored=kit.LOCAL/kit.STUDY/"materials.json"
        subprocess.run(["git","check-ignore","--quiet",str(ignored)],cwd=ROOT,check=True)
        self.assertFalse(subprocess.check_output(["git","ls-files","--",str(kit.LOCAL)],cwd=ROOT))
        # Verify the full alias list against the actual in-game BSP material palette.
        tiles=re.search(r'NSArray \*tiles\s*=\s*@\[(.*?)\];',source,re.S)[1]
        aliases=set(re.findall(r'@"([^"]+)"',tiles))-{"liquids/coolant"}
        aliases.update(k+"-emit" for k in list(aliases) if k.startswith("lights/"))
        self.assertEqual(aliases,set(kit.files())-set(kit.DECKS))
        self.assertEqual(len(set(kit.DECKS.values())),len(kit.DECKS))
        self.assertTrue(set(kit.DECKS.values()).isdisjoint(kit.BASE.values()))
        self.assertIn('if ([role hasPrefix:@"andromeda-floor/"]) palette[role]=DepotTextureMaterial',source)

    def test_allowlisted_tiles_emission_and_cutouts_publish_together(self):
        with tempfile.TemporaryDirectory() as temp:
            pack=Path(temp)/"pack"; output=Path(temp)/"out"
            for i,src in enumerate(sorted(set(kit.files().values())|set(kit.CELLS))):
                p=pack/"textures"/("andromeda_"+src); p.parent.mkdir(parents=True,exist_ok=True)
                tile=Image.new("RGB",(8,8),(20+i,40,52))
                if p.suffix==".tga":
                    tile=tile.convert("RGBA"); tile.putalpha(255)
                    tile.paste((50,80,40,0),(0,0,4,8))
                tile.save(p)
            count,roles=kit.stage(pack,output)
            manifest=json.loads((output/"materials.json").read_text())
            self.assertEqual(set(manifest),set(kit.files())|{"industrial/service-panels"})
            self.assertEqual(roles,len(manifest))
            level=json.loads((output/"cold-return.json").read_text())
            self.assertEqual(level["schema"],2)
            self.assertLess({row[0] for row in level["art"]},set(manifest))
            self.assertEqual(count,len(set(kit.files().values())|set(kit.CELLS)))
            for key,src in kit.files().items():
                self.assertEqual((output/manifest[key]).read_bytes(),(pack/"textures"/("andromeda_"+src)).read_bytes())
            with Image.open(output/manifest["industrial/service-panels"]) as atlas:
                self.assertEqual((512,512),atlas.size)
                self.assertEqual([atlas.getpixel((x,128))[3] for x in (24,220,280,470)], [0,255,0,255])
                self.assertEqual(atlas.getpixel((24,380))[3],255)
            broken=pack/"textures"/("andromeda_"+kit.files()["lights/strip-amber-emit"])
            broken.unlink()
            with self.assertRaises(FileNotFoundError): kit.stage(pack,output)
            self.assertEqual(manifest,json.loads((output/"materials.json").read_text()))


if __name__=="__main__": unittest.main()
