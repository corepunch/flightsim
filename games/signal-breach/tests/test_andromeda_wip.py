"""Private study contracts, using synthetic tiles. Does not build or run the game."""
import json
from pathlib import Path
import subprocess
import sys
import tempfile
import unittest
from PIL import Image

GAME = Path(__file__).resolve().parents[1]
ROOT = GAME.parents[1]
sys.path.insert(0,str(GAME/"tools"))
import andromeda_wip as kit
from pressure_surfaces import stage_surfaces, SURFACES, LENSES
from pressure_surface_guide import guide

FINISHES = set(SURFACES) | {k+"-emit" for k,(region,_,_) in SURFACES.items() if region in LENSES}


class AndromedaWIP(unittest.TestCase):
    def test_campaign_and_private_study_share_native_deck(self):
        manifest=json.loads((GAME/"game.json").read_text())
        self.assertNotIn("bsp",manifest["packages"])
        self.assertNotIn("world",manifest.get("providers",{}))
        mode=(GAME/"cgame/BreachTacticsMode.m").read_text()
        self.assertIn("initWithColdReturnMap:&_map storage:&_storage",mode)
        self.assertIn("initWithMission:_mission map:&_map storage:&_storage",mode)
        self.assertNotIn("WorldLoaderV1",mode)
        depot=(GAME/"cgame/BreachDepot.m").read_text()
        self.assertIn('indexOfObject:@"--breach-study"',depot)
        self.assertIn('@"SignalBreach/Private/Andromeda-v1"',depot)
        self.assertNotIn('@"textures"',depot)

    def test_private_materials_stay_outside_the_app(self):
        source=(GAME/"cgame/BreachDepot.m").read_text()
        self.assertIn('NSURLIsExcludedFromBackupKey',source)
        self.assertIn('appStoreReceiptURL',source)
        self.assertIn('NSLibraryDirectory',source)
        self.assertIn('objectForInfoDictionaryKey:@"ColdReturnDevelopment"',source)
        self.assertIn('embedded" withExtension:@"mobileprovision"',source)
        self.assertIn('if (!study)',source)
        self.assertIn('NSApplicationSupportDirectory',source)
        self.assertIn("discard_fragment()",(GAME/"cgame/BreachEffectLight.m").read_text())
        bundler=(ROOT/"tools/bundle-resources.sh").read_text()
        helper=(ROOT/"tools/flight-packs.sh").read_text()
        self.assertIn("source tools/flight-packs.sh",bundler)
        self.assertIn('bundle_game_sources "$game" "$source_dir" "$output_dir"',bundler)
        copy=helper.split("bundle_game_sources() {",1)[1]
        self.assertIn("--exclude '/art/'",copy)
        self.assertIn("for directory in audio fonts shaders particles strings ui; do",bundler)
        self.assertNotIn("ts_andromeda",bundler)
        self.assertNotIn("ts_andromeda",helper)
        ignored=kit.LOCAL/kit.STUDY/"materials.json"
        subprocess.run(["git","check-ignore","--quiet",str(ignored)],cwd=ROOT,check=True)
        self.assertFalse(subprocess.check_output(["git","ls-files","--",str(kit.LOCAL)],cwd=ROOT))
        # Upstream paths are material identifiers, not a reason to exempt
        # tracked directories from the engine's kebab-case rule. The original
        # vendor pack belongs to local WIP only, not the repository or bundle.
        original=ROOT/"resources/ts_andromeda"
        subprocess.run(["git","check-ignore","--quiet",str(original/"textures/andromeda_floors/u_floor.jpg")],cwd=ROOT,check=True)
        self.assertFalse(subprocess.check_output(["git","ls-files","--",str(original)],cwd=ROOT))

    def test_only_active_deck_materials_are_staged(self):
        level=kit.cold_return.load()
        used={row[0] for row in level["art"]} | {level["door"]["material"]}
        used.update(role+"-emit" for role in list(used) if role.startswith(("lights/","andromeda-lamp/","pressure/")))
        self.assertEqual(used,set(kit.files())|FINISHES|{"industrial/service-panels"})
        source=(GAME/"cgame/BreachDepot.m").read_text()
        self.assertEqual(len(set(kit.DECKS.values())),len(kit.DECKS))
        self.assertTrue(set(kit.DECKS.values()).isdisjoint(kit.BASE.values()))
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

    def test_pressure_paint_uses_private_metal_and_only_lights_the_lenses(self):
        with Image.open(GAME/"art/PressureSurfacesUV.png") as original:
            self.assertEqual(guide().tobytes(),original.convert("RGB").tobytes())
        with tempfile.TemporaryDirectory() as temp:
            path=Path(temp)
            references={}
            for grey in (30,130):
                Image.new("RGB",(32,32),(grey,)*3).save(path/"metal.png")
                mapping={base:"metal.png" for _,base,_ in SURFACES.values()}
                stage_surfaces(path,mapping)
                self.assertTrue(FINISHES.issubset(mapping))
                for role,(island,_,size) in SURFACES.items():
                    with Image.open(path/mapping[role]) as tile:
                        self.assertEqual(tile.size,size)
                        if role in references:
                            self.assertNotEqual(tile.tobytes(),references[role])
                        references[role]=tile.tobytes()
                    if island in LENSES:
                        with Image.open(path/mapping[role+"-emit"]) as glow:
                            self.assertEqual(glow.size,size)
                            self.assertTrue(glow.getbbox())
                            self.assertEqual(glow.getpixel((0,0)),(0,0,0))
                    else:
                        self.assertNotIn(role+"-emit",mapping)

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
            output.mkdir()
            stale=output/"floors_retired.jpg"
            stale.touch()
            (output/"materials.json").write_text(json.dumps({"retired":stale.name}))
            count,roles=kit.stage(pack,output)
            self.assertFalse(stale.exists())
            manifest=json.loads((output/"materials.json").read_text())
            self.assertEqual(set(manifest),set(kit.files())|FINISHES|{"industrial/service-panels","industrial/prop-detail"})
            self.assertEqual(roles,len(manifest))
            level=json.loads((output/"cold-return.json").read_text())
            self.assertEqual(level["schema"],2)
            self.assertTrue(level["propMeshes"])
            with Image.open(output/manifest["industrial/prop-detail"]) as detail:
                self.assertEqual(detail.size,(512,512))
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
                original=(pack/"textures"/("andromeda_"+src)).read_bytes()
                if key in SURFACES:
                    self.assertNotEqual((output/manifest[key]).read_bytes(),original)
                else:
                    self.assertEqual((output/manifest[key]).read_bytes(),original)
            with Image.open(output/manifest["industrial/service-panels"]) as atlas:
                self.assertEqual((512,512),atlas.size)
                self.assertEqual([atlas.getpixel((x,128))[3] for x in (24,220,280,470)], [0,255,0,255])
                self.assertEqual(atlas.getpixel((24,380))[3],255)
            broken=pack/"textures"/("andromeda_"+kit.files()["lights/strip-amber-emit"])
            broken.unlink()
            with self.assertRaises(FileNotFoundError): kit.stage(pack,output)
            self.assertEqual(manifest,json.loads((output/"materials.json").read_text()))


if __name__=="__main__": unittest.main()
