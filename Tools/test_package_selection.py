#!/usr/bin/env python3
"""Check product composition without compiling or packaging an application."""
import json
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
    # product: (packages, game modules, native modules)
    "KestrelFrontier": ({"Flight", "Space", "Mission", "Campaign"}, {"KestrelFrontier"}, set()),
    "Crosswind1944": ({"Flight", "Space", "Mission", "Campaign", "Buildings", "Terrain"}, {"KestrelFrontier"}, set()),
    "SignalBreach": ({"BSP"}, {"SignalBreach"}, {"SignalBreach"}),
    "HarborDistrict": ({"Buildings"}, {"HarborDistrict"}, {"HarborDistrict"}),
}
SUBSYSTEMS = {
    "Flight": {"Shared/ShipMove.c", "Client/Client.m", "Client/ClientView.m", "Server/Server.m"},
    "Mission": {"Mission/MissionRunner.m", "Mission/MissionEvents.m", "Mission/MissionObjective.m", "Mission/MissionArrivals.m"},
    "Campaign": {"Story/Story.m", "Story/Progress.m", "App/CampaignHost.m", "App/CampaignLaunch.m",
                 "App/GameCenter.m", "App/KestrelStore.m", "UI/FrontEnd.m", "UI/Briefing.m", "Shop/Shop.m"},
}
SOURCES = {
    "BSP": {"BSPCollision", "BSPGeometry", "BSPLightmapJPEG", "BSPQuake3",
            "BSPQuake3Visibility", "BSPVisibility", "BSPWorld"},
    "Space": {"SpaceSky", "CapitalView"},
    "Terrain": {"Terrain", "TerrainMap"},
}


def run(*args):
    return subprocess.check_output(args, cwd=ROOT, text=True, stderr=subprocess.PIPE)


class ProductSelection(unittest.TestCase):
    def test_game_directories(self):
        for folder in (ROOT / "Games").iterdir():
            if folder.is_dir():
                self.assertRegex(folder.name, r"^[a-z][a-z0-9]*(-[a-z0-9]+)*$")
        paths = run("zsh", "-euc", 'source Tools/flight-packs.sh; for game in ${(k)game_dirs}; do '
                    'print "$game=${game_dirs[$game]}"; done')
        self.assertEqual(dict(line.split("=") for line in paths.splitlines()),
                         {game: str(GAME_DIRS[game].relative_to(ROOT)) for game in PRODUCTS})

    def test_run_targets(self):
        folders = [GAME_DIRS[game].name for game in PRODUCTS]
        plan = run("make", "-n", *[f"run-{folder}" for folder in folders])
        self.assertEqual(plan.splitlines(), [f'GAME="{folder}" ./build.sh run' for folder in folders])
        selected = run("zsh", "-euc", 'source Tools/flight-packs.sh; for GAME in "$@"; do '
                       'select_game; print "$game_id"; done', "--", *folders)
        self.assertEqual(selected.splitlines(), list(PRODUCTS))

    def test_native_link_plans(self):
        # Resolve rules from source without consuming another build's dependency files.
        work = tempfile.TemporaryDirectory()
        self.addCleanup(work.cleanup)
        for name in ("Makefile", "Tools", "Plugins", "Games", "Sources"):
            (Path(work.name) / name).symlink_to(ROOT / name)
        for target, platform in (("all", "macosx"), ("ios", "iphonesimulator"), ("ios", "appletvsimulator")):
            outputs = set()
            with ThreadPoolExecutor(max_workers=4) as pool:
                plans = {game: pool.submit(run, "make", "-C", work.name, "-nB", target, f"GAME={GAME_DIRS[game].name}", f"IOS_PLATFORM={platform}")
                         for game in PRODUCTS}
            for game, (plugins, modules, native) in PRODUCTS.items():
                with self.subTest(platform=platform, game=game):
                    plan = plans[game].result()
                    links = [line for line in plan.splitlines()
                             if " -o " in line and line.endswith(('/KestrelFrontier"', '/KestrelFrontier.tmp"'))]
                    self.assertEqual(len(links), 1)
                    args = shlex.split(links[0])
                    outputs.add(args[-1])
                    objects = [arg for arg in args if arg.endswith((".m.o", ".c.o"))]
                    self.assertEqual(len(objects), len(set(objects)))
                    selected = {path.split("/Plugins/")[1].split("/")[0] for path in objects if "/Plugins/" in path}
                    self.assertEqual(selected - {"Buildings"}, plugins - {"Buildings"})
                    building_objects = [path for path in objects if "/Plugins/Buildings/" in path]
                    self.assertEqual(len(building_objects), int("Terrain" in plugins))
                    self.assertEqual("Plugins/Buildings/src/LCBuildingGenerator.swift" in plan,
                                     "Buildings" in plugins and (GAME_DIRS[game] / "Swift").is_dir())
                    engine = {path.split("/Sources/")[1][:-2] for path in objects if "/Sources/" in path}
                    self.assertTrue({"App/Host.m", "Render/ShipView.m", "Render/HullMaterials.m"} <= engine)
                    for package, files in SUBSYSTEMS.items():
                        self.assertEqual(engine & files, files if package in plugins else set(), package)
                    for framework in ("GameKit", "StoreKit"):
                        self.assertEqual(framework in args, "Campaign" in plugins)
                    for path in objects:
                        if "/Sources/Mission/" in path:
                            self.assertIn("/module/", path)
                    for pkg, names in SOURCES.items():
                        for name in names:
                            present = any(path.endswith(f"/Plugins/{pkg}/Render/{name}.m.o") for path in objects)
                            self.assertEqual(present, pkg in plugins, f"{pkg}/{name}")
                    for kind, expected in (("Game", modules), ("Native", native)):
                        actual = {part.split("/Games/")[1].split("/")[0] for part in args
                                  if "/Games/" in part and f"/{kind}/" in part.split("/Games/")[1] and part.endswith(".m.o")}
                        self.assertEqual(actual, {GAME_DIRS[name].name for name in expected})
                    self.assertEqual(any(x.endswith("/libLibertyBuildings.a") for x in args), "Buildings" in plugins)
                    self.assertEqual(any(x.endswith("/FlightBuildings.m.o") for x in args), "Terrain" in plugins)
            self.assertEqual(len(outputs), len(PRODUCTS), "Switching games must not reuse another game's executable")

    def test_registration_matches_selected_products(self):
        with tempfile.TemporaryDirectory() as work:
            for game, (plugins, modules, _) in PRODUCTS.items():
                with self.subTest(game=game):
                    target = Path(work) / "Register.m"
                    run("Tools/packages.py", "register", str(target), game)
                    calls = [line.strip().split("Register(")[0] for line in target.read_text().splitlines()
                             if line.startswith("    ") and "Register(registry);" in line]
                    host = "CampaignHost" if "Campaign" in plugins else "LocalHost"
                    self.assertIn(f"return {host}.class;", target.read_text())
                    linked = run("Tools/packages.py", "folders", game).split()
                    self.assertEqual(set(linked), plugins)
                    self.assertEqual(calls, [p for p in linked if p != "Buildings"] + sorted(modules))
                    resolved = set()
                    for package in linked:
                        manifest = json.loads((ROOT / "Plugins" / package / "package.json").read_text())
                        self.assertTrue(set(manifest["depends"]) <= resolved)
                        resolved.add(manifest["name"])

    def test_provider_selection_matches_product_chain(self):
        expected = {
            "KestrelFrontier": {"space": "corepunch.space"},
            "Crosswind1944": {"space": "corepunch.space", "terrain": "corepunch.terrain"},
            "SignalBreach": {"world": "corepunch.bsp"},
            "HarborDistrict": {},
        }
        for game, providers in expected.items():
            with self.subTest(game=game):
                selected = {}
                for member in reversed(run("Tools/packages.py", "chain", game).split()):
                    manifest = json.loads((GAME_DIRS[member] / "game.json").read_text())
                    selected.update(manifest.get("providers", {}))
                self.assertEqual(selected, providers)

    def test_shader_selection_and_pruning(self):
        # Reuse the same destination to catch stale optional files.
        with tempfile.TemporaryDirectory() as work:
            for game, expected in (
                ("Crosswind1944", {"Space/Shaders/SpaceSky.metal", "Terrain/Shaders/Terrain.metal",
                                  "Terrain/Shaders/TerrainCommon.metal"}),
                ("KestrelFrontier", {"Space/Shaders/SpaceSky.metal"}),
                ("SignalBreach", set()),
            ):
                with self.subTest(game=game):
                    packages = run("Tools/packages.py", "folders", game).split()
                    run("zsh", "-ec", 'source Tools/flight-packs.sh; bundle_package_shaders "$@"',
                        "--", work, *packages)
                    root = Path(work) / "Plugins"
                    self.assertEqual({str(path.relative_to(root)) for path in root.glob("*/*/*.metal")}, expected)
                    for path in expected:
                        self.assertEqual((root / path).read_bytes(), (ROOT / "Plugins" / path).read_bytes())


if __name__ == "__main__":
    unittest.main()
