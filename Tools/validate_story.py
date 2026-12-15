#!/usr/bin/env python3
"""Validate every game's levels, campaign references and the art shipped with its story.

A game is a folder in Games/. Its Levels/<name>.json are what the game module
builds; Campaign/campaign.json lists missions by level and carries their
briefings and debriefs; Story/ holds the cast and rooms; Briefing/ the art.
"""
import json
import re
import struct
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]
# Wave orders: verb -> what follows the colon (nothing, a unit, or navs).
ORDERS = {'attack': None, 'attack-fighters': None, 'attack-capitals': None, 'evade': None, 'ignore': None,
          'strike': 'unit', 'escort': 'unit', 'disable': 'unit', 'board': 'unit', 'patrol': 'navs', 'transit': 'navs'}
CHAIN = CAST = PLAYER = PORTRAITS = ROOMS = None   # per game, set by load_game


def game_chain(game):
    """The game's folder, then its base's (game.json "base"), as the engine searches them."""
    chain = [game]
    while (chain[-1] / "game.json").is_file():
        base = json.loads((chain[-1] / "game.json").read_text()).get("base")
        if not base or ROOT / "Games" / base in chain:
            break
        chain.append(ROOT / "Games" / base)
    return chain


def art(relative):
    """Briefing art on the search path."""
    for folder in CHAIN:
        if (folder / "Briefing" / relative).is_file():
            return folder / "Briefing" / relative
    raise AssertionError(f"No art Briefing/{relative} in {[folder.name for folder in CHAIN]}")


def load_game(game, illustrated):
    global CHAIN, CAST, PLAYER, PORTRAITS, ROOMS
    CHAIN = game_chain(game)
    CAST = json.loads((game / "Story/characters.json").read_text()) if illustrated else {"characters": {}}
    PLAYER = CAST.get("player")
    PORTRAITS = {character["portrait"] for character in CAST["characters"].values()}
    ROOMS = json.loads((game / "Story/rooms.json").read_text())["rooms"] if illustrated else {}
# The page kinds the engine registers (Sources/Story/Story.m).
PAGE_KINDS = {"dialogue", "situation", "tactical", "objectives", "intel"}


def room_size(path):
    # The isolated checks run without third-party image libraries. Read the
    # frame header before the compressed JPEG scan, skipping metadata.
    with path.open("rb") as image:
        assert image.read(2) == b"\xff\xd8", path
        while image.read(1) == b"\xff":
            marker = image.read(1)
            length = int.from_bytes(image.read(2), "big")
            assert length >= 2, path
            if marker in (b"\xc0", b"\xc1", b"\xc2"):
                depth, height, width = struct.unpack(">BHH", image.read(5))
                assert depth == 8 and 256 <= min(width, height) and max(width, height) <= 512, path
                return width, height
            image.seek(length - 2, 1)
    raise AssertionError(f"Missing JPEG frame in {path}")


def check_art(path, transparent=False):
    with path.open("rb") as image:
        header = image.read(26)
    assert header[:8] == b"\x89PNG\r\n\x1a\n" and header[12:16] == b"IHDR", path
    width, height = struct.unpack(">II", header[16:24])
    assert width >= 256 and height >= 256, f"Undersized art: {path}"
    if transparent:
        assert header[25] in (4, 6), f"No alpha channel: {path}"
    return width, height


def check_expression(portrait, expression):
    assert isinstance(expression, str) and re.fullmatch(r"[a-z]+(?:-[a-z]+)*", expression), expression
    variant = art(f"Expressions/{portrait}-{expression}.png")
    assert check_art(variant, transparent=True) == check_art(art(f"{portrait}.png")), (
        f"Expression canvas differs from base portrait: {variant}"
    )


def check_place(index, place, map_ids):
    """A map place is a contact id or an [x, z] point in metres."""
    if isinstance(place, str):
        assert place in map_ids, (index, place)
    else:
        assert isinstance(place, list) and len(place) == 2, (index, place)
        assert all(isinstance(v, (int, float)) and not isinstance(v, bool) for v in place), (index, place)


def check_camera_and_labels(index, step, map_ids):
    """Optional "camera": {center, span}, "labels": [{text, at}] and "seconds" on a tactical step."""
    if "seconds" in step:
        seconds = step["seconds"]
        assert isinstance(seconds, (int, float)) and not isinstance(seconds, bool) and 0 <= seconds <= 60, (index, step)
    camera = step.get("camera")
    if camera is not None:
        assert isinstance(camera, dict) and camera and set(camera) <= {"center", "span"}, (index, camera)
        if "center" in camera:
            check_place(index, camera["center"], map_ids)
        if "span" in camera:
            span = camera["span"]
            assert isinstance(span, (int, float)) and not isinstance(span, bool) and span >= 200, (index, camera)
        assert "schematic" not in step, (index, "a schematic has no map camera")
    for label in step.get("labels", []):
        assert set(label) == {"text", "at"} and label["text"].strip(), (index, label)
        check_place(index, label["at"], map_ids)
        assert "schematic" not in step, (index, "a schematic has no map labels")


def validate_mission(mission, illustrated):
    index = mission["level"]
    brief = mission["briefing"]
    scene = brief.get("dialogue", {})
    cast = set(scene.get("cast", []))
    brief_lines = scene.get("lines", [])
    epilogue = mission["debrief"].get("dialogue", [])
    if illustrated:
        assert len(brief_lines) >= 2 and epilogue, f"Mission {index}: missing story"
        assert cast == {line["portrait"] for line in brief_lines}, f"Mission {index}: cast mismatch"
        assert PLAYER in cast, f"Mission {index}: the player never speaks in the briefing"
        assert brief.get("officer", "") in CAST["characters"], f"Mission {index}: unknown officer"
    else:
        assert not (scene or epilogue or "dialogue" in brief.get("pages", [])), (index, "dialogue needs a story cast")
    assert set(brief.get("pages", [])) <= PAGE_KINDS, f"Mission {index}: unknown page kind"
    for room in {scene.get("room"), mission["debrief"].get("room")} - {None}:
        assert room in ROOMS, f"Mission {index}: unknown room {room}"
    for conversation in (brief_lines, epilogue):
        listeners = {line["portrait"] for line in conversation} - {PLAYER}
        for line in conversation:
            assert line["portrait"] in PORTRAITS, (index, line)
            assert line["speaker"].strip() and line["text"].strip(), (index, line)
            if line["portrait"] == PLAYER:
                assert line["listener"] in listeners, (index, line)
            if "expression" in line:
                check_expression(line["portrait"], line["expression"])
            if "listenerExpression" in line:
                listener = line["listener"] if line["portrait"] == PLAYER else PLAYER
                check_expression(listener, line["listenerExpression"])
    assert all(mission["debrief"][key].strip() for key in ("win", "lose")), index

    entities = {entity["id"]: entity for entity in mission["entities"]}
    arrivals = mission["entities"] + mission.get("waves", [])
    groups = {item["group"] for item in mission["entities"] + mission.get("fields", []) if "group" in item}
    units = {item["id"] for item in arrivals} | groups
    navs = {item["id"] for item in mission.get("navs", [])}
    map_ids = units | navs | {"start"}
    assert brief["steps"] and (not scene or scene["focus"] in map_ids), index
    for step in brief["steps"]:
        refs = set(step.get("show", [])) | set(step.get("route", []))
        if "focus" in step:
            refs.add(step["focus"])
        assert step["caption"].strip() and refs <= map_ids, (index, step, refs - map_ids)
        check_camera_and_labels(index, step, map_ids)
        if "schematic" in step:
            asset = entities[step["focus"]]["asset"]
            check_art(art(f'Schematics/{asset}-{step["schematic"]}.png'), transparent=True)

    objectives = mission["objectives"]
    objective_ids = {item["id"] for item in objectives}
    assert objectives and len(objective_ids) == len(objectives), index
    friendly_pilots = []
    for wave in mission.get("waves", []):
        name, count = wave.get("name"), wave.get("count", 1)
        callsigns = wave.get("callsigns")
        if callsigns is not None:
            assert len(callsigns) == count and all(call.strip() for call in callsigns), (index, wave)
        elif name:
            callsigns = [name] if count == 1 else [f"{name} {seat + 2}" for seat in range(count)]
        if wave["team"] == "friend":
            friendly_pilots.extend(callsigns or [])
    callsigns = set(friendly_pilots)
    for wave in mission.get("waves", []):
        callsigns.update(wave.get("callsigns", []))
        if wave.get("name"):
            callsigns.add(wave["name"])
            callsigns.update(f'{wave["name"]} {seat + 2}' for seat in range(wave.get("count", 1)))
    for wave in mission.get("waves", []):
        verb, _, target = wave.get("order", "attack").partition(":")
        assert verb in ORDERS, (index, wave)
        kind = ORDERS[verb]
        assert (kind is None) == (not target), (index, wave)
        if kind == "unit":
            assert target in units | callsigns, (index, wave)
        elif kind == "navs":
            assert set(target.split(",")) <= navs, (index, wave)
    for objective in objectives:
        assert set(objective.get("after", [])) <= objective_ids - {objective["id"]}, (index, objective)
        assert set(objective.get("targets", [])) <= units, (index, objective)
        assert set(objective.get("navs", [])) <= navs, (index, objective)
    # Events (level format v2): every name they use exists, and every held
    # unit has an event that spawns it. The mission runtime checks types,
    # triggers and actions (Tools/UnitChecks.m).
    named = units | set(friendly_pilots)
    # Units with an "arrival" spawn themselves; other held units need an event.
    held = {item["id"] for item in arrivals if item.get("hold") and "arrival" not in item}
    spawned_by_events = set()

    def check_when(when):
        for key, value in when.items():
            if key in ("all", "any"):
                for sub in value:
                    check_when(sub)
            elif key == "not":
                check_when(value)
            elif key == "objective":
                assert value in objective_ids, (index, when)
            elif key == "nav":
                assert value in navs, (index, when)
            elif key in ("spawned", "destroyed", "attacked", "scanned", "disabled", "captured"):
                assert set([value] if isinstance(value, str) else value) <= named, (index, when)

    for item in arrivals:
        for cue in ("arrival", "departure"):
            if cue in item:
                check_when(item[cue]["when"])
    for wave in mission.get("waves", []):
        assert "mothership" not in wave or wave["mothership"] in entities, (index, wave)
    for event in mission.get("events", []):
        check_when(event["when"])
        for action in event["do"]:
            (kind, value), = action.items()
            if kind == "spawn":
                names = [value] if isinstance(value, str) else value
                assert set(names) <= held, (index, action)
                spawned_by_events.update(names)
            elif kind == "radio":
                lines = value["text"] if isinstance(value["text"], list) else [value["text"]]
                assert lines and all(isinstance(line, str) and line.strip() for line in lines), (index, action)
                assert value["from"].strip(), (index, action)
            elif kind == "set_team":
                assert set(value) <= named, (index, action)
            elif kind == "destroy":
                assert set([value] if isinstance(value, str) else value) <= named, (index, action)
    assert held <= spawned_by_events, (index, held - spawned_by_events)
    return len(brief_lines) + len(epilogue), cast | {line["portrait"] for line in epilogue}


def load_levels(game):
    levels = {}
    for path in sorted((game / "Levels").glob("*.json")):
        level = json.loads(path.read_text())
        assert level.get("name") == path.stem, f"{path}: name differs from the file name"
        assert level.get("title", "").strip(), f"{path}: no title"
        levels[path.stem] = level
    assert levels, f"{game}: no levels"
    return levels


def validate_radio(game, levels):
    path = game / "Audio/Radio/catalog.json"
    if not path.is_file():
        return
    catalog = json.loads(path.read_text())
    lines = catalog["lines"]
    assert isinstance(lines, list) and catalog["language"].strip(), path
    captions = {"{#" + line["key"] + "}" for line in lines}
    files = {line["file"] for line in lines}
    assert len(captions) == len(lines) == len(files), f"{path}: duplicate caption or recording"
    used = set()
    for level in levels.values():
        for event in level.get("events", []):
            for action in event["do"]:
                if "radio" in action:
                    text = action["radio"]["text"]
                    used.update(text if isinstance(text, list) else [text])
    assert captions <= used, f"{path}: unused recordings {captions - used}"
    for line in lines:
        assert line["text"].strip() and 0.5 < line["durationSeconds"] < 8, line
        assert Path(line["file"]).name == line["file"] and (path.parent / line["file"]).is_file(), line
    assert files == {item.name for item in path.parent.glob("*.wav")}, f"{path}: orphan recording"
    strings = json.loads((game / "Strings/en.json").read_text())["strings"]
    assert all(strings[line["key"]] == line["text"] for line in lines), f"{path}: captions differ from recordings"
    print(f"{game.name}: validated {len(lines)} radio recordings and their event captions")



def validate_continuity(entries, rules, characters):
    """Check authored speaking windows and required returns in campaign order.

    A remote call counts as an appearance; rescued characters can first speak
    during their rescue briefing. References to absent people are still allowed.
    These constraints do not attempt to judge the meaning of dialogue text.
    """
    positions = {entry["level"]: i for i, entry in enumerate(entries)}
    phases = {"briefing": 0, "debrief": 1}

    def position(scene):
        assert scene["level"] in positions, f"Continuity: unknown level {scene['level']}"
        assert scene["phase"] in phases, f"Continuity: unknown phase {scene['phase']}"
        return positions[scene["level"]] * 2 + phases[scene["phase"]]

    appearances = {name: set() for name in characters}
    for i, entry in enumerate(entries):
        conversations = (entry["briefing"]["dialogue"]["lines"], entry["debrief"]["dialogue"])
        for phase, lines in enumerate(conversations):
            for line in lines:
                # Player replies keep the listener visible on stage too.
                for name in (line["portrait"], line.get("listener")):
                    if name is not None:
                        assert name in appearances, f"Continuity: unknown character {name}"
                        appearances[name].add(i * 2 + phase)
    for name, rule in rules["characters"].items():
        assert name in appearances, f"Continuity: unknown character {name}"
        first = position(rule["availableFrom"])
        last = position(rule["unavailableFrom"]) if "unavailableFrom" in rule else len(entries) * 2
        assert first < last, f"Continuity: inverted speaking window for {name}"
        seen = appearances[name]
        assert first in seen, f"Continuity: missing introduction for {name}"
        assert all(first <= scene < last for scene in seen), f"Continuity: {name} appears outside speaking window"
        returns = rule.get("returns", [])
        assert len(returns) == len(set(returns)), f"Continuity: duplicate return for {name}"
        for level in returns:
            assert level in positions, f"Continuity: unknown return level {level}"
            assert positions[level] > first // 2, f"Continuity: {name} must return after introduction"
            assert any(scene // 2 == positions[level] for scene in seen), f"Continuity: missing {name} in {level}"


def validate_game(game):
    manifest = game / "game.json"
    if manifest.is_file() and json.loads(manifest.read_text()).get("mode") == "local":
        return
    levels = load_levels(game)
    validate_radio(game, levels)
    campaign_file = game / "Campaign/campaign.json"
    if not campaign_file.is_file():
        print(f"{game.name}: validated {len(levels)} levels (no campaign)")
        return
    campaign = json.loads(campaign_file.read_text())
    defaults = campaign["storyDefaults"]
    illustrated = "dialogue" in defaults["briefingPages"] or (game / "Story/characters.json").is_file()
    load_game(game, illustrated)
    entries = campaign["missions"]
    names = [entry["level"] for entry in entries]
    assert len(set(names)) == len(names), f"{game.name}: a level appears twice in the campaign"
    assert set(names) <= set(levels), f"{game.name}: unknown levels {set(names) - set(levels)}"
    practice = campaign.get("freeFlights", [])
    assert len(set(practice)) == len(practice) and set(practice) <= levels.keys() - set(names), (game.name, practice)
    for name in practice:
        level = levels[name]
        assert not level.get("objectives") and not level.get("timeLimit"), (game.name, name)
        assert level["rules"]["succeedWhenObjectivesDone"] is False, (game.name, name)
    expected = list(range(1, len(entries) + 1))
    assert [index for chapter in campaign["story"]["chapters"] for index in chapter["missions"]] == expected
    if illustrated:
        assert defaults["officer"] in CAST["characters"] and defaults["room"] in ROOMS
    assert set(defaults["briefingPages"]) <= PAGE_KINDS
    for name, room in ROOMS.items():
        width, height = room_size(art(f'{room["image"]}.jpg'))
        assert room["size"] == [width, height], f"Room {name}: size differs from its art"
        bezel = room.get("bezel", [])
        assert (not bezel and "board" not in room) or len(bezel) >= 3, name
        assert room.get("board", {}).get("style", "holographic") in ("holographic", "blackboard"), name
        assert all(0 <= x <= width and 0 <= y <= height for x, y in bezel), name
    for character in CAST["characters"].values():
        assert character["faces"] in ("left", "right") and character["name"].strip(), character
    for portrait in PORTRAITS:
        check_art(art(f"{portrait}.png"), transparent=True)
    continuity = game / "Story/continuity.json"
    if continuity.is_file():
        validate_continuity(entries, json.loads(continuity.read_text()), CAST["characters"])
    beats, cast = 0, set()
    for entry in entries:
        count, speakers = validate_mission({**levels[entry["level"]], **entry}, illustrated)
        beats += count
        cast |= speakers
    assert cast == PORTRAITS, f"Unused cast: {PORTRAITS - cast}"
    print(f"{game.name}: validated {len(levels)} levels, {len(entries)} missions, "
          f"{len(cast)} illustrated speakers and {beats} story beats")


def main():
    # Match Tools/flight-packs.sh: a flight pack declares a module or manifest.
    games = sorted(path for path in (ROOT / "Games").iterdir()
                   if (path / "Game").is_dir() or (path / "game.json").is_file())
    assert games, "no flight packs in Games/"
    for game in games:
        validate_game(game)


if __name__ == "__main__":
    main()
