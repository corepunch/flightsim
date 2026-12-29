"""Private study contracts, using synthetic tiles. Does not build or run the game."""
import json
from pathlib import Path
import subprocess
import shutil
import sys
import tempfile
import unittest
from PIL import Image

GAME = Path(__file__).resolve().parents[1]
ROOT = GAME.parents[1]
sys.path.insert(0,str(GAME/"tools"))
import andromeda_wip as kit


class AndromedaWIP(unittest.TestCase):
    def test_cold_return_remains_default_and_uses_shared_bsp(self):
        manifest=json.loads((GAME/"game.json").read_text())
        self.assertIn("bsp",manifest["packages"])
        self.assertEqual(manifest["providers"]["world"],"corepunch.bsp")
        mode=(GAME/"cgame/BreachTacticsMode.m").read_text()
        self.assertIn("initWithLevelIdentifier:",mode)
        catalog=json.loads((GAME/"environment/levels.json").read_text())
        self.assertEqual(catalog["default"],"cold-return")
        self.assertEqual(catalog["levels"][0],{"id":"cold-return","title":"Cold Return"})
        self.assertNotIn("WorldLoaderV1",mode)
        depot=(GAME/"cgame/BreachDepot.m").read_text()
        self.assertIn('FSGameProviderIdentifier(@"world")',depot)
        self.assertIn('DepotLevelDirectory(identifier)',depot)
        self.assertIn('FSURL(directory,identifier,@"bsp")',depot)
        self.assertIn('DepotJSON(directory,@"battlefield")',depot)
        self.assertNotIn("RelayStation",depot)

    def test_private_materials_stay_outside_the_app(self):
        source=(GAME/"cgame/BreachDepot.m").read_text()
        # Shipping and development use the same bundle. No legacy private
        # directory, receipt check or launch argument can substitute its art.
        self.assertIn('baseDirectory=@"industrial-surfaces"',source)
        self.assertIn('DepotJSON(baseDirectory,@"materials")',source)
        self.assertIn('FSURL(directory,file.stringByDeletingPathExtension,file.pathExtension)',source)
        self.assertIn('DepotAssetMatchesSHA256(diffuse,pins[role])',source)
        for marker in ("--breach-study","ColdReturnDevelopment","Private/Andromeda","ts_andromeda",
                       "NSApplicationSupportDirectory","appStoreReceiptURL","mobileprovision"):
            self.assertNotIn(marker,source)
        self.assertIn("discard_fragment()",(ROOT/"plugins/bsp/shaders/BSP.metal").read_text())
        bundler=(ROOT/"tools/bundle-resources.sh").read_text()
        helper=(ROOT/"tools/flight-packs.sh").read_text()
        self.assertIn("source tools/flight-packs.sh",bundler)
        self.assertIn('bundle_game_sources "$game" "$source_dir" "$output_dir"',bundler)
        copy=helper.split("bundle_game_sources() {",1)[1]
        # Sender-only root allowlist excludes source art and prunes stale bundle copies.
        roots=copy.split("for root in ",1)[1].split("; do",1)[0].split()
        self.assertIn("environment",roots)
        self.assertIn("textures",roots)
        self.assertNotIn("art",roots)
        self.assertIn("--filter 'H /*'",copy)
        self.assertIn("--filter 'H LocalCharacterPacks/'",copy)
        self.assertIn("--delete",copy)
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

    @unittest.skipUnless(shutil.which("zsh") and shutil.which("rsync"), "requires native resource bundler tools")
    def test_bundle_allowlist_prunes_private_source_and_stale_assets(self):
        with tempfile.TemporaryDirectory() as temp:
            source=Path(temp)/"source"; output=Path(temp)/"bundle"
            for relative in ("environment/public.txt","textures/public.txt","art/private.txt",
                             "LocalCharacterPacks/private.txt","unknown-source/private.txt"):
                path=source/relative
                path.parent.mkdir(parents=True,exist_ok=True)
                path.write_text(relative)
            for relative in ("art/private.txt","LocalCharacterPacks/private.txt","unknown-source/private.txt"):
                path=output/relative
                path.parent.mkdir(parents=True,exist_ok=True)
                path.write_text("stale")
            subprocess.run(["zsh",str(ROOT/"tools/flight-packs.sh"),"SignalBreach",
                            str(source),str(output)],cwd=ROOT,check=True)
            self.assertEqual({str(path.relative_to(output)) for path in output.rglob("*") if path.is_file()},
                             {"environment/public.txt","textures/public.txt"})

    def test_only_active_deck_materials_are_staged(self):
        used={row[0] for row in kit.cold_return.load()["art"]}
        used.update(role+"-emit" for role in list(used) if role.startswith(("lights/","andromeda-lamp/")))
        self.assertEqual(used,set(kit.files())|{"industrial/service-panels"})
        source=(GAME/"cgame/BreachDepot.m").read_text()
        self.assertEqual(len(set(kit.DECKS.values())),len(kit.DECKS))
        self.assertTrue(set(kit.DECKS.values()).isdisjoint(kit.BASE.values()))
        self.assertIn('bindings[emission]',source)
        shader=(ROOT/"plugins/bsp/shaders/BSP.metal").read_text()
        self.assertIn("lightmapTexture.sample(surfaceSampler, in.atlasUV)",shader)
        self.assertIn("baseTexture.sample(baseSampler, in.diffuseUV)",shader)
        self.assertIn("surface.emission=image;",source)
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
            output.mkdir()
            stale=output/"floors_retired.jpg"
            stale.touch()
            (output/"materials.json").write_text(json.dumps({"retired":stale.name}))
            count,roles=kit.stage(pack,output)
            self.assertFalse(stale.exists())
            manifest=json.loads((output/"materials.json").read_text())
            self.assertEqual(set(manifest),set(kit.files())|{"industrial/service-panels","industrial/prop-detail"})
            self.assertEqual(roles,len(manifest))
            level=json.loads((output/"cold-return.json").read_text())
            self.assertEqual(level["schema"],2)
            self.assertTrue(level["propMeshes"])
            with Image.open(output/manifest["industrial/prop-detail"]) as detail:
                self.assertEqual(detail.size,(256,256))
            self.assertEqual(level["tactics"],kit.compile_grid(kit.cold_return.load()))
            self.assertLess({row[0] for row in level["art"]},set(manifest))
            baked=level["radiosity"]
            self.assertEqual(len(baked["charts"]),len(level["art"]))
            self.assertTrue(all(len(c)==6 for r,c in zip(level["art"],baked["charts"]) if r[1]=="deckTrim"))
            self.assertGreater(baked["bounceMean"],0)
            with Image.open(output/baked["atlas"]) as lightmap:
                self.assertEqual(lightmap.size,tuple(baked["size"]))
            # The authored deck includes machine strips as well as wall lamps.
            expected={e["material"] for e in kit.cold_return.load()["emitters"]}
            self.assertLessEqual(set(kit.WALL_LAMPS),expected)
            self.assertEqual({e["material"] for e in level["emitters"]},expected)
            for role in expected:
                self.assertIn(role,manifest)
                self.assertIn(role+"-emit",manifest)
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
