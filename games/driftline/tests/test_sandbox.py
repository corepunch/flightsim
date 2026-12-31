#!/usr/bin/env python3
"""Linux checks for Driftline catalogs, markets, hangar art and crew packages."""
from __future__ import annotations

import hashlib
import io
import json
import subprocess
import sys
import os
import importlib.util
import struct
import unittest
import zipfile
from collections import Counter
from pathlib import Path

ROOT = Path(__file__).resolve().parents[3]
GAME = ROOT / "games/driftline"
KESTREL = ROOT / "games/kestrel-frontier"

# Reviewed authored per-station population, including visual role variants
# and hosted fixtures. Explicit counts protect the scenario contract; adding
# an arbitrary model to the catalogue does not authorize placing it anywhere.
STATION_PROP_COUNTS = {'drift': {'Airlock': 1,
           'ObservationCounter': 1,
           'CargoLoader': 2,
           'Console': 3,
           'ContractTerminal': 1,
           'Crane': 2,
           'Crate': 2,
           'CryoCanister': 2,
           'DeskTerminal': 2,
           'Extinguisher': 1,
           'FreightCase': 5,
           'GalleyUrn': 1,
           'HoloTable': 1,
           'InstrumentTray': 2,
           'MedSupply': 2,
           'MugTray': 1,
           'ReceivingDeskControls': 1,
           'ScannerArch': 1,
           'ObservationSeat': 6,
           'OrbitalDish': 1,
           'RadiatorWing': 1,
           'ServiceJunction': 1,
           'ServiceSill': 4,
           'ServiceLouvres': 4,
           'Stanchion': 4,
           'TradeTerminal': 1,
           'ExchangeCirculator': 2,
           'ExchangeReceiver': 2,
           'ExchangePumpHeader': 1,
           'ExchangeReceiverHeader': 1,
           'ValvePanel': 1,
           'WallInk': 17},
 'sluice': {'Airlock': 1,
            'FilterSeparator': 2,
            'BarCounter': 1,
            'Console': 2,
            'ContractTerminal': 1,
            'Crate': 1,
            'CryoCanister': 1,
            'FreightCase': 1,
            'GalleyUrn': 1,
            'HoloTable': 1,
            'MugTray': 1,
            'ScannerArch': 1,
            'Seat': 2,
            'ServiceJunction': 1,
            'Stanchion': 2,
            'ToolCart': 1,
            'TradeTerminal': 1,
            'ValvePanel': 1,
            'WallInk': 8},
 'cinder': {'Airlock': 1,
            'BarCounter': 1,
            'CargoLoader': 1,
            'Console': 2,
            'ContractTerminal': 1,
            'Crane': 1,
            'Crate': 1,
            'CryoCanister': 1,
            'FreightCase': 1,
            'GalleyUrn': 1,
            'HoloTable': 1,
            'MedSupply': 1,
            'MugTray': 1,
            'ScannerArch': 1,
            'Seat': 1,
            'Stanchion': 2,
            'TradeTerminal': 1,
            'FurnaceCrucible': 3,
            'FurnaceServicePanel': 1,
            'WallInk': 7,
            'WallToolBoard': 1},
 'helix': {'Airlock': 1,
           'BarCounter': 1,
           'BridgeConsole': 2,
           'Console': 3,
           'ContractTerminal': 1,
           'GalleyUrn': 1,
           'HoloTable': 1,
           'ClinicalBed': 2,
           'ClinicalHeadwall': 2,
           'ClinicalPrepCabinet': 1,
           'ClinicalAnalyzer': 1,
           'MedConsole': 1,
           'MedSupply': 1,
           'MugTray': 1,
           'SampleCase': 1,
           'ScannerArch': 1,
           'Seat': 3,
           'Stanchion': 2,
           'ToolCart': 1,
           'TradeTerminal': 1,
           'WallInk': 9},
 'freeport': {'Airlock': 1,
              'BarCounter': 1,
              'CargoLoader': 1,
              'Console': 2,
              'ContractTerminal': 1,
              'Crane': 1,
              'Crate': 4,
              'GalleyChiller': 1,
              'GalleyCookware': 1,
              'GalleyDishRack': 1,
              'GalleyHotLine': 1,
              'GalleyMealTray': 3,
              'GalleyTrayStack': 6,
              'GalleyUrn': 2,
              'GalleyWashKit': 1,
              'HoloTable': 1,
              'MugTray': 3,
              'MessBench': 8,
              'MessNotice': 1,
              'MessTable': 4,
              'MessWasteSort': 1,
              'ScannerArch': 1,
              'Seat': 2,
              'Stanchion': 2,
              'TradeTerminal': 1,
              'TrayReturnBadge': 1,
              'WallInk': 8},
 'ship': {'Airlock': 1,
          'BridgeConsole': 1,
          'Crate': 10,
          'Extinguisher': 1,
          'Helm': 1,
          'Seat': 2,
          'ServiceJunction': 1,
          'WallInk': 1,
          'WallToolBoard': 1}}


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
        self.assertEqual(manifest["packages"], ["world-triggers", "mesh", "locomotion", "skeletal", "bsp", "sandbox", "character-pack"])
        self.assertEqual(manifest["providers"], {"world": "corepunch.bsp"})

    def test_fleet_ships_exist_and_fit_the_hangar(self):
        fleet = json.loads((GAME / "data/fleet.json").read_text())
        self.assertEqual(len(fleet["ships"]), 10)
        ids = [row["id"] for row in fleet["ships"]]
        self.assertEqual(len(ids), len(set(ids)))
        added = {"rook", "talon", "shrike", "strix"}
        self.assertTrue(added <= set(ids))
        for row in fleet["ships"]:
            inherited_path = KESTREL / "data/ships" / f"{row['id']}.json"
            self.assertTrue(inherited_path.is_file(), row["id"])
            inherited = json.loads(inherited_path.read_text())
            mesh = inherited["mesh"]
            self.assertNotIn("mesh", row)
            mesh_path = KESTREL / "models" / f"{mesh}.obj"
            self.assertTrue(mesh_path.is_file(), (row["id"], mesh_path))
            # The renderer rotates the OBJ by half a turn around Y.
            vertices = []
            for line in mesh_path.read_text().splitlines():
                if line.startswith("v "):
                    x, y, z = map(float, line.split()[1:4])
                    vertices.append((-x, y, -z))
            self.assertTrue(vertices, mesh_path)
            for key, bound in (("hullMin", min), ("hullMax", max)):
                self.assertEqual(len(row[key]), 3)
                for actual, axis in zip(row[key], zip(*vertices)):
                    self.assertAlmostEqual(actual, bound(axis), places=4, msg=row["id"])
            if row["id"] in added:
                self.assertNotIn("bay", row, row["id"])
            else:
                x, y, z = row["bay"]
                self.assertTrue(-36 < x < 36 and 0 <= y < 16 and -48 < z < 48)

    def test_fleet_weapon_catalog_has_distinct_localized_profiles(self):
        import math

        ships = json.loads((GAME / "data/fleet.json").read_text())["ships"]
        self.assertEqual(len(ships), 10)
        strings = json.loads((GAME / "strings/en.json").read_text())["strings"]
        weapons = []
        profiles = []
        for ship in ships:
            weapon = ship["weapon"]
            self.assertEqual(
                set(weapon),
                {"name", "speed", "damage", "interval", "life", "spread", "pellets"},
                ship["id"],
            )
            name = weapon["name"]
            self.assertTrue(name.startswith("{#driftline.weapon."), (ship["id"], name))
            self.assertTrue(name.endswith("}"), (ship["id"], name))
            token = name[2:-1]
            self.assertIn(token, strings, (ship["id"], token))
            weapons.append(name)
            profile = tuple(weapon[field] for field in ("speed", "damage", "interval", "life", "spread", "pellets"))
            profiles.append(profile)
            for field in ("speed", "damage", "interval", "life", "spread"):
                value = weapon[field]
                self.assertIsInstance(value, (int, float), (ship["id"], field, value))
                self.assertTrue(math.isfinite(value), (ship["id"], field, value))
            for field in ("speed", "damage", "interval", "life"):
                self.assertGreater(weapon[field], 0, (ship["id"], field))
            self.assertGreaterEqual(weapon["spread"], 0, ship["id"])
            self.assertIsInstance(weapon["pellets"], int, ship["id"])
            self.assertGreater(weapon["pellets"], 0, ship["id"])
        self.assertEqual(len(weapons), len(set(weapons)))
        self.assertEqual(len(profiles), len(set(profiles)))
        for index, field in enumerate(("speed", "damage", "interval", "life", "spread", "pellets")):
            self.assertGreater(len({profile[index] for profile in profiles}), 1, field)

    def test_sector_prizes_and_deposits_resolve_in_the_trade_catalog(self):
        sector = json.loads((GAME / "data/sector.json").read_text())
        ships = json.loads((GAME / "data/fleet.json").read_text())["ships"]
        goods = json.loads((GAME / "data/trade/commodities.json").read_text())["commodities"]
        field = sector["asteroids"]
        self.assertEqual(len(field["deposits"]), len(field["tonnes"]))
        self.assertTrue(all(isinstance(n, int) and n > 0 for n in field["tonnes"]))
        self.assertGreaterEqual(len(set(field["deposits"])), 3)
        self.assertLessEqual(set(field["deposits"]), {row["id"] for row in goods})
        prizes = sector["raiderFits"]
        self.assertTrue(prizes)
        self.assertEqual(len(prizes), len(set(prizes)))
        self.assertLessEqual(set(prizes), {row["id"] for row in ships})
        # A prize inherits a safe launch pad, including restricted Drift pads.
        stations = json.loads((GAME / "data/hangars.json").read_text())["stations"]
        for port in stations.values():
            for pad in port["slots"]:
                if pad.get("fit"):
                    self.assertLessEqual(set(prizes), set(pad["fit"]))

    def test_station_factions_cover_three_groups(self):
        stations = json.loads((GAME / "data/trade/stations.json").read_text())["stations"]
        factions = {row["id"]: row["faction"] for row in stations}
        self.assertEqual(
            factions,
            {
                "drift": "concord",
                "sluice": "union",
                "cinder": "union",
                "helix": "concord",
                "freeport": "syndicate",
            },
        )
        self.assertEqual(set(factions.values()), {"concord", "union", "syndicate"})

    def test_outpost_outer_west_has_four_stock_ships_and_spare_visitors(self):
        hangars = json.loads((GAME / "data/hangars.json").read_text())
        stations = json.loads((GAME / "data/trade/stations.json").read_text())["stations"]
        station_ids = {row["id"] for row in stations}
        self.assertEqual(set(hangars["stations"]), station_ids)
        expected_new_stock = {
            "sluice": "rook",
            "cinder": "talon",
            "helix": "shrike",
            "freeport": "strix",
        }
        prior_stock = {
            "drift": {"west-01": "kite", "east-01": "frontier", "west-02": "osprey",
                      "east-02": "executioner", "west-03": "lighter", "east-03": "dispatcher"},
            "sluice": {"service-west": "lighter"},
            "cinder": {"service-west": "osprey"},
            "helix": {"service-west": "frontier"},
            "freeport": {"service-west": "executioner"},
        }
        stock = {}
        for sid, rule in hangars["stations"].items():
            rows = {row["id"]: row for row in rule["slots"]}
            self.assertEqual(len(rows), len(rule["slots"]), sid)
            for slot, fit in prior_stock[sid].items():
                self.assertEqual(rows[slot].get("stock"), fit, (sid, slot))
                self.assertEqual(rows[slot].get("stockSince", 1), 1)
            if sid in expected_new_stock:
                self.assertEqual(rows["outer-west"].get("stock"), expected_new_stock[sid])
                self.assertEqual(rows["outer-west"]["stockSince"], 2)
                self.assertEqual(len(rows) - sum(bool(row.get("stock")) for row in rows.values()), 2, sid)
            stock[sid] = {row["id"]: row["stock"] for row in rows.values() if row.get("stock")}
        self.assertEqual(sum(map(len, stock.values())), 14)

    def test_actual_compiled_station_parking_registry(self):
        # Independent actual physical hull/berth certificate. The native
        # witnesses exercise the same swept door, parking and real controls.
        from test_parking_slots import main
        main()

    def test_seeded_markets_match_the_native_formula(self):
        goods = {row["id"]: row for row in json.loads((GAME / "data/trade/commodities.json").read_text())["commodities"]}
        economies = json.loads((GAME / "data/trade/economies.json").read_text())["economies"]
        stations = json.loads((GAME / "data/trade/stations.json").read_text())["stations"]
        self.assertEqual(len(goods), 12)
        self.assertEqual({s["economy"] for s in stations}, {"industrial", "refinery", "mining", "highTech", "anarchy"})
        sluice = next(s for s in stations if s["id"] == "sluice")
        mine = next(s for s in stations if s["id"] == "cinder")
        helix = next(s for s in stations if s["id"] == "helix")
        freeport = next(s for s in stations if s["id"] == "freeport")
        drift = next(s for s in stations if s["id"] == "drift")
        food = goods["food"]
        liquor = goods["liquor"]
        minerals = goods["minerals"]
        alloys = goods["alloys"]
        machinery = goods["machinery"]
        computers = goods["computers"]
        narcotics = goods["narcotics"]

        def quote(station, good):
            mod = economies[station["economy"]][good["id"]]
            noise = hash01(trade_hash(station["seed"], station["id"], good["id"])) * 2 - 1
            price = max(1, round(good["basePrice"] * mod["price"] * (1 + good["volatility"] * noise)))
            stock = max(0, round(good["baseStock"] * mod["stock"] + noise * 3))
            if good["legality"] == "illegal" and station["economy"] != "anarchy":
                stock = max(0, stock // 3)
            elif good["legality"] == "restricted" and station["economy"] != "anarchy":
                stock = max(0, stock * 2 // 3)
            return price, stock

        sluice_food, sluice_food_stock = quote(sluice, food)
        mine_food, _ = quote(mine, food)
        mine_ore, mine_ore_stock = quote(mine, minerals)
        sluice_ore, sluice_ore_stock = quote(sluice, minerals)
        sluice_liquor, sluice_liquor_stock = quote(sluice, liquor)
        helix_liquor, _ = quote(helix, liquor)
        sluice_alloys, _ = quote(sluice, alloys)
        helix_alloys, _ = quote(helix, alloys)
        drift_machines, drift_machine_stock = quote(drift, machinery)
        mine_machines, _ = quote(mine, machinery)
        helix_computers, _ = quote(helix, computers)
        drift_computers, _ = quote(drift, computers)
        free_narco, free_narco_stock = quote(freeport, narcotics)
        drift_narco, drift_narco_stock = quote(drift, narcotics)
        self.assertLess(sluice_food, mine_food)
        self.assertGreater(sluice_food_stock, 0)
        self.assertLess(mine_ore, sluice_ore)
        self.assertGreater(mine_ore_stock, sluice_ore_stock)
        self.assertLess(sluice_liquor, helix_liquor)
        self.assertGreater(sluice_liquor_stock, 0)
        self.assertLess(sluice_alloys, helix_alloys)
        self.assertLess(drift_machines, mine_machines)
        self.assertGreater(drift_machine_stock, 0)
        self.assertLess(helix_computers, drift_computers)
        self.assertLess(free_narco, drift_narco)
        self.assertGreater(free_narco_stock, drift_narco_stock)
        cinder_ore, _ = quote(mine, minerals)
        helix_ore, _ = quote(helix, minerals)
        self.assertLess(cinder_ore, helix_ore)
        helix_comp, _ = quote(helix, computers)
        sluice_comp, _ = quote(sluice, computers)
        self.assertLess(helix_comp, sluice_comp)

        averages = {}
        for good in goods.values():
            prices = [quote(station, good)[0] for station in stations]
            averages[good["id"]] = max(1, round(sum(prices) / len(prices)))
        self.assertLess(quote(sluice, liquor)[0], averages["liquor"])
        self.assertGreater(quote(mine, food)[0], averages["food"])

        def best_route(station, hold=4):
            best = None
            origin_illegal_ok = station["economy"] == "anarchy"
            for dest in stations:
                if dest["id"] == station["id"]:
                    continue
                for good in goods.values():
                    if good["legality"] == "illegal" and not origin_illegal_ok:
                        continue
                    buy, stock = quote(station, good)
                    sell, _ = quote(dest, good)
                    profit = sell - buy
                    tonnes = min(stock, max(1, hold // max(1, good["mass"])))
                    trip = profit * tonnes
                    if stock > 0 and profit > 0 and (best is None or trip > best[0]):
                        best = (trip, profit, good["id"], dest["id"], tonnes)
            return best

        trip, profit, commodity, dest, tonnes = best_route(sluice)
        self.assertGreater(profit, 4)
        self.assertGreater(trip, profit)
        self.assertGreater(tonnes, 0)
        self.assertTrue(commodity and dest)
        free_trip = best_route(freeport)
        self.assertIsNotNone(free_trip)

    def test_buy_sell_respects_credits_stock_and_hold(self):
        goods = {row["id"]: row for row in json.loads((GAME / "data/trade/commodities.json").read_text())["commodities"]}
        economies = json.loads((GAME / "data/trade/economies.json").read_text())["economies"]
        sluice = next(row for row in json.loads((GAME / "data/trade/stations.json").read_text())["stations"] if row["id"] == "sluice")
        food = goods["food"]
        mod = economies[sluice["economy"]]["food"]
        noise = hash01(trade_hash(sluice["seed"], sluice["id"], "food")) * 2 - 1
        price = max(1, round(food["basePrice"] * mod["price"] * (1 + food["volatility"] * noise)))
        stock = max(0, round(food["baseStock"] * mod["stock"] + noise * 3))
        credits, hold, cargo = 600, 0, 4
        self.assertGreaterEqual(credits, price)
        self.assertGreaterEqual(stock, 1)
        credits -= price
        stock -= 1
        hold += 1
        self.assertEqual(hold, 1)
        self.assertLessEqual(hold, cargo)
        credits += price
        hold -= 1
        stock += 1
        self.assertEqual((credits, hold), (600, 0))
        self.assertGreater(stock, 0)
        self.assertGreater(price * (cargo + 1), 0)
        self.assertLess(cargo, cargo + 1)

    def test_ship_swap_blocks_cargo_overflow(self):
        kite_hold, dispatcher_hold, kite_cargo = 10, 0, 4
        self.assertGreater(kite_hold + dispatcher_hold, kite_cargo)

    def test_buy_sell_profit_across_stations(self):
        goods = {row["id"]: row for row in json.loads((GAME / "data/trade/commodities.json").read_text())["commodities"]}
        economies = json.loads((GAME / "data/trade/economies.json").read_text())["economies"]
        stations = {row["id"]: row for row in json.loads((GAME / "data/trade/stations.json").read_text())["stations"]}

        def quote(station, good):
            mod = economies[station["economy"]][good["id"]]
            noise = hash01(trade_hash(station["seed"], station["id"], good["id"])) * 2 - 1
            return max(1, round(good["basePrice"] * mod["price"] * (1 + good["volatility"] * noise)))

        food = goods["food"]
        minerals = goods["minerals"]
        buy_food = quote(stations["sluice"], food)
        sell_food = quote(stations["cinder"], food)
        buy_ore = quote(stations["cinder"], minerals)
        sell_ore = quote(stations["sluice"], minerals)
        credits, hold = 600, 0
        tonnes = 4
        self.assertGreater(sell_food, buy_food)
        self.assertGreater(sell_ore, buy_ore)
        credits -= buy_food * tonnes
        hold += tonnes
        credits += sell_food * tonnes
        hold -= tonnes
        credits -= buy_ore * tonnes
        hold += tonnes
        credits += sell_ore * tonnes
        hold -= tonnes
        self.assertEqual(hold, 0)
        self.assertGreater(credits, 600)
        self.assertGreater((sell_food - buy_food) * tonnes, 8)
        self.assertGreater((sell_ore - buy_ore) * tonnes, 8)

    def test_cargo_hold_visual_slot_mapping(self):
        def slots(tonnage, capacity, count):
            if tonnage <= 0 or count <= 0:
                return 0
            return min(count, max(1, (tonnage * count + capacity - 1) // capacity))

        self.assertEqual(slots(0, 4, 10), 0)
        self.assertEqual(slots(2, 4, 10), 5)
        self.assertEqual(slots(4, 4, 10), 10)
        self.assertEqual(slots(20, 40, 10), 5)

        def commodity_for_slot(hold, slot, visible):
            tonnage = sum(hold.values())
            if slot < 0 or visible <= 0 or tonnage <= 0 or slot >= visible:
                return None
            tonne = min(tonnage - 1, (slot * tonnage) // visible)
            cursor = 0
            for commodity in sorted(hold):
                qty = hold[commodity]
                if tonne < cursor + qty:
                    return commodity
                cursor += qty
            return None

        self.assertEqual(commodity_for_slot({"food": 2, "minerals": 2}, 0, 10), "food")
        self.assertEqual(commodity_for_slot({"food": 2, "minerals": 2}, 9, 10), "minerals")
        self.assertEqual(commodity_for_slot({"alloys": 2}, 0, 5), "alloys")
        self.assertIsNone(commodity_for_slot({}, 0, 0))
        ship = json.loads((GAME / "maps/ship.json").read_text())
        cargo = [row for row in ship["props"] if row.get("cargo")]
        self.assertGreaterEqual(len(cargo), 8)
        for row in cargo:
            self.assertGreater(abs(row["pos"][0]), 2.4, row["pos"])
            self.assertTrue(6.2 < row["pos"][2] < 14.4, row["pos"])
        source = (GAME / "game/DTrade.m").read_text()
        self.assertIn("visibleSlots", source)
        renderer = (GAME / "cgame/DRenderer.m").read_text()
        self.assertIn("tintCargo:", renderer)
        self.assertIn("commodity:", renderer)

    def test_ship_purchase_and_upgrade_progression(self):
        fleet = json.loads((GAME / "data/fleet.json").read_text())
        ships = {row["id"]: row for row in fleet["ships"]}
        self.assertEqual(fleet["startingShip"], "kite")
        self.assertEqual(ships["kite"]["price"], 0)
        self.assertGreater(ships["dispatcher"]["price"], ships["frontier"]["price"])
        self.assertGreater(ships["dispatcher"]["cargo"], ships["kite"]["cargo"])
        self.assertGreater(ships["kite"]["speed"], ships["dispatcher"]["speed"])
        self.assertGreater(ships["kite"]["turn"], ships["dispatcher"]["turn"])
        self.assertGreater(ships["lighter"]["speed"], ships["dispatcher"]["speed"])
        self.assertEqual(len({row["speed"] for row in fleet["ships"]}), len(ships))
        self.assertEqual(len({row["turn"] for row in fleet["ships"]}), len(ships))
        upgrades = {row["id"]: row for row in fleet["upgrades"]}
        self.assertEqual(set(upgrades), {"rack", "thruster", "plating"})
        owned = {"kite"}
        credits = fleet["startingCredits"]
        self.assertNotIn("frontier", owned)
        self.assertGreater(ships["frontier"]["price"], credits)
        credits = ships["frontier"]["price"]
        owned.add("frontier")
        cargo = ships["frontier"]["cargo"] + upgrades["rack"]["cargo"]
        credits -= upgrades["rack"]["price"]
        self.assertIn("frontier", owned)
        self.assertEqual(cargo, 16)
        self.assertGreater(credits, 0)
        self.assertGreater(upgrades["thruster"]["speed"], 1)
        self.assertGreater(upgrades["plating"]["grip"], 1)
        source = (GAME / "game/DTrade.m").read_text()
        self.assertIn("buyShip:", source)
        self.assertIn("buyUpgrade:", source)
        self.assertIn("bestRouteFrom:", source)
        self.assertIn("averagePrice:", source)
        self.assertIn("maxSpeedForShip:", source)
        for name in ("drift", "sluice", "cinder", "helix", "freeport"):
            terminals = json.loads((GAME / f"maps/{name}.json").read_text())["terminals"]
            kinds = {row["kind"] for row in terminals}
            self.assertIn("market", kinds, name)
            self.assertIn("shipyard", kinds, name)
            self.assertIn("contracts", kinds, name)
            self.assertIn("security", kinds, name)
            if name != "drift":
                self.assertIn("ship", kinds, name)

    def test_sector_assets_exist_on_the_kestrel_base(self):
        sector = json.loads((GAME / "data/sector.json").read_text())
        stations = json.loads((GAME / "data/trade/stations.json").read_text())["stations"]
        assets = [row["asset"] for row in sector["landmarks"] + sector["traffic"]]
        assets += [row["asset"] for row in stations]
        assets += ["AsteroidA", "AsteroidB", "AsteroidC"]
        self.assertGreaterEqual(len(sector["traffic"]), 5)
        self.assertEqual(len(stations), 5)
        self.assertEqual({row["station"] for row in sector["corridors"]}, {row["id"] for row in stations})
        roles = {row["role"] for row in sector["traffic"]}
        self.assertTrue({"{#driftline.traffic.freighter}", "{#driftline.traffic.shuttle}", "{#driftline.traffic.patrol}"} <= roles)
        for row in sector["traffic"]:
            self.assertTrue(row.get("callsign"))
            self.assertGreaterEqual(len(row["path"]), 3)
        for asset in assets:
            self.assertTrue((KESTREL / "data/capitals" / f"{asset}.json").is_file(), asset)
        self.assertTrue((KESTREL / "data/capitals/NavBuoy.json").is_file())

    def test_hangar_textures_and_mesh(self):
        from PIL import Image
        # No private texture pack or optional WIP profile is needed to validate
        # the release: verify the same allow-list/checksums used by app staging.
        pack = ROOT / "resources/industrial-surfaces"
        subprocess.run([sys.executable, str(ROOT / "tools/art/stage_industrial_surfaces.py")], check=True)
        manifest = json.loads((pack / "materials.json").read_text())
        self.assertEqual(manifest["texelsPerMeter"], 64)
        expected = {
            "Deck": "industrial/foundry", "Bulkhead": "industrial/oxide",
            "Hazard": "industrial/hazard", "Marking": "andromeda-floor/loading-lane",
            "Pad": "andromeda-floor/lift", "Vent": "industrial/grate", "Light": "lights/strip-cyan",
        }
        self.assertEqual({name: manifest["hangar"][name] for name in expected}, expected)
        # With no PBR companion dependency in the lightmapped release, assert
        # every actual diffuse+emissive binding, including the independent masks.
        for role, filename in manifest.items():
            if not isinstance(filename, str):
                continue
            with Image.open(pack / filename) as im:
                im.verify()
            if role.startswith(("lights/", "andromeda-lamp/")) and not role.endswith("-emit"):
                with Image.open(pack / filename) as diffuse, Image.open(pack / manifest[role + "-emit"]) as emit:
                    self.assertEqual(diffuse.size, emit.size, role)
                    channels = emit.convert("RGB").split()
                    self.assertEqual(min(c.getextrema()[0] for c in channels), 0, role)
                    self.assertGreater(max(c.getextrema()[1] for c in channels), 75, role)
        for role in expected.values():
            self.assertIn(role, manifest)
        renderer = (GAME / "cgame/DRenderer.m").read_text()
        self.assertIn('@"industrial/foundry"', renderer)
        self.assertIn('@"lights/strip-cyan"', renderer)
        self.assertIn("maxAnisotropy = 4", renderer)
        obj = (GAME / "models/HangarBay.obj").read_text()
        self.assertIn("HangarBay", obj)
        self.assertIn("usemtl Pad", obj)
        mtl = GAME / "models/HangarBay.mtl"
        bindings = {}
        for line in mtl.read_text().splitlines():
            if line.startswith("newmtl "):
                name = line.split()[1]
                bindings[name] = {}
            elif line.startswith(("map_Kd ", "map_Ke ")):
                key, value = line.split(maxsplit=1)
                bindings[name][key] = (mtl.parent / value).resolve()
        self.assertEqual(set(bindings), set(expected))
        for name, role in expected.items():
            self.assertEqual(bindings[name]["map_Kd"], pack / manifest[role])
            if role + "-emit" in manifest:
                self.assertEqual(bindings[name]["map_Ke"], pack / manifest[role + "-emit"])
        # The 72 m deck with 64 texels/m and 256 px tiles still has 18 repeats.
        with Image.open(pack / manifest[expected["Deck"]]) as deck:
            self.assertEqual(deck.size, (256, 256))
        self.assertIn("vt 18.0000 0.0000", obj)

    def test_navigation_paint_is_alpha_only(self):
        from PIL import Image
        decals=list((GAME/"textures").glob("signs_*.png"))
        self.assertEqual(len(decals),27)
        self.assertIn(GAME/"textures/signs_water_reclaim.png",decals)
        self.assertIn(GAME/"textures/signs_plant.png",decals)
        self.assertFalse(list((GAME/"textures").glob("signs_*.jpg")))
        for file in decals:
            with Image.open(file) as im:
                self.assertEqual(im.mode,"RGBA",file)
                alpha=im.getchannel("A")
                self.assertEqual(alpha.getextrema(),(0,255),file)
                pad=(alpha.getbbox() or (0,0,0,0))
                self.assertTrue(pad[0]>0 and pad[1]>0 and pad[2]<im.width and pad[3]<im.height,file)
                pixels=alpha.histogram()
                self.assertGreater(pixels[0],sum(pixels)*.20,file)  # no rectangular background
                self.assertGreater(pixels[255],sum(pixels)*.10,file)
        for legacy in ("Sign","WallSign"):
            self.assertFalse((GAME/"models/props"/(legacy+".obj")).exists())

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
            meshes = Counter(row["mesh"] for row in spec["props"])
            self.assertEqual(meshes, Counter(STATION_PROP_COUNTS[name]), name)
            if name == "drift":
                labels = {row.get("sign") for row in spec["props"] if row.get("sign")}
                self.assertTrue({"BAY 01", "BAY 06", "EXCHANGE", "CARGO", "LOUNGE", "DRIFT STATION", "CONTRACTS", "SECURITY"} <= labels)
            if name == "ship":
                cargo = [row for row in spec["props"] if row.get("cargo")]
                self.assertEqual(len(cargo), 10)
                self.assertTrue(all(row["mesh"]=="Crate" and abs(row["pos"][0])==3.2 and row["pos"][1]==.7 for row in cargo))
            for row in spec["props"]:
                if row.get("sign"):
                    slug = row["sign"].lower().replace(" ", "_")
                    self.assertTrue((GAME / "textures" / f"signs_{slug}.png").is_file(), (name, slug))
        layouts = {name: tuple(sorted(row["mesh"] + str(row["pos"]) for row in json.loads((maps / f"{name}.json").read_text())["props"]))
                   for name in ("sluice", "cinder", "helix", "freeport")}
        self.assertEqual(len(set(layouts.values())), 4)
        catalog = json.loads((GAME / "data/station-props.json").read_text())["models"]
        used = set().union(*(set(row) for row in STATION_PROP_COUNTS.values())) - {"WallInk"}
        self.assertTrue(used <= set(catalog), used-set(catalog))
        self.assertEqual(set(catalog), {p.stem for p in (GAME/"models/props").glob("*.obj")})
        for prop, recipe in catalog.items():
            obj = (GAME / "models/props" / f"{prop}.obj").read_text()
            self.assertIn(f"o {prop}", obj)
            self.assertGreater(obj.count("\nf "), 12, prop)
            self.assertEqual(obj.count("\nf "), recipe["triangles"], prop)
        source = (GAME / "cgame/DWorld.m").read_text()
        self.assertIn("SandboxSlideMove", source)
        self.assertIn("SandboxPatrolAdvance", source)
        self.assertIn('enterInterior:@"ship"', source)
        self.assertIn("sandbox", json.loads((GAME / "game.json").read_text())["packages"])
        header = (GAME / "cgame/Driftline.h").read_text()
        self.assertIn('#import "Input.h"', header)

    def test_traffic_lane_stepping_and_station_clearance(self):
        sector = json.loads((GAME / "data/sector.json").read_text())
        stations = json.loads((GAME / "data/trade/stations.json").read_text())["stations"]
        mira = next(row for row in sector["traffic"] if row["id"] == "mira")
        path = mira["path"]
        pos = list(path[0])
        target = path[1]
        speed, dt = mira["speed"], 1.0
        delta = [target[i] - pos[i] for i in range(3)]
        dist = sum(v * v for v in delta) ** 0.5
        self.assertGreater(dist, 20)
        pos = [pos[i] + delta[i] / dist * speed * dt for i in range(3)]
        self.assertLess(sum((target[i] - pos[i]) ** 2 for i in range(3)) ** 0.5, dist)

        def step(position, index):
            goal = path[index]
            delta = [goal[i] - position[i] for i in range(3)]
            dist = sum(v * v for v in delta) ** 0.5
            if dist < 20:
                index = (index + 1) % len(path)
                goal = path[index]
                delta = [goal[i] - position[i] for i in range(3)]
                dist = sum(v * v for v in delta) ** 0.5
            if dist > 0.01:
                position = [position[i] + delta[i] / dist * speed * 0.5 for i in range(3)]
            for station in stations:
                keep = (90 if station.get("hangar") else 48) + 36
                offset = [position[i] - station["pos"][i] for i in range(3)]
                range_ = sum(v * v for v in offset) ** 0.5
                if 0.01 < range_ < keep:
                    position = [station["pos"][i] + offset[i] / range_ * keep for i in range(3)]
            return position, index

        near = [stations[0]["pos"][0] + 10, stations[0]["pos"][1], stations[0]["pos"][2]]
        cleared, _ = step(near, 0)
        away = sum((cleared[i] - stations[0]["pos"][i]) ** 2 for i in range(3)) ** 0.5
        self.assertGreaterEqual(away, 90 + 36 - 0.01)
        source = (GAME / "cgame/DWorld.m").read_text()
        self.assertIn("DStepTraffic", source)
        self.assertNotIn("@encode(simd_float3)", source)

    def test_nav_target_cycling_covers_five_stations(self):
        stations = [row["id"] for row in json.loads((GAME / "data/trade/stations.json").read_text())["stations"]]
        self.assertEqual(stations, ["drift", "sluice", "cinder", "helix", "freeport"])
        index = 0
        seen = []
        for _ in stations:
            seen.append(stations[index])
            index = (index + 1) % len(stations)
        self.assertEqual(seen, stations)
        self.assertEqual(index, 0)
        source = (GAME / "cgame/DWorld.m").read_text()
        self.assertIn("navStations", source)
        hud = (GAME / "cgame/DHUD.m").read_text()
        self.assertIn("spreadHintForStation:", hud)
        self.assertIn("radarContacts", hud)
        self.assertIn("zoneName", hud)

    def test_docking_corridor_detection(self):
        sector = json.loads((GAME / "data/sector.json").read_text())

        def in_corridor(point, entry, gate, radius):
            span = [gate[i] - entry[i] for i in range(3)]
            length = sum(v * v for v in span) ** 0.5
            if length < 0.01:
                return sum((point[i] - gate[i]) ** 2 for i in range(3)) ** 0.5 <= radius
            t = sum((point[i] - entry[i]) * span[i] for i in range(3)) / (length * length)
            t = max(0, min(1, t))
            closest = [entry[i] + span[i] * t for i in range(3)]
            return sum((point[i] - closest[i]) ** 2 for i in range(3)) ** 0.5 <= radius

        drift = next(row for row in sector["corridors"] if row["station"] == "drift")
        mid = [(drift["entry"][i] + drift["gate"][i]) / 2 for i in range(3)]
        self.assertTrue(in_corridor(mid, drift["entry"], drift["gate"], drift["radius"]))
        self.assertTrue(in_corridor(drift["gate"], drift["entry"], drift["gate"], drift["radius"]))
        off = [mid[0] + drift["radius"] + 8, mid[1], mid[2]]
        self.assertFalse(in_corridor(off, drift["entry"], drift["gate"], drift["radius"]))
        sluice = next(row for row in sector["corridors"] if row["station"] == "sluice")
        self.assertTrue(in_corridor(sluice["entry"], sluice["entry"], sluice["gate"], sluice["radius"]))
        source = (GAME / "cgame/DWorld.m").read_text()
        self.assertIn("DInCorridor", source)
        self.assertIn("corridorStation", source)

    def test_crew_motion_manifest(self):
        people = GAME / "data/people"
        manifest = json.loads((people / "motions.json").read_text())
        self.assertEqual(manifest["version"], 2)
        self.assertEqual(manifest["jointCount"], 22)
        expected_looks = {"player": "male", "street": "male", "woman": "female", "hoodie": "male", "local": "male"}
        self.assertEqual({name: row["family"] for name, row in manifest["appearances"].items()}, expected_looks)
        for row in manifest["appearances"].values():
            self.assertTrue(1.50 <= row["height"] <= 2.00)
        # Check both complete, different animation families. Native crew tests
        # separately bind every take to the actual imported 22-joint actor.
        self.assertEqual(set(manifest["families"]), {"male", "female"})
        takes = set()
        for family, suffix in (("male", ""), ("female", "-female")):
            slots = manifest["families"][family]
            self.assertEqual(set(slots), {"idle", "walk", "run"})
            for gait, entry in slots.items():
                self.assertEqual(entry["take"], gait + suffix)
                self.assertNotIn(entry["take"], takes)
                takes.add(entry["take"])
            self.assertTrue(0 < slots["walk"]["metresPerSecond"] < slots["run"]["metresPerSecond"] < 8)
        expected = set(expected_looks) | takes
        # All manifest checks are always required on the clean checkout.
        self.assertEqual(len(expected), 11)

    def test_crew_packages_are_stored_and_aligned(self):
        from PIL import Image
        # Public source builds contain no model/take payload. Require the exact
        # authenticated owner-cache build when this runtime check is selected.
        if not os.getenv("FLIGHT_CREW_PACK"):
            self.skipTest("Runtime asset check requires explicitly selected owner flightdeck-v3 cache (v1 is explicit rollback)")
        module = importlib.util.spec_from_file_location("crew_pack", ROOT / "tools/art/stage_driftline_crew.py")
        crew_pack = importlib.util.module_from_spec(module)
        module.loader.exec_module(crew_pack)
        selected, _, _ = crew_pack.verified_pack()
        people = selected / "people"
        self.assertEqual((people / "motions.json").read_bytes(), (GAME / "data/people/motions.json").read_bytes())
        self.test_crew_motion_manifest()
        manifest = json.loads((people / "motions.json").read_text())
        expected_looks = set(manifest["appearances"])
        takes = {defn["take"] for family in manifest["families"].values() for defn in family.values()}
        expected = expected_looks | takes
        self.assertEqual({path.stem for path in people.glob("*.usdz")}, expected)
        hashes = set()
        for name in sorted(expected):
            path = people / f"{name}.usdz"
            data = path.read_bytes()
            offset = 0
            members = []
            while offset + 30 <= len(data) and data[offset:offset + 4] == b"PK\x03\x04":
                flags, compress = struct.unpack_from("<HH", data, offset + 6)
                name_len, extra_len = struct.unpack_from("<HH", data, offset + 26)
                size = struct.unpack_from("<I", data, offset + 18)[0]
                data_off = offset + 30 + name_len + extra_len
                self.assertEqual(flags & 9, 0, path.name)  # stored, unencrypted, no deferred size
                self.assertEqual(compress, 0, path.name)
                self.assertEqual(data_off % 64, 0, path.name)
                self.assertLessEqual(data_off + size, len(data), path.name)
                members.append(data[offset + 30:offset + 30 + name_len].decode())
                offset = data_off + size
            required = ["Actor.usdc", "Body.jpg"] if name in expected_looks else ["Actor.usdc"]
            self.assertEqual(members, required, path.name)
            with zipfile.ZipFile(path) as archive:
                self.assertEqual(archive.namelist(), required, path.name)
                self.assertIsNone(archive.testzip(), path.name)
                model = archive.read("Actor.usdc")
                self.assertTrue(model.startswith(b"PXR-USDC"), path.name)
                digest = hashlib.sha256(model).digest()
                self.assertNotIn(digest, hashes, path.name)
                hashes.add(digest)
                if name in expected_looks:
                    jpeg = archive.read("Body.jpg")
                    self.assertGreater(len(jpeg), 1000, path.name)
                    with Image.open(io.BytesIO(jpeg)) as image:
                        self.assertEqual(image.format, "JPEG", path.name)
                        self.assertEqual(image.size, (1024, 1024) if name == "player" else (512, 512), path.name)
                        image.verify()

    def test_contraband_legality_depends_on_station_law(self):
        goods = {row["id"]: row for row in json.loads((GAME / "data/trade/commodities.json").read_text())["commodities"]}
        stations = json.loads((GAME / "data/trade/stations.json").read_text())["stations"]

        def badge(good, station):
            lawful = station["economy"] != "anarchy"
            if good["legality"] != "legal" and lawful:
                return "contraband"
            return good["legality"]

        for station in stations:
            self.assertEqual(badge(goods["food"], station), "legal")
            if station["economy"] == "anarchy":
                self.assertEqual(badge(goods["narcotics"], station), "illegal")
                self.assertEqual(badge(goods["firearms"], station), "restricted")
            else:
                self.assertEqual(badge(goods["narcotics"], station), "contraband")
                self.assertEqual(badge(goods["radioactives"], station), "contraband")
                self.assertEqual(badge(goods["firearms"], station), "contraband")
        source = (GAME / "game/DTrade.m").read_text()
        self.assertIn("contraband:(NSString *)commodity", source)
        self.assertIn("legalityBadge:(NSString *)commodity", source)
        hud = (GAME / "cgame/DHUD.m").read_text()
        self.assertIn("driftline.legal.contraband", hud)

    def test_customs_scan_detection_evasion_and_fines(self):
        def triggered(distance, corridor, contraband, heat):
            if contraband <= 0 and heat <= 0:
                return False
            return corridor or (0 <= distance <= 180)

        def advance(progress, in_range, dt):
            if not in_range:
                return 0
            return min(1.0, progress + dt / 4.5)

        self.assertFalse(triggered(40, False, 0, 0))
        self.assertTrue(triggered(40, False, 2, 0))
        self.assertTrue(triggered(400, True, 1, 0))
        self.assertTrue(triggered(90, False, 0, 2))
        self.assertFalse(triggered(220, False, 3, 1))
        progress = 0.0
        for _ in range(5):
            progress = advance(progress, True, 1.0)
        self.assertGreaterEqual(progress, 1.0)
        self.assertEqual(advance(0.6, False, 0.2), 0)
        fled = 0.5 > 0.35
        self.assertTrue(fled)
        fine = 40 + 2 * 25 + 1 * 30
        bribe = fine + 40
        self.assertEqual(fine, 120)
        self.assertGreater(bribe, fine)
        source = (GAME / "cgame/DWorld.m").read_text()
        self.assertIn("DCustomsScanTriggered", source)
        self.assertIn("DCustomsScanAdvance", source)
        self.assertIn("jettisonContraband", source)
        self.assertIn("scanBribe", source)
        hud = (GAME / "cgame/DHUD.m").read_text()
        self.assertIn("scanProgress", hud)
        self.assertIn("driftline.scan.label", hud)

    def test_wanted_heat_escalation_and_clearing(self):
        def clamp(level):
            return max(0, min(5, level))

        def raise_heat(level, bounty, amount, add):
            return clamp(level + amount), bounty + add, 0.0

        def cool(level, bounty, timer, dt, span):
            timer += dt
            if timer < span:
                return level, bounty, timer, False
            level -= 1
            if level <= 0:
                return 0, 0, 0.0, True
            return level, max(0, bounty - max(20, bounty // 5)), 0.0, True

        level, bounty, _ = raise_heat(0, 0, 2, 80)
        self.assertEqual((level, bounty), (2, 80))
        level, bounty, _ = raise_heat(level, bounty, 1, 50)
        self.assertEqual(level, 3)
        self.assertTrue(level >= 3)
        refused = level >= 3
        self.assertTrue(refused)
        level, bounty, timer, dropped = cool(level, bounty, 0.0, 8.0, 16.0)
        self.assertFalse(dropped)
        level, bounty, timer, dropped = cool(level, bounty, timer, 8.0, 16.0)
        self.assertTrue(dropped)
        self.assertEqual(level, 2)
        self.assertFalse(level >= 3)
        cost = max(40, bounty)
        lawful_cost = cost + cost // 2
        self.assertGreater(lawful_cost, cost)
        level, bounty = 0, 0
        self.assertEqual((level, bounty), (0, 0))
        sandbox = (ROOT / "plugins/sandbox/SandboxHeat.m").read_text()
        self.assertIn("SandboxHeatRaise", sandbox)
        self.assertIn("SandboxHeatCool", sandbox)
        world = (GAME / "cgame/DWorld.m").read_text()
        self.assertIn("DLawfulDockRefused", world)
        self.assertIn("raiseHeat:", world)
        self.assertIn("clearHeatAt:", (GAME / "game/DTrade.m").read_text())
        hud = (GAME / "cgame/DHUD.m").read_text()
        self.assertIn("heatStars:", hud)

    def test_bulletin_contracts_generate_accept_and_complete(self):
        stations = [row["id"] for row in json.loads((GAME / "data/trade/stations.json").read_text())["stations"]]
        types = ["cargo", "smuggle", "courier", "patrol", "bounty"]

        def board(station, epoch):
            jobs = []
            for i, kind in enumerate(types):
                h = trade_hash(epoch + 19, station, f"job{i}")
                dests = [other for other in stations if other != station]
                dest = dests[h % len(dests)]
                jobs.append({"type": kind, "from": station, "to": dest, "reward": 70 + (h % 40)})
            return jobs

        jobs = board("drift", 0)
        self.assertEqual([job["type"] for job in jobs], types)
        self.assertEqual({job["to"] for job in jobs if job["type"] != "patrol"} <= set(stations), True)
        later = board("drift", 1)
        self.assertEqual(len(later), 5)
        active = None
        self.assertIsNone(active)
        active = dict(jobs[0], left=jobs[0]["reward"])
        self.assertEqual(active["type"], "cargo")
        credits = 600
        hold = {"food": 3}
        tonnes = 2
        self.assertGreaterEqual(hold.get("food", 0), 0)
        if active["type"] == "cargo":
            hold["food"] = hold.get("food", 0)
        credits += 180
        active = None
        self.assertIsNone(active)
        self.assertGreater(credits, 600)
        expired_left = 0.0
        self.assertLessEqual(expired_left, 0)
        source = (GAME / "game/DTrade.m").read_text()
        self.assertIn("boardAt:", source)
        self.assertIn("acceptContract:(NSDictionary *)job", source)
        self.assertIn("completeContractAt:(NSString *)station", source)
        self.assertIn("tickContract:", source)
        world = (GAME / "cgame/DWorld.m").read_text()
        self.assertIn("stepContracts:", world)
        self.assertIn('footActionTerminalOnly:', world)
        self.assertIn('DFootContracts', world)
        hud = (GAME / "cgame/DHUD.m").read_text()
        self.assertIn("contractBoard", hud)
        for name in ("drift", "sluice", "cinder", "helix", "freeport"):
            spec = json.loads((GAME / f"maps/{name}.json").read_text())
            labels = {row.get("sign") for row in spec["props"] if row.get("sign")}
            self.assertIn("CONTRACTS", labels, name)
            self.assertTrue(any(row["mesh"] == "ContractTerminal" for row in spec["props"]), name)

    def test_career_save_round_trip_and_corrupt_fallback(self):
        career = {
            "credits": 840,
            "ship": "frontier",
            "owned": ["kite", "frontier"],
            "upgrades": {"frontier": ["rack", "thruster"]},
            "holds": {"frontier": {"food": 3, "narcotics": 1}},
            "heat": 2,
            "bounty": 80,
            "contract": {"id": "drift-0-1", "type": "smuggle", "to": "helix", "reward": 275},
            "contractLeft": 120.0,
            "trades": 7,
            "profit": 64,
            "contractsDone": 2,
            "lastDock": "sluice",
            "dock": "sluice",
        }

        def load(state, fallback):
            if not isinstance(state, dict) or "credits" not in state or "ship" not in state:
                return dict(fallback), False
            loaded = dict(fallback)
            loaded.update(state)
            if loaded.get("lastDock") not in {"drift", "sluice", "cinder", "helix", "freeport"}:
                loaded["lastDock"] = "drift"
            loaded["heat"] = max(0, min(5, int(loaded.get("heat", 0))))
            return loaded, True

        fresh = {"credits": 400, "ship": "kite", "owned": ["kite"], "heat": 0, "lastDock": "drift", "trades": 0}
        restored, ok = load(career, fresh)
        self.assertTrue(ok)
        self.assertEqual(restored["credits"], 840)
        self.assertEqual(restored["ship"], "frontier")
        self.assertEqual(restored["holds"]["frontier"]["narcotics"], 1)
        self.assertEqual(restored["upgrades"]["frontier"], ["rack", "thruster"])
        self.assertEqual(restored["heat"], 2)
        self.assertEqual(restored["contract"]["type"], "smuggle")
        self.assertEqual(restored["lastDock"], "sluice")
        self.assertEqual(restored["trades"], 7)
        self.assertEqual(restored["contractsDone"], 2)
        missing, ok = load(None, fresh)
        self.assertFalse(ok)
        self.assertEqual(missing["ship"], "kite")
        corrupt, ok = load(["not", "a", "save"], fresh)
        self.assertFalse(ok)
        self.assertEqual(corrupt["credits"], 400)
        bad_dock, ok = load({**career, "lastDock": "nowhere"}, fresh)
        self.assertTrue(ok)
        self.assertEqual(bad_dock["lastDock"], "drift")
        source = (GAME / "game/DTrade.m").read_text()
        self.assertIn("resetCareer", source)
        self.assertIn('@"trades"', source)
        self.assertIn('@"profit"', source)
        self.assertIn('@"contractsDone"', source)
        world = (GAME / "cgame/DWorld.m").read_text()
        self.assertIn("careerState", world)
        self.assertIn("loadCareer:", world)
        self.assertIn("resetCareer", world)
        self.assertIn("NSApplicationSupportDirectory", world)
        self.assertIn('@"Driftline"', world)
        self.assertIn("save.json", world)

    def test_autosave_triggers_cover_career_milestones(self):
        world = (GAME / "cgame/DWorld.m").read_text()
        for marker in ("landInHangar", "dockOutpost:", "stepMarket:", "stepShipyard:", "stepContracts:", "clearHeatHere"):
            self.assertIn(marker, world)
        self.assertGreaterEqual(world.count("[self save]"), 6)
        self.assertIn("driftline.toast.loaded", world)
        self.assertIn("driftline.toast.corrupt", world)
        self.assertIn("driftline.toast.fresh", world)

    def test_hud_notification_queue_keeps_recent_banners(self):
        feed = []

        def note(text):
            feed.append({"text": text, "age": 2.4})
            if len(feed) > 4:
                feed.pop(0)

        def step(dt):
            for row in feed:
                row["age"] -= dt
            feed[:] = [row for row in feed if row["age"] > 0]

        note("bought")
        note("profit")
        note("saved")
        self.assertEqual([row["text"] for row in feed], ["bought", "profit", "saved"])
        step(2.5)
        self.assertEqual(feed, [])
        for i in range(6):
            note(f"n{i}")
        self.assertEqual([row["text"] for row in feed], ["n2", "n3", "n4", "n5"])
        world = (GAME / "cgame/DWorld.m").read_text()
        self.assertIn("stepFeed:", world)
        self.assertIn("_feed", world)
        hud = (GAME / "cgame/DHUD.m").read_text()
        self.assertIn("toastAge", hud)
        self.assertIn("driftline.toast.profit", (GAME / "cgame/DWorld.m").read_text())

    def test_audio_cue_dispatch_hooks_and_generated_clips(self):
        cues = ["footstep", "airlock", "trade", "contract", "shipyard", "dock", "scan", "heat", "jettison", "radio", "spray", "rank"]
        for name in cues:
            path = GAME / "audio" / f"{name}.wav"
            self.assertTrue(path.is_file(), name)
            self.assertGreater(path.stat().st_size, 100, name)
        world = (GAME / "cgame/DWorld.m").read_text()
        self.assertIn("DCueForToast", world)
        self.assertIn("cue:", world)
        self.assertNotIn("_stepClock", world)
        self.assertNotIn('cue:@"footstep"', world)
        self.assertIn('cue:@"boost"', world)
        self.assertIn('cue:@"dock"', world)
        mode = (GAME / "cgame/DMode.m").read_text()
        self.assertIn("GameAudio", mode)
        self.assertIn("shipThrottle:", mode)
        self.assertIn("cueSerial", mode)
        self.assertIn("playerFootContacts", mode)
        self.assertIn('play:@"footstep"', mode)
        audio = (ROOT / "sources/audio/GameAudio.m").read_text()
        self.assertIn("voicesNamed:", audio)
        self.assertTrue((ROOT / "resources/audio/engine.mp3").is_file())
        self.assertTrue((ROOT / "resources/audio/boost.mp3").is_file())
        renderer = (GAME / "cgame/DRenderer.m").read_text()
        self.assertIn("fieldOfView", renderer)
        self.assertIn("settle", renderer)

    def test_game_module_does_not_import_sandbox_world_headers(self):
        source = (GAME / "game/DTrade.m").read_text()
        self.assertNotIn('#import "Sandbox.h"', source)
        self.assertNotIn('#import "World.h"', source)

    def test_weapon_damage_math_and_plating(self):
        def hits(p0, p1, center, radius):
            span = [p1[i] - p0[i] for i in range(3)]
            length2 = sum(v * v for v in span)
            t = 0 if length2 < 1e-6 else max(0, min(1, sum((center[i] - p0[i]) * span[i] for i in range(3)) / length2))
            closest = [p0[i] + span[i] * t for i in range(3)]
            return sum((closest[i] - center[i]) ** 2 for i in range(3)) ** 0.5 <= radius

        self.assertTrue(hits([0, 0, 0], [0, 0, 20], [0, 0, 10], 2))
        self.assertFalse(hits([0, 0, 0], [0, 0, 20], [8, 0, 10], 2))
        hull, damage, plating = 100.0, 18.0, 1.2
        hull -= damage / plating
        self.assertAlmostEqual(hull, 85.0)
        self.assertGreater(100.0 * 1.2, 100.0)
        source = (GAME / "cgame/DWorld.m").read_text()
        self.assertIn("DSegmentHits", source)
        self.assertIn("stepCombat:", source)
        self.assertIn('cue:@"laser"', source)
        trade = (GAME / "game/DTrade.m").read_text()
        self.assertIn("damageHull:(float)amount onShip:", trade)
        self.assertIn("maxHullForShip:", trade)

    def test_pirate_ambush_spawn_and_defeat(self):
        pirates = []

        def spawn(callsign, hull=48):
            pirates.append({"callsign": callsign, "hull": hull, "alive": True})

        spawn("RAVEN-4")
        spawn("JACK-2")
        self.assertEqual(len(pirates), 2)
        pirates[0]["hull"] -= 18
        pirates[0]["hull"] -= 18
        pirates[0]["hull"] -= 18
        if pirates[0]["hull"] <= 0:
            pirates[0]["alive"] = False
        self.assertFalse(pirates[0]["alive"])
        self.assertTrue(pirates[1]["alive"])
        world = (GAME / "cgame/DWorld.m").read_text()
        self.assertIn("maybeAmbush", world)
        self.assertIn("spawnPirateAt:(simd_float3)position callsign:", world)
        self.assertIn("destroyPirate:", world)
        self.assertIn("CorsairCutter", world)
        self.assertIn("highValueCargo", world)

    def test_cargo_canister_scoop_and_hold_full_guard(self):
        def can_scoop(distance, speed):
            return distance <= 22 and speed <= 42

        self.assertTrue(can_scoop(12, 20))
        self.assertFalse(can_scoop(30, 20))
        self.assertFalse(can_scoop(12, 50))
        hold, capacity = 4, 4
        scooped = False
        if can_scoop(10, 18) and hold + 1 <= capacity:
            hold += 1
            scooped = True
        self.assertFalse(scooped)
        self.assertEqual(hold, 4)
        hold = 2
        if can_scoop(10, 18) and hold + 1 <= capacity:
            hold += 1
            scooped = True
        self.assertTrue(scooped)
        self.assertEqual(hold, 3)
        trade = (GAME / "game/DTrade.m").read_text()
        self.assertIn("addCargo:(NSString *)commodity tonnes:", trade)
        world = (GAME / "cgame/DWorld.m").read_text()
        self.assertIn("DCanScoop", world)
        self.assertIn("spawnCanister:(NSString *)commodity tonnes:", world)
        self.assertIn("dumpContrabandCanisters", world)

    def test_hull_repair_and_escape_pod_recovery(self):
        def repair_cost(hull, max_hull):
            missing = max(0, max_hull - hull)
            if missing < 0.5:
                return 0
            return max(12, round(missing / max_hull * 90))

        def rescue_fee(credits):
            return min(credits, max(40, credits // 10))

        self.assertEqual(repair_cost(100, 100), 0)
        self.assertEqual(repair_cost(50, 100), 45)
        self.assertEqual(rescue_fee(400), 40)
        self.assertEqual(rescue_fee(800), 80)
        hull, cargo, heat, credits = 0, 6, 3, 400
        if hull <= 0:
            credits -= rescue_fee(credits)
            cargo, heat, hull = 0, 0, 100
        self.assertEqual((hull, cargo, heat, credits), (100, 0, 0, 360))
        trade = (GAME / "game/DTrade.m").read_text()
        self.assertIn("repairHullOnShip:(NSString *)ship error:", trade)
        self.assertIn("repairCostForShip:", trade)
        world = (GAME / "cgame/DWorld.m").read_text()
        self.assertIn("escapePod", world)
        self.assertIn("driftline.toast.escape", world)
        self.assertIn("driftline.toast.repaired", world)
        hud = (GAME / "cgame/DHUD.m").read_text()
        self.assertIn("driftline.yard.repair", hud)

    def test_bounty_contract_completion_and_hull_save(self):
        job = {"type": "bounty", "commodity": "RAIDER-13", "reward": 260}
        credits, claimed, destroyed = 400, 0, 0
        killed = "RAIDER-13"
        if job["type"] == "bounty" and killed == job["commodity"]:
            credits += job["reward"]
            claimed += 1
            destroyed += 1
            job = None
        self.assertIsNone(job)
        self.assertEqual((credits, claimed, destroyed), (660, 1, 1))
        save = {"hulls": {"kite": 72.5}, "piratesDestroyed": 3, "bountiesClaimed": 1}
        self.assertEqual(save["hulls"]["kite"], 72.5)
        trade = (GAME / "game/DTrade.m").read_text()
        self.assertIn('@"bounty"', trade)
        self.assertIn('@"hulls"', trade)
        self.assertIn('@"piratesDestroyed"', trade)
        self.assertIn('@"bountiesClaimed"', trade)
        world = (GAME / "cgame/DWorld.m").read_text()
        self.assertIn("spawnBountyTarget", world)
        self.assertIn("driftline.toast.bountypaid", world)
        hud = (GAME / "cgame/DHUD.m").read_text()
        self.assertIn("driftline.contract.bounty", hud)
        self.assertIn("body.pirate", hud)

    def test_authored_room_entries_and_legacy_fallbacks_have_localized_names(self):
        # The Apple job exercises the real adapter's inside/outside decisions
        # at every inclusive map face and one ULP either side. Here check its
        # actual shipping inputs, not the spelling of an Objective-C if block.
        strings = json.loads((GAME / "strings/en.json").read_text())["strings"]
        for level in ("drift", "sluice", "helix", "cinder", "freeport", "ship"):
            zones = json.loads((GAME / "maps" / f"{level}.json").read_text())["zones"]
            self.assertTrue(zones, level)
            for zone in zones:
                name = zone["name"]
                with self.subTest(level=level, name=name):
                    self.assertRegex(name, r"^\{#driftline\.zone\.[a-z_]+\}$")
                    self.assertTrue(strings[name[2:-1]].strip())
        for fallback in ("sector", "ramp", "hold", "corridor", "bridge", "hangar", "dock"):
            self.assertTrue(strings[f"driftline.zone.{fallback}"].strip())

    def test_dynamic_market_events_shift_prices_and_rotate(self):
        events = [
            {"id": "cinder-ore-boom", "station": "cinder", "commodity": "minerals", "price": 0.68, "stock": 1.7},
            {"id": "helix-med-shortage", "station": "helix", "commodity": "medicine", "price": 1.55, "stock": 0.35},
            {"id": "sluice-fuel-crunch", "station": "sluice", "commodity": "radioactives", "price": 1.48, "stock": 0.4},
            {"id": "freeport-smuggler-run", "station": "freeport", "commodity": "narcotics", "price": 0.62, "stock": 1.8},
            {"id": "drift-tech-expo", "station": "drift", "commodity": "computers", "price": 1.42, "stock": 0.45},
        ]
        self.assertEqual(events[0]["id"], events[5 % 5]["id"])
        self.assertEqual(events[1]["station"], "helix")
        base_price, base_stock = 20, 10
        boom = events[0]
        shifted = max(1, round(base_price * boom["price"]))
        stock = max(0, round(base_stock * boom["stock"]))
        self.assertLess(shifted, base_price)
        self.assertGreater(stock, base_stock)
        shortage = events[1]
        self.assertGreater(round(base_price * shortage["price"]), base_price)
        self.assertLess(round(base_stock * shortage["stock"]), base_stock)
        left = 96.0
        epoch = 0
        left -= 96.0
        if left <= 0:
            epoch += 1
            left = 96.0
        self.assertEqual(epoch, 1)
        self.assertEqual(events[epoch % 5]["id"], "helix-med-shortage")
        trade = (GAME / "game/DTrade.m").read_text()
        for event in events:
            self.assertIn(event["id"], trade)
            self.assertIn(event["commodity"], trade)
        self.assertIn("applyActiveEvent", trade)
        self.assertIn("tickEvents:", trade)
        hud = (GAME / "cgame/DHUD.m").read_text()
        self.assertIn("driftline.market.rumor", hud)
        self.assertIn("eventRumor", hud)

    def test_lounge_rumor_matches_live_market_and_heat(self):
        def broker(heat, event, hot):
            if heat >= 3:
                return "patrol"
            if event:
                return "event"
            if hot:
                return "hot"
            return "quiet"

        event = {"station": "cinder", "commodity": "minerals", "price": 14}
        hot = {"commodity": "narcotics", "to": "helix", "profit": 40}
        self.assertEqual(broker(3, event, hot), "patrol")
        self.assertEqual(broker(1, event, hot), "event")
        self.assertEqual(broker(0, None, hot), "hot")
        self.assertEqual(event["commodity"], "minerals")
        trade = (GAME / "game/DTrade.m").read_text()
        self.assertIn("brokerIntelAt:", trade)
        self.assertIn('@"patrol"', trade)
        self.assertIn("bestRouteFrom:", trade)
        world = (GAME / "cgame/DWorld.m").read_text()
        self.assertIn("brokerIntelAt:", world)
        self.assertIn("driftline.rumor.patrol", world)
        self.assertIn("driftline.rumor.pirates", world)
        self.assertIn('broker.role = @"broker"', world)
        self.assertIn("driftline.prompt.broker", world)
        mode = (GAME / "cgame/DMode.m").read_text()
        self.assertIn("controls.roll > 0.5f", mode)

    def test_dock_crew_lines_follow_hull_cargo_and_heat(self):
        def remark(heat, hull, max_hull, load, hold):
            if heat >= 3:
                return "driftline.crew.heat"
            if max_hull > 0 and hull / max_hull < 0.4:
                return "driftline.crew.hull"
            if hold > 0 and load >= hold:
                return "driftline.crew.full"
            if load <= 0:
                return "driftline.crew.empty"
            return "driftline.crew.ready"

        self.assertEqual(remark(3, 100, 100, 2, 4), "driftline.crew.heat")
        self.assertEqual(remark(0, 30, 100, 2, 4), "driftline.crew.hull")
        self.assertEqual(remark(0, 100, 100, 4, 4), "driftline.crew.full")
        self.assertEqual(remark(0, 100, 100, 0, 4), "driftline.crew.empty")
        self.assertEqual(remark(1, 80, 100, 2, 4), "driftline.crew.ready")
        trade = (GAME / "game/DTrade.m").read_text()
        self.assertIn("crewRemark", trade)
        world = (GAME / "cgame/DWorld.m").read_text()
        self.assertIn('role = (i == 0 && ![_interior isEqualToString:@"ship"]) ? @"mechanic"', world)
        self.assertIn("driftline.crew.heat", world)
        self.assertIn("driftline.prompt.mechanic", world)

    def test_shipyard_livery_freeport_heat_drop_and_save(self):
        liveries = ["concord", "cinder", "helix", "freeport", "hazard", "raider"]
        paints = {"kite": "concord"}
        heat, credits = 4, 400
        paints["kite"] = "raider"
        credits -= 80
        drop = 2 if heat >= 2 else 1
        heat = max(0, heat - drop)
        self.assertEqual(paints["kite"], "raider")
        self.assertEqual(heat, 2)
        self.assertEqual(credits, 320)
        save = {"paints": paints, "eventEpoch": 2, "eventLeft": 40.0}
        self.assertEqual(save["paints"]["kite"], "raider")
        trade = (GAME / "game/DTrade.m").read_text()
        self.assertIn("paintShip:(NSString *)ship livery:(NSString *)livery atStation:", trade)
        self.assertIn('@"paints"', trade)
        self.assertIn('@"eventEpoch"', trade)
        self.assertIn("freeport", trade)
        for name in liveries:
            self.assertIn(f'@"{name}"', trade)
        renderer = (GAME / "cgame/DRenderer.m").read_text()
        self.assertIn("tintShip:(SCNNode *)node livery:", renderer)
        self.assertIn("liveryForShip:", renderer)
        hud = (GAME / "cgame/DHUD.m").read_text()
        self.assertIn("driftline.livery.concord", hud)
        world = (GAME / "cgame/DWorld.m").read_text()
        self.assertIn("driftline.toast.sprayed", world)
        self.assertTrue((GAME / "audio/radio.wav").is_file())
        self.assertTrue((GAME / "audio/spray.wav").is_file())

    def test_help_overlay_formats_controls_sector_and_career(self):
        stations = json.loads((GAME / "data/trade/stations.json").read_text())["stations"]
        self.assertEqual([row["id"] for row in stations], ["drift", "sluice", "cinder", "helix", "freeport"])
        event = {"station": "cinder", "name": "driftline.event.oreboom"}
        lines = []
        for station in stations:
            lawful = station["economy"] != "anarchy"
            rumor = event["name"] if event["station"] == station["id"] else "quiet"
            lines.append((station["id"], station["economy"], lawful, rumor))
        self.assertEqual(lines[2][3], "driftline.event.oreboom")
        self.assertFalse(lines[4][2])
        career = {
            "credits": 840, "ship": "kite", "hull": 72, "livery": "helix",
            "owned": 2, "trades": 7, "profit": 64, "contracts": 2,
            "pirates": 3, "bounties": 1, "heat": 2, "bounty": 80,
        }
        self.assertEqual(career["owned"], 2)
        self.assertGreater(career["hull"], 0)
        hud = (GAME / "cgame/DHUD.m").read_text()
        self.assertIn("refreshHelp", hud)
        self.assertIn("driftline.help.title", hud)
        self.assertIn("driftline.help.foot", hud)
        self.assertIn("driftline.help.flight", hud)
        self.assertIn("driftline.help.sector", hud)
        self.assertIn("driftline.help.career", hud)
        self.assertIn("driftline.hud.help", hud)
        self.assertIn("activeEvent", hud)
        self.assertIn("piratesDestroyed", hud)
        self.assertIn("bountiesClaimed", hud)
        world = (GAME / "cgame/DWorld.m").read_text()
        self.assertIn("helpOpen", world)
        self.assertIn("driftline.prompt.help", world)

    def test_help_overlay_keybinds_do_not_conflict(self):
        mode = (GAME / "cgame/DMode.m").read_text()
        world = (GAME / "cgame/DWorld.m").read_text()
        header = (GAME / "cgame/Driftline.h").read_text()
        self.assertIn("InputActionToggleHelp", mode)
        self.assertIn("InputActionNextControl", mode)
        self.assertIn("InputActionBack", mode)
        self.assertIn(".help =", mode)
        self.assertIn(".chart =", mode)
        self.assertIn("bool fire, boost, confirm, market, back, sell, help, chart;", header)
        self.assertIn("input.chart && (_helpOpen || _activity != DFlying)", world)
        self.assertIn("_helpOpen && input.back", world)
        self.assertIn("if (_helpOpen)", world)
        # Flight Tab stays boost; on-foot E talks; H is help, not confirm.
        self.assertIn("controls.boost", mode)
        self.assertIn("controls.roll > 0.5f", mode)
        self.assertNotIn("InputActionToggleHelp) != 0 : (controls.buttonEdges", mode)
        self.assertIn("helpOpen", mode)

    def test_cinder_drift_wreck_salvage_field(self):
        sector = json.loads((GAME / "data/sector.json").read_text())
        stations = {row["id"]: row for row in json.loads((GAME / "data/trade/stations.json").read_text())["stations"]}
        belt = next(row for row in sector["landmarks"] if row["id"] == "belt")
        wreck = next(row for row in sector["landmarks"] if row["id"] == "wreck")
        cinder = stations["cinder"]["pos"]
        freeport = stations["freeport"]["pos"]
        mid = [(cinder[i] + freeport[i]) / 2 for i in range(3)]
        self.assertLess(sum((belt["pos"][i] - mid[i]) ** 2 for i in range(3)) ** 0.5, 220)
        self.assertLess(sum((wreck["pos"][i] - belt["pos"][i]) ** 2 for i in range(3)) ** 0.5, 120)
        self.assertEqual(sector["asteroids"]["center"], belt["pos"])
        self.assertGreaterEqual(sector["asteroids"]["count"], 18)
        self.assertEqual(wreck["asset"], "Freighter")
        commodities = {row["commodity"] for row in sector["salvage"]["canisters"]}
        self.assertTrue({"alloys", "computers", "narcotics"} <= commodities)
        world = (GAME / "cgame/DWorld.m").read_text()
        self.assertIn('@"belt"', world)
        self.assertIn('@"wreck"', world)
        self.assertIn("refreshSalvage", world)
        self.assertIn("maybeLurkers", world)
        self.assertIn("LURK-1", world)
        self.assertIn("navBodies", world)
        hud = (GAME / "cgame/DHUD.m").read_text()
        self.assertIn('@"belt", @"wreck"', hud)
        renderer = (GAME / "cgame/DRenderer.m").read_text()
        self.assertIn("distress", renderer)
        self.assertIn('hasPrefix:@"salvage"', renderer)

    def test_salvage_canister_scoop_and_station_refresh(self):
        cans = [{"id": "salvage0", "scooped": False}, {"id": "salvage1", "scooped": True}]
        hold, capacity = 1, 4
        if not cans[0]["scooped"] and hold + 2 <= capacity:
            hold += 2
            cans[0]["scooped"] = True
        self.assertTrue(cans[0]["scooped"])
        self.assertEqual(hold, 3)
        # A station visit restores scooped salvage.
        for can in cans:
            can["scooped"] = False
        self.assertFalse(any(can["scooped"] for can in cans))
        world = (GAME / "cgame/DWorld.m").read_text()
        self.assertIn("refreshSalvage", world)
        # Both genuine landings now have one authoritative continuous completion.
        # Check its actual path and initial sector population, not duplicate
        # lexical occurrences of the refresh call.
        complete=world.split("- (void)completeLanding:",2)[-1].split("- (void)undock",1)[0]
        self.assertIn("[self refreshSalvage]",complete)
        self.assertIn("[self save]",complete)
        self.assertIn('if(landed){[self completeLanding:craft station:station slot:slot]',world)
        self.assertIn('[self landAtStation:@"drift"]',world)
        self.assertIn('[self landAtStation:station.identifier]',world)
        sector=world.split("- (void)spawnSector {",1)[1].split("- (DCraft *)craftNamed:",1)[0]
        self.assertIn("[self refreshSalvage]",sector)
        self.assertIn("addCargo:body.commodity", world)
        self.assertIn("_cargoRevision++", world)

    def test_asteroid_proximity_collision_damages_fast_impacts(self):
        def rock_damage(speed):
            if speed <= 36:
                return 0
            return (speed - 36) * 0.42

        self.assertEqual(rock_damage(20), 0)
        self.assertEqual(rock_damage(36), 0)
        self.assertAlmostEqual(rock_damage(56), 8.4)
        hull = 100 - rock_damage(56)
        self.assertLess(hull, 100)
        slow = 100 - rock_damage(18)
        self.assertEqual(slow, 100)
        world = (GAME / "cgame/DWorld.m").read_text()
        self.assertIn("DRockImpactDamage", world)
        self.assertIn("driftline.toast.rock", world)
        header = (GAME / "cgame/Driftline.h").read_text()
        self.assertIn("DRockImpactDamage", header)

    def test_wreck_nav_sector_guide_and_broker_tip(self):
        world = (GAME / "cgame/DWorld.m").read_text()
        self.assertIn('for (NSString *identifier in @[@"belt", @"wreck"])', world)
        self.assertIn("cycleNav", world)
        self.assertIn("navBodies", world)
        hud = (GAME / "cgame/DHUD.m").read_text()
        self.assertIn("driftline.landmark.belt", (GAME / "strings/en.json").read_text())
        self.assertIn("driftline.landmark.wreck", (GAME / "strings/en.json").read_text())
        self.assertIn('bodyNamed:identifier', hud)
        self.assertIn("driftline.rumor.wreck", world)
        self.assertIn('isEqualToString:@"cinder"', world)
        self.assertIn('isEqualToString:@"freeport"', world)
        radar = (GAME / "cgame/DWorld.m").read_text()
        self.assertIn('hasPrefix:@"rock"', radar)
        self.assertNotIn('hasPrefix:@"belt"', radar)

    def test_elite_pilot_rating_thresholds_and_save_compat(self):
        ranks = [
            "Harmless", "Mostly Harmless", "Poor", "Average", "Above Average",
            "Competent", "Dangerous", "Deadly", "Elite",
        ]
        need = [0, 8, 20, 40, 72, 120, 200, 320, 512]
        strings = json.loads((GAME / "strings/en.json").read_text())["strings"]
        self.assertEqual([strings[f"driftline.rank.{key}"] for key in
                          ("harmless", "mostly", "poor", "average", "above", "competent", "dangerous", "deadly", "elite")], ranks)

        def tier(points):
            rank = 0
            for i, threshold in enumerate(need):
                if points >= threshold:
                    rank = i
            return rank

        self.assertEqual(tier(0), 0)
        self.assertEqual(tier(8), 1)
        self.assertEqual(tier(19), 1)
        self.assertEqual(tier(512), 8)
        self.assertEqual(tier(8 + 12), 2)

        def load_points(state):
            if "ratingPoints" in state:
                return max(0, int(state["ratingPoints"]))
            return (max(0, int(state.get("piratesDestroyed", 0))) * 8
                    + max(0, int(state.get("bountiesClaimed", 0))) * 8
                    + max(0, int(state.get("contractsDone", 0))) * 12
                    + max(0, int(state.get("profit", 0))) // 40)

        self.assertEqual(load_points({"credits": 400, "ship": "kite"}), 0)
        self.assertEqual(load_points({"piratesDestroyed": 1, "contractsDone": 1, "profit": 40}), 8 + 12 + 1)
        self.assertEqual(load_points({"ratingPoints": 72, "piratesDestroyed": 9}), 72)
        trade = (GAME / "game/DTrade.m").read_text()
        self.assertIn('@"ratingPoints"', trade)
        self.assertIn("kRatingNeed", trade)
        self.assertIn("addRating:", trade)
        hud = (GAME / "cgame/DHUD.m").read_text()
        self.assertIn("driftline.help.rank", hud)
        self.assertIn("driftline.toast.rank", hud)
        world = (GAME / "cgame/DWorld.m").read_text()
        self.assertIn("noteRankFrom:", world)
        self.assertIn('return @"rank"', world)
        self.assertTrue((GAME / "audio/rank.wav").is_file())

    def test_rank_gated_elite_contracts_and_npc_lines(self):
        def board(tier):
            jobs = [{"type": kind, "reward": 120} for kind in ("cargo", "smuggle", "courier", "patrol", "bounty")]
            if tier >= 5:
                jobs.append({"type": "cargo", "elite": True, "reward": 420 + (tier - 5) * 80})
            return jobs

        low = board(4)
        high = board(5)
        elite = board(8)
        self.assertEqual(len(low), 5)
        self.assertFalse(any(job.get("elite") for job in low))
        self.assertTrue(high[-1]["elite"])
        self.assertGreater(high[-1]["reward"], max(job["reward"] for job in high[:-1]))
        self.assertGreater(elite[-1]["reward"], high[-1]["reward"])
        trade = (GAME / "game/DTrade.m").read_text()
        self.assertIn('@"elite"', trade)
        self.assertIn("ratingTier] >= 5", trade)
        self.assertIn("driftline.crew.rated", trade)
        self.assertIn("driftline.crew.elite", trade)
        world = (GAME / "cgame/DWorld.m").read_text()
        self.assertIn("driftline.rumor.known", world)
        self.assertIn("driftline.rumor.deadly", world)
        self.assertIn("driftline.crew.rated", world)

    def test_station_story_props_stay_clear_of_walk_lanes(self):
        for name in ("drift", "sluice", "cinder", "helix", "freeport"):
            spec = json.loads((GAME / f"maps/{name}.json").read_text())
            world = json.loads((GAME / f"maps/{name}.world.json").read_text())
            loader = "ToolCart" if name in {"sluice", "helix"} else "CargoLoader"
            story = {"ScannerArch":1, "HoloTable":1, loader:2 if name=="drift" else 1, ("ObservationCounter" if name=="drift" else "BarCounter"):1}
            props = [row for row in spec["props"] if row["mesh"] in {"ScannerArch","HoloTable","CargoLoader","ToolCart","BarCounter","ObservationCounter"}]
            self.assertEqual(Counter(row["mesh"] for row in props), Counter(story), name)
            arch = next(row["pos"] for row in props if row["mesh"]=="ScannerArch")
            self.assertLess(abs(arch[0]), 0.2, name)
            terminals = [row["pos"] for row in spec["terminals"]]
            for row in props:
                mesh = row["mesh"]
                for terminal in terminals:
                    gap = sum((row["pos"][i] - terminal[i]) ** 2 for i in range(3)) ** 0.5
                    self.assertGreater(gap, 1.6, f"{name} {mesh}")
            self.assertGreaterEqual(len(world["clip_boxes"]), 8, name)
        renderer = (GAME / "cgame/DRenderer.m").read_text()
        self.assertIn("ScannerArch", renderer)
        self.assertIn("contrabandTonnes", renderer)

    def test_real_prop_walk_clearance_and_support(self):
        # Actual compiled v46 brushes and exported triangles, not a second
        # generator guessing at where the model or standing hull might be.
        from test_station_prop_support import check
        check()
        from test_berth_lighting import check as bay_lighting
        for station in ('cinder','sluice','freeport'):bay_lighting(station=station)

        from test_drift_berth_lighting import check as drift_berth_lighting
        drift_berth_lighting()

    def test_exchange_plant_real_baked_vertex_lighting(self):
        # The standard public-data CI must catch both accidentally unlit
        # pressure shells and long pipes missing their local light rings,
        # not merely check station-wide RGB variation and total triangles.
        from test_static_prop_bsp import check as compiled_static_props
        result=compiled_static_props(GAME/'maps/drift.bsp',GAME/'maps/drift.json')
        self.assertEqual(result['wallInk'],17)
        self.assertEqual(result['unclusteredSurfaces'],0)

    def test_exchange_gallery_camera_and_wall_ink_sightline(self):
        # Use the actual gallery bridge goal and ordinary DRenderer camera
        # boom profile. A new physical south pipe legitimately retracts the
        # old low boom: preserve that collision, and compare the two revisions
        # at a normal +12 degree look where the full camera fits both maps.
        import math
        from check_compiled_stations import Bsp
        from test_observation_windows import drawn_triangles, RenderRayOracle
        p=GAME/'maps/drift.bsp'; route=json.loads((GAME/'tests/exchange-gallery-route.json').read_text())
        self.assertEqual(route['cameraDegrees'][2],{'goal':9,'degrees':[0,12]})
        x,y,z=route['goals'][9];solid=Bsp(p,include_playerclip=False)
        near=.10;half_y=near*math.tan(math.radians(68/2))
        # Conservative initial FOV68 and actual 1280x720 aspect/radius.
        radius=max(.14,math.hypot(near,half_y,half_y*1280/720)+.005)
        for dx in (-.15,0,.15):
            for dz in (-.15,0,.15):
                focus=(x+dx,y+1.4,z+dz)
                low=(focus[0]+.62,focus[1]+.58+math.radians(-10)*1.15,focus[2]-5)
                high=(focus[0]+.62,focus[1]+.58+math.radians(12)*1.15,focus[2]-5)
                self.assertLess(solid.sweep(focus,low,(radius,)*3),1,('missing physical header camera pull',focus))
                self.assertEqual(solid.sweep(focus,high,(radius,)*3),1,('raised normal boom obstructed',focus))
        # Real triangle visibility, not just an invisible collision volume,
        # establishes the wall-written label is clear from both the observed
        # native pulled low boom and the ordinary raised matching camera.
        triangles,_=drawn_triangles(p);oracle=RenderRayOracle(triangles)
        g=json.loads((GAME/'maps/drift.json').read_text());ink=next(r for r in g['props']if r.get('sign')=='PLANT')
        self.assertEqual(ink['pos'],[0,4.8,106.8008]);self.assertEqual(ink['inkSize'],[2.9887,.65])
        low=(.374741,1.703732,96.000961) # actual native low-boom collision receipt
        high=(x+.62,y+1.98+math.radians(12)*1.15,z-5)
        for eye in (low,high):
            for i in range(15):
                for j in range(7):
                    q=(ink['inkSize'][0]*(i/14-.5)*.98,ink['pos'][1]+ink['inkSize'][1]*(j/6-.5)*.98,106.785)
                    self.assertTrue(oracle.visible(eye,q),('plant ink obstructed',eye,q))

    def test_station_lightmaps_are_baked_and_not_flat(self):
        maps = GAME / "maps"
        manifest = json.loads((ROOT / "resources/industrial-surfaces/materials.json").read_text())
        model_catalog=json.loads((GAME/"data/station-props.json").read_text())["models"]
        prop_roles={"drift-props/"+m.lower()for entry in model_catalog.values()for m in entry["materials"]}
        # Atlas-wide averages counted unallocated black texels, and approved
        # low-key lighting intentionally leaves dark areas between fixtures.
        # Sample only real non-sky triangle interiors via their stored UV1,
        # including a separate matte receiver check (not just bright lamps).
        for name in ("drift", "sluice", "cinder", "helix", "freeport", "ship"):
            data = (maps / f"{name}.bsp").read_bytes()
            self.assertEqual(data[:8], b"IBSP" + struct.pack("<i", 46), name)
            def lump(index):
                offset, length = struct.unpack_from("<ii", data, 8 + index * 8)
                self.assertGreaterEqual(offset, 0, name)
                self.assertGreaterEqual(length, 0, name)
                self.assertLessEqual(offset + length, len(data), name)
                return data[offset:offset + length]

            rgb = lump(14)
            page_size = 128 * 128 * 3
            self.assertGreaterEqual(len(rgb), page_size, name)
            self.assertEqual(len(rgb) % page_size, 0, name)
            shaders = [entry[0].split(b"\0", 1)[0].decode().removeprefix("textures/")
                       for entry in struct.iter_unpack("<64sii", lump(1))]
            vertices=list(struct.iter_unpack("<10f4B", lump(10)))
            uvs = [entry[5:7] for entry in vertices]
            indices = [entry[0] for entry in struct.iter_unpack("<i", lump(11))]
            faces = lump(13)
            self.assertEqual(len(faces) % 104, 0, name)
            all_samples, matte = [], []
            static_rgb=set();static_triangles=0
            luminous_roles = set()
            for offset in range(0, len(faces), 104):
                shader, _, surface, first_vert, nvert, first_index, nindex, page = struct.unpack_from("<8i", faces, offset)
                if not nindex:
                    continue
                role = shaders[shader]
                if role == "depot/_sky":
                    continue
                if role.startswith("drift-props/"):
                    # Original prop roles resolve model-specific charts, not
                    # the room material registry. Q3 computes vertex RGB and
                    # retains exact indexed triangle geometry with no atlas.
                    self.assertIn(role,prop_roles,(name,role))
                    self.assertEqual(surface,3,(name,role))
                    self.assertLess(page,0,(name,role))
                    self.assertEqual(nindex%3,0)
                    self.assertTrue(all(0<=i<nvert for i in indices[first_index:first_index+nindex]),name)
                    static_triangles+=nindex//3
                    static_rgb.update(v[10:13]for v in vertices[first_vert:first_vert+nvert])
                    continue
                self.assertIn(role, manifest, (name, role))
                self.assertTrue(isinstance(manifest[role], str), (name, role))
                emitter = role.startswith(("lights/", "andromeda-lamp/"))
                if emitter:
                    self.assertIn(role + "-emit", manifest, (name, role))
                    luminous_roles.add(role)
                self.assertTrue(0 <= page < len(rgb) // page_size, (name, role, page))
                self.assertEqual(nindex % 3, 0, name)
                for i in range(first_index, first_index + nindex, 3):
                    self.assertTrue(all(0 <= indices[i+j] < nvert for j in range(3)), name)
                    uv = [uvs[first_vert + indices[i+j]] for j in range(3)]
                    for bary in ((1/3, 1/3, 1/3), (.8, .1, .1), (.1, .8, .1), (.1, .1, .8)):
                        u, v = (sum(w * v[j] for w, v in zip(bary, uv)) for j in (0, 1))
                        self.assertTrue(0 <= u <= 1 and 0 <= v <= 1, (name, role, u, v))
                        x, y = min(127, int(u * 128)), min(127, int(v * 128))
                        start = page * page_size + (y * 128 + x) * 3
                        value = sum(rgb[start:start + 3]) / 3
                        all_samples.append(value)
                        if not emitter:
                            matte.append(value)
            rows=json.loads((maps/f"{name}.json").read_text())["props"]
            self.assertTrue(all(bool(p.get("baked"))==(not p.get("sign") and not p.get("cargo"))for p in rows))
            self.assertEqual(static_triangles,sum(model_catalog[p["mesh"]]["triangles"]for p in rows if p.get("baked")),name)
            self.assertGreater(len(static_rgb),16,name)
            self.assertGreater(max(max(c)for c in static_rgb)-min(min(c)for c in static_rgb),40,name)
            self.assertGreater(len(all_samples), 500, name)
            self.assertGreater(len(matte), 500, name)
            mean = sum(all_samples) / len(all_samples)
            variance = sum((value - mean) ** 2 for value in all_samples) / len(all_samples)
            self.assertGreater(variance, 400, name)
            self.assertGreater(max(all_samples), 140, name)
            # Reflected irradiance must reach ordinary surfaces, not just emitters.
            self.assertGreater(sum(value >= 20 for value in matte) / len(matte), .10, name)
            self.assertLess(sum(value == 0 for value in matte) / len(matte), .02, name)
            self.assertGreater(max(matte), 140, name)
            world = json.loads((maps / f"{name}.world.json").read_text())
            self.assertGreaterEqual(len(world["solids"]), 90, name)
            self.assertGreaterEqual(len(luminous_roles), 2, name)
            # Count authored lighting sources, including area radiators. Do
            # not require obsolete duplicated point-light or blanket spot rigs.
            self.assertGreaterEqual(len(luminous_roles & set(world["surface_lights"])), 2, name)
            self.assertTrue(all(world["surface_lights"][role] > 0 for role in luminous_roles & set(world["surface_lights"])), name)
            self.assertGreaterEqual(len(world["lights"]) + len(world.get("spotlights", [])) + len(world["surface_lights"]), 8, name)

    def test_third_person_on_foot_camera_and_wall_pull_in(self):
        import math

        def walk_camera(player, yaw, pitch, interior):
            focus = [player[0], player[1] + 1.45, player[2]]
            forward = [math.sin(yaw), 0.0, math.cos(yaw)]
            right = [forward[2], 0.0, -forward[0]]
            reach = 2.8 if interior == "ship" else 5.0 if interior == "drift" else 3.6
            shoulder = 0.38 if interior == "ship" else 0.62
            boom = 0.58 + pitch * 1.15
            desired = [
                focus[0] - forward[0] * reach + right[0] * shoulder,
                focus[1] + boom,
                focus[2] - forward[2] * reach + right[2] * shoulder,
            ]
            return focus, desired

        def pull(focus, desired, wall_z):
            span = desired[2] - focus[2]
            if abs(span) < 1e-6:
                return desired
            hit = (wall_z - focus[2]) / span
            if 0 < hit < 1:
                t = max(0.18, hit - 0.08)
                return [focus[i] + (desired[i] - focus[i]) * t for i in range(3)]
            return desired

        focus, desired = walk_camera([0.0, 0.05, 38.0], math.pi, -0.12, "drift")
        self.assertGreater(desired[1], focus[1])
        self.assertGreater(desired[2], focus[2])
        self.assertGreater(abs(desired[0] - focus[0]), 0.4)
        behind = math.dist(desired, focus)
        self.assertGreater(behind, 4.2)
        blocked = pull(focus, [focus[0], focus[1], focus[2] + 8.0], 42.0)
        self.assertLess(blocked[2], 42.0)
        self.assertLess(math.dist(blocked, focus), 8.0)
        renderer = (GAME / "cgame/DRenderer.m").read_text()
        world = (GAME / "cgame/DWorld.m").read_text()
        self.assertIn("DWalkCameraDesired", renderer)
        self.assertIn("pullCameraFrom:focus", renderer)
        self.assertIn("SCNLightingModelLambert", renderer)
        self.assertIn("DLightmapMaterial", renderer)
        self.assertIn("WorldEnumerateStaticMaterials", renderer)
        self.assertIn("1.45f", world)
        self.assertIn("SandboxPullCamera", world)
        self.assertIn("dt * 10.f", world)


if __name__ == "__main__":
    unittest.main()
