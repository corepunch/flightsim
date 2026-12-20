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
sys.path.insert(0,str(GAME/"tools"))
import andromeda_wip as kit


class AndromedaWIP(unittest.TestCase):
    def test_mac_requires_an_explicit_external_study_directory(self):
        registration = (GAME/"game/SignalBreachRegister.m").read_text()
        depot = (GAME/"cgame/BreachDepot.m").read_text()
        self.assertIn('indexOfObject:@"--breach-study"',depot)
        self.assertIn('index==NSNotFound || index+1>=args.count',depot)
        self.assertIn('return DepotStudyRoot()!=nil',depot)
        self.assertEqual(re.findall(r'NSClassFromString\(@"(.*?)"\)',registration),['BreachTacticsMode'])
        self.assertIn('BreachEffectLight.m', (GAME/"tools/bake-depot.py").read_text())

    def test_ios_study_requires_simulator_or_physical_development_variant(self):
        source = (GAME/"cgame/BreachDepot.m").read_text()
        mode=(GAME/"cgame/BreachTacticsMode.m").read_text()
        self.assertIn('TARGET_OS_IOS && TARGET_OS_SIMULATOR',source)
        self.assertIn('containsObject:@"--breach-study"',source)
        self.assertIn('NSURLIsExcludedFromBackupKey',source)
        self.assertIn('appStoreReceiptURL',source)
        self.assertIn('NSLibraryDirectory',source)
        self.assertIn('objectForInfoDictionaryKey:@"ColdReturnDevelopment"',source)
        self.assertIn('embedded" withExtension:@"mobileprovision"',source)
        self.assertRegex(mode,r'if \(BreachDepotStudyRequested\(\)\) \{\s+_depot=\[\[BreachDepot alloc\] initWithColdReturnMap:.*?;\s+\} else \{')
        self.assertIn('if (!study)',source)
        self.assertIn('NSApplicationSupportDirectory',source)
        self.assertIn('DepotServiceSheet(study[@"industrial/service-panels"])',source)
        self.assertIn('DepotImage(@"industrial/service-panels")',source)  # bundled BSP
        self.assertIn("discard_fragment()",(GAME/"cgame/BreachEffectLight.m").read_text())
        bundler=(ROOT/"tools/bundle-resources.sh").read_text()
        self.assertIn("--exclude '/art/'",bundler)
        ignored=kit.LOCAL/kit.STUDY/"materials.json"
        subprocess.run(["git","check-ignore","--quiet",str(ignored)],cwd=ROOT,check=True)
        self.assertFalse(subprocess.check_output(["git","ls-files","--",str(kit.LOCAL)],cwd=ROOT))
        # Verify the full alias list against the actual in-game BSP material palette.
        palette=re.search(r'DepotTiles\(void\)\s*\{\s*return\s*@\[(.*?)\];',source,re.S)
        self.assertIsNotNone(palette, "the shared depot surface palette must be available")
        tiles=palette[1]
        aliases=set(re.findall(r'@"([^"]+)"',tiles))-{"liquids/coolant"}
        aliases.update(k+"-emit" for k in list(aliases) if k.startswith("lights/"))
        self.assertEqual(aliases,set(kit.files())-set(kit.DECKS)-set(kit.WALL_LAMPS)
                         -{k+"-emit" for k in kit.WALL_LAMPS}-{kit.cold_return.floor_key(r) for r in kit.TRIMS})
        self.assertEqual(len(set(kit.DECKS.values())),len(kit.DECKS))
        self.assertTrue(set(kit.DECKS.values()).isdisjoint(kit.BASE.values()))
        self.assertIn('[role hasPrefix:@"andromeda-floor/"]',source)
        self.assertIn('[role hasPrefix:@"andromeda-lamp/"]',source)
        self.assertIn('material.multiply.mappingChannel=1;',source)
        self.assertIn('material.lightingModelName=SCNLightingModelConstant;',source)
        self.assertEqual(kit.WALL_LAMPS, {
            "andromeda-lamp/blue":("u_lamp3_blue","u_lamp3_blue_blend"),
            "andromeda-lamp/amber":("u_lamp3_or","u_lamp3_or_blend"),
            "andromeda-lamp/guide-blue":("u_lamp4_blue","u_lamp4_blue_blend"),
            "andromeda-lamp/guide-amber":("u_lamp4_or","u_lamp4_or_blend"),
            "andromeda-lamp/gate":("u_lamp7_blue","u_lamp7_blue_blend"),
            "andromeda-lamp/work":("u_lamp5","u_lamp5_blend"),
            "andromeda-lamp/exit":("u_lamplong1_gr","u_lamplong1_gr_blend"),
        })

    def test_allowlisted_tiles_emission_and_cutouts_publish_together(self):
        with tempfile.TemporaryDirectory() as temp:
            pack=Path(temp)/"pack"; output=Path(temp)/"out"
            for i,src in enumerate(sorted(set(kit.files().values())|set(kit.CELLS))):
                p=pack/"textures"/("andromeda_"+src); p.parent.mkdir(parents=True,exist_ok=True)
                trims={"trim/"+stem+".jpg":size for stem,size in kit.TRIMS.values()}
                tile=Image.new("RGB",trims.get(src,(8,8)),(20+i,40,52))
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
            self.assertEqual(level["tactics"],kit.compile_grid(kit.cold_return.load()))
            self.assertLess({row[0] for row in level["art"]},set(manifest))
            baked=level["radiosity"]
            self.assertEqual(len(baked["charts"]),len(level["art"]))
            self.assertTrue(all(len(c)==6 for r,c in zip(level["art"],baked["charts"]) if r[1]=="deckTrim"))
            self.assertGreater(baked["bounceMean"],0)
            with Image.open(output/baked["atlas"]) as lightmap:
                self.assertEqual(lightmap.size,tuple(baked["size"]))
            self.assertEqual({e["material"] for e in level["emitters"]},set(kit.WALL_LAMPS))
            self.assertGreater(len(level["emitters"]),len(level["liveOnly"]))  # most machinery is bake-only
            self.assertLessEqual(len(level["spots"]),48)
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
