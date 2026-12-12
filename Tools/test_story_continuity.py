#!/usr/bin/env python3
"""Exercise chronology failures that ordinary file/reference validation cannot catch."""
import copy
import importlib.util
import json
from pathlib import Path
import unittest

spec = importlib.util.spec_from_file_location("validate_story", Path(__file__).with_name("validate_story.py"))
validator = importlib.util.module_from_spec(spec)
spec.loader.exec_module(validator)
GAME = validator.ROOT / "Games/KestrelFrontier"


class ContinuityChecks(unittest.TestCase):
    def setUp(self):
        self.entries = json.loads((GAME / "Campaign/campaign.json").read_text())["missions"]
        self.rules = json.loads((GAME / "Story/continuity.json").read_text())
        self.cast = json.loads((GAME / "Story/characters.json").read_text())["characters"]

    def validate(self):
        validator.validate_continuity(self.entries, self.rules, self.cast)

    def test_shipped_campaign(self):
        self.validate()

    def test_fleet_hulls_appear_in_campaign(self):
        levels = [json.loads((GAME / "Levels" / f"{entry['level']}.json").read_text()) for entry in self.entries]
        fighters = set()
        capitals = set()
        for level in levels:
            spawned = {action["spawn"] for event in level.get("events", [])
                       for action in event["do"] if isinstance(action.get("spawn"), str)}
            fighters.update(wave["ship"] for wave in level.get("waves", [])
                            if wave.get("arrival") or not wave.get("hold") or wave["id"] in spawned)
            capitals.update(entity["asset"] for entity in level.get("entities", []))
        hulls = {json.loads((GAME / "Data/Ships" / f"{ship}.json").read_text())["mesh"]
                 for ship in fighters}
        expected = {"Bob", "Dispatcher", "Executioner", "Insurgent", "Lighter", "Omen", "Pancake",
                    "Spitfire", "Hangar/Frontier", "Hangar/Kite", "Hangar/Osprey"}
        self.assertTrue(expected <= hulls, f"Missing campaign hulls: {expected - hulls}")
        self.assertIn("ImperialFreighter", capitals)

    def test_rescue_witness_cannot_speak_before_pickup(self):
        line = copy.deepcopy(self.entries[6]["debrief"]["dialogue"][0])
        self.entries[0]["briefing"]["dialogue"]["lines"].append(line)
        with self.assertRaisesRegex(AssertionError, "Juno appears outside"):
            self.validate()

    def test_dead_wingman_cannot_return_as_a_listener(self):
        self.entries[19]["debrief"]["dialogue"][-1]["listener"] = "Lancer2"
        with self.assertRaisesRegex(AssertionError, "Lancer2 appears outside"):
            self.validate()

    def test_rescued_character_must_return(self):
        for phase in (self.entries[10]["briefing"]["dialogue"]["lines"], self.entries[10]["debrief"]["dialogue"]):
            phase[:] = [line for line in phase if line["portrait"] != "Juno" and line.get("listener") != "Juno"]
        with self.assertRaisesRegex(AssertionError, "missing Juno"):
            self.validate()

    def test_remote_prisoner_can_speak_during_rescue(self):
        self.rules["characters"] = {"Kesh": self.rules["characters"]["Kesh"]}
        self.validate()

    def test_unknown_scene_is_rejected(self):
        self.rules["characters"]["Juno"]["availableFrom"]["level"] = "missing"
        with self.assertRaisesRegex(AssertionError, "unknown level"):
            self.validate()


if __name__ == "__main__":
    unittest.main()
