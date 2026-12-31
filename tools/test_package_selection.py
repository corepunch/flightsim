#!/usr/bin/env python3
"""Check product composition without compiling or packaging an application."""
import json
import re
import runpy
import shlex
import subprocess
import sys
import tempfile
import unittest
from concurrent.futures import ThreadPoolExecutor
from pathlib import Path

# CI runs in isolated mode, without the script directory on the import path.
sys.path.insert(0, str(Path(__file__).resolve().parent))
from packages import GAME_DIRS, ROOT

PRODUCTS = {
    # product: (packages, game modules, client modules)
    "Arcline": ({"mesh", "vehicle", "tracks", "procedural", "capture"}, set(), {"Arcline"}),
    "KestrelFrontier": ({"flight", "space", "sky", "mission", "event-actions", "campaign"}, {"KestrelFrontier"}, set()),
    # Terrain uses Buildings; its SceneKit adapter now consumes the shared Mesh library.
    "Crosswind1944": ({"flight", "space", "sky", "mission", "event-actions", "campaign", "buildings", "terrain", "mesh"}, {"KestrelFrontier"}, set()),
    # Cold Return uses the versioned BSP provider; the tactical grid remains game data.
    "SignalBreach": ({"world-triggers", "event-actions", "grid", "mesh", "locomotion", "skeletal", "bsp", "sky"}, {"SignalBreach"}, {"SignalBreach"}),
    # Harbor's native vehicle art uses MeshWheelRing* and MeshTriangleElement16.
    "HarborDistrict": ({"buildings", "city", "sky", "mesh", "vehicle", "vehicle-damage", "locomotion", "skeletal", "sandbox", "character-pack", "bsp"}, set(), {"HarborDistrict"}),
    "Driftline": ({"world-triggers", "flight", "space", "sky", "mission", "event-actions", "campaign", "mesh", "locomotion", "skeletal", "bsp", "sandbox", "character-pack"}, {"KestrelFrontier", "Driftline"}, {"Driftline"}),
}
SUBSYSTEMS = {
    "flight": {"shared/ShipMove.c", "client/Client.m", "client/ClientView.m", "server/Server.m"},
    "mission": {"mission/MissionRunner.m", "mission/MissionEvents.m", "mission/MissionObjective.m", "mission/MissionArrivals.m"},
    "campaign": {"story/Story.m", "story/Progress.m", "app/CampaignHost.m", "app/CampaignLaunch.m",
                 "app/GameCenter.m", "app/KestrelStore.m", "shop/Shop.m"},
}
SOURCES = {
    "event-actions": {"game/ActionBindings"},
    "character-pack": {"SkeletalLocalCharacterPack", "SkeletalGroundClipMotion"},
    "capture": {"Capture"},
    "procedural": {"Noise", "ProceduralTextures"},
    "locomotion": {"client/Locomotion", "client/Stride", "client/SolePlacement"},
    "skeletal": {"Skeletal", "SkeletalCharacterMotion", "SkeletalSceneMotion"},
    "vehicle-damage": {"VehicleDamage"},
    "tracks": {"TrackDefinition", "TrackPath", "TrackSections", "render/TrackMesh",
               "render/TrackScenery", "render/TrackTextures"},
    "vehicle": {"Vehicle"},
    "grid": {"game/Grid"},
    "mesh": {"MeshBuilder"},
    "sandbox": {"SandboxMove", "SandboxCamera", "SandboxInteract", "SandboxPatrol"},
    "bsp": {"render/BSPCollision", "render/BSPDirectFixture", "render/BSPGeometry", "render/BSPLightmapJPEG", "render/BSPMetal", "render/BSPQuake3",
            "render/BSPQuake3Visibility", "render/BSPVisibility", "render/BSPWorld"},
    "space": {"render/CapitalView"},
    "sky": {"render/SpaceSky", "render/HorizonTileSky"},
    "terrain": {"render/Terrain", "render/TerrainMap"},
}


def run(*args):
    return subprocess.check_output(args, cwd=ROOT, text=True, stderr=subprocess.PIPE)


class ProductSelection(unittest.TestCase):
    def test_shared_texture_sets(self):
        run("python3", "-B", "tools/art/test_texture_sets.py")

    def test_directory_names(self):
        roots = {"sources", "plugins", "resources", "tools", "games"}
        tracked = run("git", "ls-files", "-z", "--cached", "--others", "--exclude-standard", "--", *sorted(roots)).split("\0")
        folders = {parent for file in tracked for parent in Path(file).parents if parent != Path(".")}
        self.assertTrue({Path(root) for root in roots} <= folders)
        for folder in folders:
            if folder.parts[0] not in roots or not (ROOT / folder).is_dir():
                continue
            if folder.suffix == ".lproj" or any(p.suffix == ".xcassets" for p in folder.parents):
                continue
            name = folder.stem if folder.suffix == ".xcassets" else folder.name
            self.assertRegex(name, r"^[a-z][a-z0-9]*(-[a-z0-9]+)*$", str(folder))

    def test_game_directories(self):
        paths = run("zsh", "-euc", 'source tools/flight-packs.sh; for game in ${(k)game_dirs}; do '
                    'print "$game=${game_dirs[$game]}"; done')
        self.assertEqual(dict(line.split("=") for line in paths.splitlines()),
                         {game: str(GAME_DIRS[game].relative_to(ROOT)) for game in PRODUCTS})
        for game in ("HarborDistrict", "Crosswind1944"):
            self.assertEqual(run("tools/packages.py", "game-id", GAME_DIRS[game].name).strip(), game)

    def test_run_targets(self):
        folders = [GAME_DIRS[game].name for game in PRODUCTS]
        plan = run("make", "-n", *[f"run-{folder}" for folder in folders])
        self.assertEqual(plan.splitlines(), [f'GAME="{folder}" ./build.sh run' for folder in folders])
        selected = run("zsh", "-euc", 'source tools/flight-packs.sh; for GAME in "$@"; do '
                       'select_game; print "$game_id"; done', "--", *folders)
        self.assertEqual(selected.splitlines(), list(PRODUCTS))

    def test_ios_install_and_native_link_are_separate(self):
        install = run("make", "-n", "ios", "GAME=signal-breach")
        self.assertEqual(["./build.sh","iphone"], shlex.split(install.strip()))
        self.assertEqual(install, run("make", "-n", "ios", "GAME=SignalBreach"))
        for target in ("ios-install", "iphone"):
            self.assertEqual(install, run("make", "-n", target, "GAME=signal-breach"))
        bundle = run("make", "-n", "ios-device", "GAME=signal-breach")
        self.assertEqual(["./build.sh","ios-device"], shlex.split(bundle.strip()))
        self.assertNotIn("ColdReturnDevelopment", bundle)
        self.assertNotIn("install_cold_return", bundle)
        device = run("make", "-nB", "ios", "GAME=signal-breach", "IOS_PLATFORM=iphoneos")
        self.assertIn("iphoneos-arm64/SignalBreach/KestrelFrontier", device)
        self.assertNotIn("install_cold_return", device)

    def test_native_link_plans(self):
        # Resolve rules from source without consuming another build's dependency files.
        work = tempfile.TemporaryDirectory()
        self.addCleanup(work.cleanup)
        for name in ("Makefile", "tools", "plugins", "games", "sources"):
            (Path(work.name) / name).symlink_to(ROOT / name)
        for target, platform in (("all", "macosx"), ("ios", "iphonesimulator"), ("ios", "appletvsimulator")):
            products = {game: spec for game, spec in PRODUCTS.items()
                        if platform != "macosx" or game != "Arcline"}
            outputs = set()
            with ThreadPoolExecutor(max_workers=4) as pool:
                plans = {game: pool.submit(run, "make", "-C", work.name, "-nB", target, f"GAME={GAME_DIRS[game].name}", f"IOS_PLATFORM={platform}")
                         for game in products}
            for game, (plugins, modules, native) in products.items():
                with self.subTest(platform=platform, game=game):
                    plan = plans[game].result()
                    links = [line for line in plan.splitlines()
                             if " -o " in line and line.endswith(('/KestrelFrontier"', '/KestrelFrontier.tmp"'))]
                    self.assertEqual(len(links), 1)
                    args = shlex.split(links[0])
                    outputs.add(args[-1])
                    objects = [arg for arg in args if arg.endswith((".m.o", ".c.o"))]
                    self.assertEqual(len(objects), len(set(objects)))
                    selected = {path.split("/plugins/")[1].split("/")[0] for path in objects if "/plugins/" in path}
                    self.assertEqual(selected - {"buildings"}, plugins - {"buildings"})
                    self.assertNotRegex(plan, r"games/harbor-district/[^ ]+\.swift\b")
                    self.assertNotRegex(plan, r"plugins/(?:city|buildings)/[^ ]+\.swift\b")
                    city_sources = {path.split("/plugins/")[1][:-2] for path in objects if "/plugins/city/" in path}
                    expected_city = {str(source.relative_to(ROOT / "plugins")) for folder in ("src", "metal", "native")
                                     for source in (ROOT / "plugins/city" / folder).glob("*.m")}
                    expected_city.update({"city/render/CityTime.m", "city/render/CityView.m"})
                    self.assertIn("city/native/CityPresentation.m", expected_city)
                    self.assertIn("city/metal/LCMetalCity.m", expected_city)
                    self.assertNotIn("city-authoring", selected)
                    self.assertEqual(city_sources, expected_city if "city" in plugins else set())
                    building_objects = [path for path in objects if "/plugins/buildings/" in path]
                    self.assertEqual(len(building_objects), int("terrain" in plugins))
                    engine = {path.split("/sources/")[1][:-2] for path in objects if "/sources/" in path}
                    self.assertTrue({"app/Host.m", "render/ShipView.m", "render/HullMaterials.m"} <= engine)
                    shared_ui = {str(p.relative_to(ROOT / "sources")) for p in (ROOT / "sources/ui").rglob("*.m")}
                    self.assertEqual({p for p in engine if p.startswith("ui/")}, shared_ui)
                    plugin_ui = {str(p.relative_to(ROOT)) for pkg in plugins
                                 for p in (ROOT / "plugins" / pkg / "ui").rglob("*.m")}
                    linked_ui = {"plugins/" + p.split("/plugins/")[1][:-2] for p in objects
                                 if "/plugins/" in p and "/ui/" in p}
                    self.assertEqual(linked_ui, plugin_ui)
                    for screen in ("FrontEnd.m", "missions/Briefing.m", "menu/MainMenu.m"):
                        self.assertEqual(f"plugins/campaign/ui/{screen}" in linked_ui, "campaign" in plugins)
                    for package, files in SUBSYSTEMS.items():
                        self.assertEqual(engine & files, files if package in plugins else set(), package)
                    if platform != "macosx":
                        for framework in ("CoreMedia", "CoreVideo"):
                            self.assertEqual(framework in args, "capture" in plugins)
                    for framework in ("GameKit", "StoreKit"):
                        self.assertEqual(framework in args, "campaign" in plugins)
                    for path in objects:
                        if "/sources/mission/" in path or any(f"/plugins/{pkg}/game/" in path for pkg in ("grid","world-triggers","event-actions")):
                            self.assertIn("/module/", path)
                    for component in ("WorldTriggers", "WorldMovers"):
                        self.assertEqual(any(path.endswith(f"/plugins/world-triggers/game/{component}.c.o") for path in objects),
                                         "world-triggers" in plugins)
                    for pkg, names in SOURCES.items():
                        for name in names:
                            present = any(path.endswith(f"/plugins/{pkg}/{name}.m.o") for path in objects)
                            self.assertEqual(present, pkg in plugins, f"{pkg}/{name}")
                    for kind, expected in (("game", modules), ("cgame", native)):
                        actual = {part.rsplit("/games/", 1)[1].split("/")[0] for part in args
                                  if "/games/" in part and part.endswith(".m.o")
                                  and part.rsplit("/games/", 1)[1].split("/")[1] == kind}
                        self.assertEqual(actual, {GAME_DIRS[name].name for name in expected})
                    if game == "Arcline":
                        self.assertIn("app/mainIOS.m", engine)
                        self.assertIn("world/World.m", engine)
                        race = {p.split("/games/arcline/")[1][:-2] for p in objects if "/games/arcline/" in p}
                        self.assertEqual(race, {str(p.relative_to(GAME_DIRS[game]))
                                                for p in (GAME_DIRS[game] / "cgame").rglob("*.m")})
                        self.assertFalse(any(Path(p).name == "main.m" for p in race))
                    self.assertEqual(any(x.endswith("/libLibertyBuildings.a") for x in args), "buildings" in plugins)
                    self.assertEqual(any(x.endswith("/FlightBuildings.m.o") for x in args), "terrain" in plugins)
            self.assertEqual(len(outputs), len(products), "Switching games must not reuse another game's executable")

    def test_registration_matches_selected_products(self):
        with tempfile.TemporaryDirectory() as work:
            for game, (plugins, modules, native) in PRODUCTS.items():
                with self.subTest(game=game):
                    target = Path(work) / "Register.m"
                    run("tools/packages.py", "register", str(target), game)
                    calls = re.findall(r"^    (\w+)\(registry\);", target.read_text(), re.MULTILINE)
                    host = "CampaignHost" if "campaign" in plugins else "LocalHost"
                    self.assertIn(f"return {host}.class;", target.read_text())
                    linked = run("tools/packages.py", "folders", game).split()
                    self.assertEqual(set(linked), plugins)
                    hooks = []
                    resolved = set()
                    for package in linked:
                        manifest = json.loads((ROOT / "plugins" / package / "package.json").read_text())
                        self.assertTrue(set(manifest["depends"]) <= resolved)
                        resolved.add(manifest["name"])
                        if not manifest.get("library"):
                            hook = manifest["register"]
                            sources = (ROOT / "plugins" / package).glob("*.m")
                            self.assertTrue(any(f"void {hook}(EngineRegistry" in src.read_text() for src in sources), hook)
                            hooks.append(hook)
                    chain = run("tools/packages.py", "chain", game).split()
                    registered = [name for name in reversed(chain) if name in (modules | native)]
                    self.assertEqual(calls, hooks + [f"{name}Register" for name in registered])

    def test_provider_selection_matches_product_chain(self):
        expected = {
            "Arcline": {},
            "KestrelFrontier": {"space": "corepunch.space"},
            "Crosswind1944": {"space": "corepunch.space", "terrain": "corepunch.terrain"},
            "SignalBreach": {"world": "corepunch.bsp", "sky": "corepunch.sky"},
            "HarborDistrict": {"world": "corepunch.bsp"},
            "Driftline": {"space": "corepunch.space", "world": "corepunch.bsp"},
        }
        for game, providers in expected.items():
            with self.subTest(game=game):
                selected = {}
                for member in reversed(run("tools/packages.py", "chain", game).split()):
                    manifest = json.loads((GAME_DIRS[member] / "game.json").read_text())
                    selected.update(manifest.get("providers", {}))
                self.assertEqual(selected, providers)

    def test_every_game_uses_a_positive_resource_layout(self):
        # Exercise the actual copier for every product on clean AND dirty outputs.
        public = {"game.json", "data/stats.json", "ui/icon.png", "CREDITS.md",
                  "models/LICENSE.txt", "LICENSE.txt", "data/people/atlas.png"}
        private = {"art/paint.png", "game/Main.m", "cgame/HUD.m", "build/old",
                   "tools/script.sh", "tests/log", "docs/design.md", "unknown/draft.png",
                   "packaging/apple/Info.plist", "README.md", "models/NOTES.md",
                   "data/.DS_Store", "data/LocalCharacterPacks/sample/manifest.json",
                   "data/copied/model-civilian.plist", "data/copied/rig-humanoid.plist",
                   "data/copied/donor.skb", "data/copied/donor.ska"}
        with tempfile.TemporaryDirectory() as work:
            for game in PRODUCTS:
                with self.subTest(game=game):
                    source = Path(work)/game/"source"
                    shipped = public if game not in ("Driftline", "HarborDistrict") else public - {"data/people/atlas.png"}
                    for rel in public | private:
                        target = source / rel
                        target.parent.mkdir(exist_ok=True, parents=True)
                        target.write_text(rel)
                    if game == "HarborDistrict":
                        (source/"maps").mkdir()
                        (source/"maps/Smena.json").write_text("{}")
                    baked = {"models/props/Bed.scn", "models/capital/Freighter.meshpack", "terrain/map/floor.scn"}
                    for kind in ("clean", "incremental"):
                        dest = Path(work)/game/kind
                        dest.mkdir()
                        if kind == "incremental":
                            for rel in public | private | baked | {"old-draft/leftover.png", "old-draft/stray.scn"}:
                                target = dest / rel
                                target.parent.mkdir(exist_ok=True, parents=True)
                                target.write_text("stale")
                        run("zsh", "tools/flight-packs.sh", game, str(source), str(dest))
                        files = {str(f.relative_to(dest)) for f in dest.rglob("*") if f.is_file()}
                        self.assertEqual(files, shipped | (baked if kind == "incremental" else set()), (game, kind))
                        for rel in shipped:
                            self.assertEqual((dest/rel).read_text(), rel)
                    self.assertTrue(all((source / rel).is_file() for rel in private))

    def test_metal_city_pack_retirement(self):
        stage = runpy.run_path(str(ROOT / "plugins/city-authoring/tools/metal/stage.py"))
        with tempfile.TemporaryDirectory() as work:
            dest = Path(work)
            for name in ("smena", "old", "unrelated"):
                folder = dest / "city" / name
                folder.mkdir(parents=True)
                for file in (*stage["PACK"], stage["LIBRARY"]) if name != "unrelated" else ("world.bin",):
                    (folder / file).write_bytes(b"fixture")
            stage["prune_packs"](dest, {"smena"})
            self.assertFalse((dest / "city/old").exists())
            self.assertTrue((dest / "city/smena/City.metallib").is_file())
            stage["stage"](dest, dest / "cache", "macosx", [])
            self.assertFalse((dest / "city/smena").exists())
            self.assertTrue((dest / "city/unrelated/world.bin").is_file())

    def test_harbor_runtime_resource_selection_and_pruning(self):
        # Independent exact runtime manifest. Exercise the same rsync copy as
        # the production bundler, including incremental receiver-only debris.
        names = {"terrain.plan", "world.bin", "traffic.bin", "routes.json",
                 "activity.json", "buildings.plan", "buildings.bin", "landcover.png",
                 "radar.bin", "layout.json", "elevated-rail.json", "missions.json"}
        expected = {f"data/maps/{city}/{name}" for city in ("smena", "second") for name in names}
        poster = "data/maps/smena/shelter-posters.jpg"
        expected.add(poster)
        expected |= {"game.json", "strings/en.json", "data/city-photos.bin",
                     "data/vehicles/lineup/fleet.json", "data/characters/cast.json"}
        authoring = {"data/maps/smena/radar.jpg", "data/coast/sky.jpg", "data/coast/sky-overcast.jpg", "data/coast/horizon.png", "data/coast/horizon.json", "maps/Smena.json", "maps/Second.json", "guides/assets.md",
                     "Play-PortFortune.command", "examples/market.js", "README.md",
                     "data/maps/smena/street-windows.jpg", "data/maps/smena/runtime.json",
                     "data/maps/smena/local-preview/debug.png", "data/maps/old/routes.json",
                     "data/maps/smena/.DS_Store", "data/people/player.usdz", "data/people/.DS_Store",
                     "data/maps/smena/shelter-posters-preview.jpg"}
        receiver_only = {"data/coast/sky.jpg", "data/coast/sky-overcast.jpg", "data/coast/horizon.png", "data/coast/horizon.json", "data/maps/smena/old-preview.png", "data/maps/deleted/buildings.bin",
                         "maps/old-source.json", "guides/old.md",
                         "data/maps/second/shelter-posters.jpg"}
        with tempfile.TemporaryDirectory() as work:
            source, destination = Path(work)/"game", Path(work)/"bundle"
            for path in expected | authoring:
                file = source/path
                file.parent.mkdir(parents=True, exist_ok=True)
                file.write_bytes(path.encode())
            for path in receiver_only | authoring:
                file = destination/path
                file.parent.mkdir(parents=True, exist_ok=True)
                file.write_bytes(b"old")
            run("zsh", "-euc", 'source tools/flight-packs.sh; bundle_game_sources "$@"',
                "--", "HarborDistrict", str(source), str(destination))
            self.assertEqual({str(p.relative_to(destination)) for p in destination.rglob("*") if p.is_file()}, expected)
            for path in expected:
                self.assertEqual((destination/path).read_bytes(), (source/path).read_bytes(), path)
            for path in authoring:
                self.assertEqual((source/path).read_bytes(), path.encode())
            # Optional authored artwork is preserved if present, but stale
            # copies are removed when absent (even for an active district).
            (source/poster).unlink()
            expected.remove(poster)
            run("zsh", "-euc", 'source tools/flight-packs.sh; bundle_game_sources "$@"',
                "--", "HarborDistrict", str(source), str(destination))
            self.assertEqual({str(p.relative_to(destination)) for p in destination.rglob("*") if p.is_file()}, expected)
            # Removing an authored district must also remove its cooked files
            # from an existing destination, not just from a clean build.
            (source/"maps/Second.json").unlink()
            run("zsh", "-euc", 'source tools/flight-packs.sh; bundle_game_sources "$@"',
                "--", "HarborDistrict", str(source), str(destination))
            expected = {p for p in expected if not p.startswith("data/maps/second/")}
            self.assertEqual({str(p.relative_to(destination)) for p in destination.rglob("*") if p.is_file()}, expected)

    def test_driftline_baked_station_bundle_prunes_authoring_model_sources(self):
        # The baked BSP, gameplay sidecar and optional cooked fixture channel
        # stay in the bundle; authoring source and private crew never leak.
        with tempfile.TemporaryDirectory() as work:
            source,destination=Path(work)/"game",Path(work)/"bundle"
            keep={"maps/helix.bsp","maps/helix.q3grid","maps/helix.json","maps/helix.direct.json","maps/crew-shifts.json",
                  "data/station-props.json","textures/prop-clinic.jpg","game.json"}
            remove={"maps/helix.world.json","data/people/body.usdz"}
            excluded={"models/props/ClinicalBed.obj","models/props/ClinicalBed.mtl"}
            for rel in keep|remove|excluded:
                f=source/rel;f.parent.mkdir(parents=True,exist_ok=True);f.write_bytes(rel.encode())
            for rel in remove:
                f=destination/rel;f.parent.mkdir(parents=True,exist_ok=True);f.write_bytes(b"stale")
            run("zsh","-euc",'source tools/flight-packs.sh; bundle_game_sources "$@"',
                "--","Driftline",str(source),str(destination))
            self.assertEqual({str(p.relative_to(destination))for p in destination.rglob("*")if p.is_file()},keep)
            for rel in keep|remove|excluded:self.assertEqual((source/rel).read_bytes(),rel.encode())

    def test_shader_selection_and_pruning(self):
        # Reuse the same destination to catch stale optional files.
        with tempfile.TemporaryDirectory() as work:
            for game, expected in (
                ("Crosswind1944", {"sky/shaders/SpaceSky.metal", "sky/shaders/HorizonTileSky.metal", "terrain/shaders/Terrain.metal",
                                  "terrain/shaders/TerrainCommon.metal"}),
                ("KestrelFrontier", {"sky/shaders/SpaceSky.metal", "sky/shaders/HorizonTileSky.metal"}),
                ("Driftline", {"sky/shaders/SpaceSky.metal", "sky/shaders/HorizonTileSky.metal"}),
                ("SignalBreach", {"sky/shaders/SpaceSky.metal", "sky/shaders/HorizonTileSky.metal"}),
                ("HarborDistrict", {"sky/shaders/SpaceSky.metal", "sky/shaders/HorizonTileSky.metal"}),
            ):
                with self.subTest(game=game):
                    packages = run("tools/packages.py", "folders", game).split()
                    if game == "HarborDistrict":
                        self.assertIn("mesh", packages)
                    run("zsh", "-ec", 'source tools/flight-packs.sh; bundle_package_shaders "$@"',
                        "--", work, *packages)
                    root = Path(work) / "plugins"
                    self.assertEqual({str(path.relative_to(root)) for path in root.glob("*/*/*.metal")}, expected)
                    for path in expected:
                        self.assertEqual((root / path).read_bytes(), (ROOT / "plugins" / path).read_bytes())


if __name__ == "__main__":
    unittest.main()
