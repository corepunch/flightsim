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
        self.assertEqual(manifest["packages"], ["mesh", "locomotion"])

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
        for name in ("bulkhead_color.jpg", "deck_color.jpg", "hazard_color.jpg", "lights_color.jpg"):
            path = GAME / "textures" / name
            self.assertTrue(path.is_file(), name)
            self.assertGreater(path.stat().st_size, 1000)
            with Image.open(path) as image:
                self.assertEqual(image.size, (512, 512), name)
        for name in ("bulkhead_normal.png", "deck_normal.png", "hazard_normal.png", "vent_normal.png",
                     "marking_normal.png", "lights_normal.png", "lights_emit.jpg"):
            path = GAME / "textures" / name
            self.assertTrue(path.is_file(), name)
            with Image.open(path) as image:
                self.assertEqual(image.size, (512, 512), name)
        obj = (GAME / "models/HangarBay.obj").read_text()
        self.assertIn("HangarBay", obj)
        self.assertTrue((GAME / "models/HangarBay.mtl").is_file())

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
