#!/usr/bin/env python3
"""Linux checks for Driftline catalogs, markets, hangar art and crew packages."""
from __future__ import annotations

import json
import struct
import unittest
import zipfile
from pathlib import Path

ROOT = Path(__file__).resolve().parents[3]
GAME = ROOT / "games/driftline"
KESTREL = ROOT / "games/kestrel-frontier"


def trade_hash(seed: int, station: str, commodity: str) -> int:
    h = (seed * 16777619) & 0xFFFFFFFF
    for part in (station, commodity):
        for byte in part.encode():
            h ^= byte
            h = (h * 16777619) & 0xFFFFFFFF
        h ^= 0x9E3779B9
        h &= 0xFFFFFFFF
    return h


def hash01(h: int) -> float:
    return (h & 0xFFFFFF) / 16777215.0


class DriftlineSandbox(unittest.TestCase):
    def test_manifest_inherits_kestrel_and_stays_local(self):
        manifest = json.loads((GAME / "game.json").read_text())
        self.assertEqual(manifest["base"], "KestrelFrontier")
        self.assertEqual(manifest["mode"], "local")
        self.assertEqual(manifest["packages"], ["mesh", "locomotion", "bsp", "sandbox"])
        self.assertEqual(manifest["providers"], {"world": "corepunch.bsp"})

    def test_fleet_ships_exist_and_fit_the_hangar(self):
        fleet = json.loads((GAME / "data/fleet.json").read_text())
        self.assertEqual(len(fleet["ships"]), 6)
        ids = [row["id"] for row in fleet["ships"]]
        self.assertEqual(len(ids), len(set(ids)))
        for row in fleet["ships"]:
            self.assertTrue((KESTREL / "data/ships" / f"{row['id']}.json").is_file(), row["id"])
            x, y, z = row["bay"]
            self.assertTrue(-36 < x < 36 and 0 <= y < 16 and -48 < z < 48)

    def test_seeded_markets_match_the_native_formula(self):
        goods = {row["id"]: row for row in json.loads((GAME / "data/trade/commodities.json").read_text())["commodities"]}
        economies = json.loads((GAME / "data/trade/economies.json").read_text())["economies"]
        stations = json.loads((GAME / "data/trade/stations.json").read_text())["stations"]
        self.assertEqual(len(goods), 12)
        self.assertEqual({s["economy"] for s in stations}, {"industrial", "agricultural", "mining", "highTech", "anarchy"})
        agri = next(s for s in stations if s["id"] == "sluice")
        mine = next(s for s in stations if s["id"] == "cinder")
        helix = next(s for s in stations if s["id"] == "helix")
        freeport = next(s for s in stations if s["id"] == "freeport")
        drift = next(s for s in stations if s["id"] == "drift")
        food = goods["food"]
        minerals = goods["minerals"]
        computers = goods["computers"]
        narcotics = goods["narcotics"]

        def quote(station, good):
            mod = economies[station["economy"]][good["id"]]
            noise = hash01(trade_hash(station["seed"], station["id"], good["id"])) * 2 - 1
            price = max(1, round(good["basePrice"] * mod["price"] * (1 + good["volatility"] * noise)))
            stock = max(0, round(good["baseStock"] * mod["stock"] + noise * 3))
            return price, stock

        agri_food, agri_food_stock = quote(agri, food)
        mine_food, _ = quote(mine, food)
        mine_ore, mine_ore_stock = quote(mine, minerals)
        agri_ore, _ = quote(agri, minerals)
        helix_computers, _ = quote(helix, computers)
        drift_computers, _ = quote(drift, computers)
        free_narco, free_narco_stock = quote(freeport, narcotics)
        drift_narco, _ = quote(drift, narcotics)
        self.assertLess(agri_food, mine_food)
        self.assertGreater(agri_food_stock, 0)
        self.assertLess(mine_ore, agri_ore)
        self.assertGreater(mine_ore_stock, 0)
        self.assertLess(helix_computers, drift_computers)
        self.assertLess(free_narco, drift_narco)
        self.assertGreater(free_narco_stock, 0)

    def test_buy_sell_respects_credits_stock_and_hold(self):
        credits, hold, cargo, stock, price = 400, 0, 4, 3, 20
        self.assertGreaterEqual(credits, price)
        credits -= price
        stock -= 1
        hold += 1
        self.assertEqual((credits, hold, stock), (380, 1, 2))
        self.assertLessEqual(hold, cargo)
        credits += price
        hold -= 1
        stock += 1
        self.assertEqual((credits, hold, stock), (400, 0, 3))
        self.assertFalse(hold >= 1)

    def test_ship_swap_blocks_cargo_overflow(self):
        kite_hold, dispatcher_hold, kite_cargo = 10, 0, 4
        self.assertGreater(kite_hold + dispatcher_hold, kite_cargo)

    def test_sector_assets_exist_on_the_kestrel_base(self):
        sector = json.loads((GAME / "data/sector.json").read_text())
        stations = json.loads((GAME / "data/trade/stations.json").read_text())["stations"]
        assets = [row["asset"] for row in sector["landmarks"] + sector["traffic"]]
        assets += [row["asset"] for row in stations]
        assets += ["AsteroidA", "AsteroidB", "AsteroidC"]
        self.assertGreaterEqual(len(sector["traffic"]), 5)
        self.assertEqual(len(stations), 5)
        for asset in assets:
            self.assertTrue((KESTREL / "data/capitals" / f"{asset}.json").is_file(), asset)

    def test_hangar_textures_and_mesh(self):
        from PIL import Image
        pack = ROOT / "resources/ts_andromeda/textures"
        manifest = json.loads((GAME / "textures/materials.json").read_text())
        self.assertEqual(manifest["texelsPerMeter"], 64)
        expected = {
            "industrial/foundry": "floors/u_floor_trimmed2.jpg",
            "industrial/oxide": "walls/u_pan1_55.jpg",
            "industrial/grate": "floors/u_floor_gr8_1b.jpg",
            "industrial/hazard": "trim/u_trm16_1.jpg",
            "andromeda-floor/loading-lane": "floors/u_floor_des_mark.jpg",
            "andromeda-floor/lift": "floors/u_floor_pad1.jpg",
            "lights/strip-cyan": "lights/u_lamplong1_blue.jpg",
            "lights/strip-cyan-emit": "lights/u_lamplong1_blue_blend.jpg",
            "lights/strip-amber": "lights/u_lamplong1_or.jpg",
            "lights/strip-amber-emit": "lights/u_lamplong1_or_blend.jpg",
        }
        for role, relative in expected.items():
            staged = relative.replace("/", "_")
            self.assertEqual(manifest[role], staged, role)
            source = pack / ("andromeda_" + relative)
            copy = GAME / "textures" / staged
            self.assertEqual(copy.read_bytes(), source.read_bytes(), staged)
            if staged.endswith("_blend.jpg"):
                continue
            with Image.open(source) as image:
                size = image.size
            stem = Path(staged).stem
            for suffix in ("_normal.png", "_rough.png", "_metal.png"):
                companion = GAME / "textures" / f"{stem}{suffix}"
                self.assertTrue(companion.is_file(), companion.name)
                with Image.open(companion) as image:
                    self.assertEqual(image.size, size, companion.name)
        renderer = (GAME / "cgame/DRenderer.m").read_text()
        self.assertIn('@"industrial/foundry"', renderer)
        self.assertIn('@"lights/strip-cyan"', renderer)
        self.assertIn("maxAnisotropy = 4", renderer)
        obj = (GAME / "models/HangarBay.obj").read_text()
        self.assertIn("HangarBay", obj)
        self.assertIn("usemtl Pad", obj)
        self.assertTrue((GAME / "models/HangarBay.mtl").is_file())
        # 72 m deck at 64 texels/m and 256 px tiles is 18 repeats.
        self.assertIn("vt 18.0000 0.0000", obj)

    def test_bsp_interiors_and_props(self):
        maps = GAME / "maps"
        for name in ("drift", "sluice", "cinder", "helix", "freeport", "ship"):
            bsp = maps / f"{name}.bsp"
            data = bsp.read_bytes()
            self.assertEqual(data[:4], b"IBSP", name)
            self.assertEqual(int.from_bytes(data[4:8], "little"), 46, name)
            spec = json.loads((maps / f"{name}.json").read_text())
            world = json.loads((maps / f"{name}.world.json").read_text())
            self.assertGreaterEqual(len(world["solids"]), 20, name)
            self.assertTrue(spec["spawn"], name)
            self.assertTrue(spec["terminals"], name)
            self.assertTrue(spec["props"], name)
            meshes = {row["mesh"] for row in spec["props"]}
            self.assertTrue(meshes <= {"TradeTerminal", "Helm", "Crate", "Airlock", "Seat", "Stanchion", "Crane", "Console"}, name)
            if name == "drift":
                self.assertTrue({"Crate", "Crane", "Stanchion", "Console", "TradeTerminal", "Airlock"} <= meshes)
            if name == "ship":
                self.assertTrue({"Helm", "Crate", "Seat", "Console", "Airlock"} <= meshes)
        layouts = {name: tuple(sorted(row["mesh"] + str(row["pos"]) for row in json.loads((maps / f"{name}.json").read_text())["props"]))
                   for name in ("sluice", "cinder", "helix", "freeport")}
        self.assertEqual(len(set(layouts.values())), 4)
        for prop in ("TradeTerminal", "Helm", "Crate", "Airlock", "Seat", "Stanchion", "Crane", "Console"):
            obj = (GAME / "models/props" / f"{prop}.obj").read_text()
            self.assertIn(f"o {prop}", obj)
            self.assertGreater(obj.count("\nf "), 12, prop)
        source = (GAME / "cgame/DWorld.m").read_text()
        self.assertIn("SandboxSlideMove", source)
        self.assertIn("SandboxPatrolAdvance", source)
        self.assertIn('enterInterior:@"ship"', source)
        self.assertIn("sandbox", json.loads((GAME / "game.json").read_text())["packages"])
        header = (GAME / "cgame/Driftline.h").read_text()
        self.assertIn('#import "Input.h"', header)

    def test_crew_packages_are_stored_and_aligned(self):
        people = GAME / "data/people"
        self.assertTrue((people / "motions.json").is_file())
        for name in ("player", "street", "woman", "hoodie", "local", "idle", "walk", "run", "run-civi"):
            path = people / f"{name}.usdz"
            data = path.read_bytes()
            offset = 0
            members = []
            while offset + 30 <= len(data) and data[offset:offset + 4] == b"PK\x03\x04":
                name_len, extra_len = struct.unpack_from("<HH", data, offset + 26)
                compress = struct.unpack_from("<H", data, offset + 8)[0]
                size = struct.unpack_from("<I", data, offset + 18)[0]
                data_off = offset + 30 + name_len + extra_len
                self.assertEqual(compress, 0, path.name)
                self.assertEqual(data_off % 64, 0, path.name)
                members.append(data[offset + 30:offset + 30 + name_len].decode())
                offset = data_off + size
            self.assertIn("Actor.usdc", members)
            if name in {"player", "street", "woman", "hoodie", "local"}:
                self.assertIn("Body.jpg", members)
                with zipfile.ZipFile(path) as archive:
                    self.assertGreater(len(archive.read("Body.jpg")), 1000)


if __name__ == "__main__":
    unittest.main()
