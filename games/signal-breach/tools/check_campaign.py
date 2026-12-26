"""Check the authored plans, native deck data and optionally an assembled game."""
import argparse
import base64
import json
import math
from pathlib import Path
import plistlib
from PIL import Image

from build_campaign import OUT, geometry, plans
from campaign_lighting import light_field, RANGE
from campaign_shell import bake_shell
from campaign_wear import SIZE
from cold_return_props import VERTEX
from prop_campaign import curves


def require(condition, message):
    if not condition:
        raise ValueError(message)


def check_routes(grid, title):
    # Closed shutters can be opened from an adjacent tile. Require all floor
    # to be connected with them open, without relying on diagonal corner cuts.
    width = grid["width"]
    floor = {(i % width, i // width) for i, t in enumerate(grid["tiles"]) if t in ".E"}
    spawns = [tuple(unit[:2]) for unit in grid["units"]]
    require(len(set(spawns)) == len(spawns) and set(spawns) <= floor, f"{title}: spawns")
    queue = [spawns[grid["corporal"]]]
    unseen = floor.difference(queue)
    for x, z in queue:
        for cell in ((x+1, z), (x-1, z), (x, z+1), (x, z-1)):
            if cell in unseen:
                unseen.remove(cell)
                queue.append(cell)
    require(not unseen, f"{title}: isolated tiles {sorted(unseen)}")
    for x, z, _ in grid["destinations"]:
        require((x, z) in floor and (x, z) not in spawns, f"{title}: goal at {x},{z}")


def check_spans(data, count, title):
    require(0 < len(data) <= 512*1024, f"{title}: patch data size")
    controls = base64.b64decode(data, validate=True)
    spans, tail = divmod(len(controls), 9*VERTEX.size)
    require(spans and not tail and count+81*spans <= 65535, f"{title}: invalid Q3 spans")
    for point in VERTEX.iter_unpack(controls):
        require(all(abs(v) <= 1024 for v in point) and
                math.isclose(math.hypot(*point[3:6]), 1., abs_tol=1e-5) and
                all(0 < v < 1 for v in point[6:8]), f"{title}: invalid patch control")
    return spans


def check_deck(source, deck):
    plan = geometry(source)
    title = source["title"]
    for key in ("schema", "location", "briefing", "tactics", "art", "door", "spots", "signs"):
        require(plan.get(key) == deck.get(key), f"{title}: stale {key}, rebuild campaign")
    check_routes(deck["tactics"], title)
    roles = {row[0] for row in deck["art"]}
    require(deck["radiosity"]["range"] == RANGE, f"{title}: stale lighting range")
    bake_shell(source, plan, light_field(source, plan))
    walls = deck.get("wallMeshes", {})
    require(0 < len(walls) <= 12 and walls == plan["wallMeshes"], f"{title}: stale hull or portal")
    for role, data in walls.items():
        check_spans(data, 0, title)
        roles.add(role)
    if "door" in deck:
        roles.add(deck["door"]["material"])
    roles.update({r + "-emit" for r in roles if r.startswith(("lights/", "pressure/"))})
    charts = deck["radiosity"]["charts"]
    require(0 < len(charts) == len(deck["art"]) <= 2304, f"{title}: lightmap face count")
    for chart in charts:
        require(len(chart) == 6 and all(len(uv) == 4 and 0 <= uv[0] <= uv[2] <= 1
                                        and 0 <= uv[1] <= uv[3] <= 1 for uv in chart), f"{title}: lightmap UVs")
    require(0 < len(deck["propMeshes"]) <= 32, f"{title}: equipment batches")
    expected = sum((len(rows)//2)*(len(rows[0])//2) for prop in plan["props"]
                   for _, rows in curves(prop["model"]))
    total = 0
    for mesh in deck["propMeshes"]:
        require(len(mesh["vertices"]) <= 4*1024**2 and len(mesh["indices"]) <= 1024**2,
                f"{title}: batch size")
        vertices = base64.b64decode(mesh["vertices"], validate=True)
        indices = base64.b64decode(mesh["indices"], validate=True)
        count, tail = divmod(len(vertices), VERTEX.size)
        require(0 < count <= 65535 and not tail and indices and len(indices) % 6 == 0
                and max(memoryview(indices).cast("H")) < count, f"{title}: invalid triangles")
        if "patchDef2" in mesh:
            total += check_spans(mesh["patchDef2"], count, title)
    require(total == expected, f"{title}: expected {expected} Q3 spans, got {total}")
    roles.add("industrial/prop-detail")
    return roles


def check_bundle(app, files):
    mac = (app / "Contents").is_dir()
    base = app / "Contents" if mac else app
    info = plistlib.loads((base / "Info.plist").read_bytes())
    require(info.get("CFBundleIdentifier") == "com.corepunch.spacefight.signalbreach"
            and info.get("FSDefaultGame") == "SignalBreach" and "ColdReturnDevelopment" not in info,
            "Incorrect game or private build")
    if not mac:
        require(info["UIDeviceFamily"] == [1] and info["UISupportedInterfaceOrientations"] ==
                ["UIInterfaceOrientationPortrait"], "Expected portrait iPhone build")
    for path in app.rglob("*"):
        require(path.name not in {"materials.json", "cold-return.json", "cold-return-lightmap.png",
                                  "Andromeda-v1", "ts_andromeda"}
                and not path.name.startswith(("walls_u_", "floors_u_", "lights_u_")),
                f"Private resource in bundle: {path}")
    resources = base / "Resources" if mac else base
    packed = resources / "games/signal-breach/environment/campaign"
    require({p.name for p in packed.iterdir()} == files, "Campaign bundle inventory mismatch")
    for name in files:
        require((OUT / name).read_bytes() == (packed / name).read_bytes(), f"Stale bundle file: {name}")


def check(app=None):
    missions = plans()
    titles = [m["title"] for m in missions]
    require(len(set(titles)) == len(titles) == 10 and
            titles == json.loads((OUT / "missions.json").read_text()), "Campaign order")
    files = {"missions.json", "finishes.json"}
    roles = set()
    for i, mission in enumerate(missions, 1):
        name = f"{i:02}.json"
        roles.update(check_deck(mission, json.loads((OUT / name).read_text())))
        files.update((name, f"{i:02}-light.png"))
    finishes = json.loads((OUT / "finishes.json").read_text())
    require(roles == finishes.keys(), f"Material mismatch: {roles ^ finishes.keys()}")
    for name in finishes.values():
        require(Path(name).name == name and name.endswith(".png"), f"Invalid texture name: {name}")
        files.add(name)
    require({p.name for p in OUT.iterdir()} == files, "Unexpected or missing campaign files")
    for name in files:
        if name.endswith(".png"):
            with Image.open(OUT / name) as image:
                if name.endswith("-light.png"):
                    require(image.size == (512, 512), f"Invalid lightmap: {name}")
                if name == finishes["industrial/prop-detail"]:
                    require(image.size == (SIZE, SIZE), f"Invalid equipment atlas: {name}")
                image.verify()
    if app:
        check_bundle(app, files)
    print(f"Verified {len(missions)} missions, {len(roles)} materials, {len(files)} files in {app or OUT}")


if __name__ == "__main__":
    cli = argparse.ArgumentParser(description=__doc__)
    cli.add_argument("--app", type=Path)
    check(cli.parse_args().app)
