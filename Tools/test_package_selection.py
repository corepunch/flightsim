#!/usr/bin/env python3
"""Check product composition without compiling or packaging an application."""
import json
import shlex
import subprocess
import tempfile
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
PRODUCTS = {
    # product: (world plugins, game modules, native modules, Buildings library)
    "KestrelFrontier": ({"Space"}, {"KestrelFrontier"}, set(), False),
    "Crosswind1944": ({"Space", "Terrain"}, {"KestrelFrontier"}, set(), True),
    "SignalBreach": ({"BSP"}, {"SignalBreach"}, {"SignalBreach"}, False),
    "HarborDistrict": (set(), {"HarborDistrict"}, {"HarborDistrict"}, True),
}
WORLD = {"BSP", "Space", "Terrain"}
SOURCES = {
    "BSP": {"BSPCollision", "BSPGeometry", "BSPLightmapJPEG", "BSPQuake3",
            "BSPQuake3Visibility", "BSPVisibility", "BSPWorld"},
    "Space": {"SpaceSky", "CapitalView"},
    "Terrain": {"Terrain", "TerrainMap"},
}


def run(*args):
    return subprocess.check_output(args, cwd=ROOT, text=True, stderr=subprocess.PIPE)


class ProductSelection(unittest.TestCase):
    def test_native_link_plans(self):
        for target in ("all", "ios"):
            outputs = set()
            for game, (plugins, modules, native, uses_buildings) in PRODUCTS.items():
                with self.subTest(target=target, game=game):
                    plan = run("make", "-nB", target, f"GAME={game}")
                    links = [line for line in plan.splitlines()
                             if " -o " in line and line.endswith(('/KestrelFrontier"', '/KestrelFrontier.tmp"'))]
                    self.assertEqual(len(links), 1)
                    args = shlex.split(links[0])
                    outputs.add(args[-1])
                    world_sources = {part for part in args if part.endswith(".m.o") and "/Plugins/" in part}
                    selected = {pkg for pkg in WORLD if any(f"/Plugins/{pkg}/" in x for x in world_sources)}
                    self.assertEqual(selected, plugins)
                    for pkg, names in SOURCES.items():
                        for name in names:
                            present = any(path.endswith(f"/Plugins/{pkg}/Render/{name}.m.o") for path in world_sources)
                            self.assertEqual(present, pkg in plugins, f"{pkg}/{name}")
                    for kind, expected in (("Game", modules), ("Native", native)):
                        actual = {part.split("/Games/")[1].split("/")[0] for part in args
                                  if "/Games/" in part and f"/{kind}/" in part.split("/Games/")[1] and part.endswith(".m.o")}
                        self.assertEqual(actual, expected)
                    self.assertEqual(any(x.endswith("/libLibertyBuildings.a") for x in args), uses_buildings)
                    self.assertEqual(any(x.endswith("/FlightBuildings.m.o") for x in args), "Terrain" in plugins)
            self.assertEqual(len(outputs), len(PRODUCTS), "Switching games must not reuse another game's executable")

    def test_registration_matches_selected_products(self):
        with tempfile.TemporaryDirectory() as work:
            for game, (plugins, modules, _, _) in PRODUCTS.items():
                with self.subTest(game=game):
                    target = Path(work) / "Register.m"
                    run("Tools/packages.py", "register", str(target), game)
                    calls = {line.strip().split("Register(")[0] for line in target.read_text().splitlines()
                             if line.startswith("    ") and "Register(registry);" in line}
                    self.assertEqual(calls & WORLD, plugins)
                    self.assertEqual(calls & PRODUCTS.keys(), modules)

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
                    manifest = json.loads((ROOT / "Games" / member / "game.json").read_text())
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
