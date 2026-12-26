"""Compare native stock playback on the same rendered city walk."""

import argparse
import math
from pathlib import Path
import plistlib
import statistics


LEGS = ("03-outbound-ticks", "04-return-ticks")
STAGES = (
    "00-target-before-world", "01-first-completed-frame",
    "03-completed-populated-route", "04-completed-return",
    "05-after-teardown", "06-after-target-release",
)


def load(report, name):
    with (report / name).open("rb") as stream:
        return plistlib.load(stream)


def check_pose(old, typed, maximum):
    for key in ("semantic", "contacts", "transitioning"):
        assert old[key] == typed[key], (key, old[key], typed[key])
    phase = abs(old["phase"] - typed["phase"])
    maximum["phase"] = max(maximum["phase"], min(phase, 1 - phase))
    maximum["travel"] = max(maximum["travel"], abs(old["travel"] - typed["travel"]))
    old_tracks, typed_tracks = (sorted(pose["tracks"], key=lambda track: track["key"]) for pose in (old, typed))
    for a, b in zip(old_tracks, typed_tracks, strict=True):
        assert a["key"] == b["key"], (a, b)
        for key in ("elapsed", "duration", "weight", "speed"):
            maximum["track"] = max(maximum["track"], abs(a[key] - b[key]))
    local = max(abs(a - b) for a, b in zip(old["local"], typed["local"], strict=True))
    points = max(math.dist(old["worldPoints"][i:i + 3], typed["worldPoints"][i:i + 3])
                 for i in range(0, len(old["worldPoints"]), 3))
    assert math.isfinite(local) and math.isfinite(points)
    maximum["local"] = max(maximum["local"], local)
    maximum["jointMetres"] = max(maximum["jointMetres"], points)


def continuity(root):
    legacy, typed = (load(root / f"{arm}-continuity", "continuity.plist") for arm in ("legacy", "typed"))
    counts = {}
    for leg in LEGS:
        maximum = dict.fromkeys(("rootMetres", "phase", "travel", "track", "local", "jointMetres"), 0.0)
        remounts = dict(maximum)
        remount_count = contacts = 0
        modes = set()
        for step, (old, candidate) in enumerate(zip(legacy[leg], typed[leg], strict=True), 1):
            maximum["rootMetres"] = max(maximum["rootMetres"], math.dist(old["position"], candidate["position"]))
            contacts += old["player"]["contacts"]
            modes.add(old["player"]["semantic"])
            try:
                check_pose(old["player"], candidate["player"], maximum)
                actors = old["remounts"].keys()
                assert actors == candidate["remounts"].keys(), (list(actors), list(candidate["remounts"]))
                for identity in actors:
                    check_pose(old["remounts"][identity], candidate["remounts"][identity], remounts)
                    remount_count += 1
            except (AssertionError, ValueError) as error:
                raise AssertionError(f"{leg} rendered step {step}: {error}") from error
        counts[leg] = remount_count
        print("CONTINUITY", leg, "rendered", len(legacy[leg]), "contacts", contacts, "actions", sorted(modes),
              "matchedNpcRemounts", remount_count, "playerMax", maximum, "remountMax", remounts, flush=True)
        assert contacts > 0 and "walk" in modes
        assert maximum["rootMetres"] <= 1e-5
        for errors in (maximum, remounts):
            assert errors["phase"] <= 1e-6 and errors["track"] <= 1e-6 and errors["travel"] <= 1e-6, errors
            assert errors["local"] <= .003 and errors["jointMetres"] <= .003, errors
    assert counts[LEGS[1]] > 0, "return never rendered a remounted city resident"


def summary(root):
    failures = []
    reference = None
    for name in ("missing", "stale", "legacy1", "typed1", "typed2", "legacy2", "legacy3", "typed3"):
        rows = load(root / name, "resident-stages.plist")
        first = rows["stock-playback-at-spawn"]
        print("PROVIDER", name, first, "released", rows["released"], flush=True)
        failures.extend(f"{name} retained {key}" for key, released in rows["released"].items() if not released)
        assert first["typed"] == name.startswith("typed")
        if name in ("missing", "stale"):
            assert first["legacyVisible"] and first["sceneKitPlayers"] == first["activeTracks"] > 0
            continue
        returned = rows["stock-playback-at-return"]
        shape = (tuple(rows[leg]["ticks"] for leg in LEGS), rows["outbound-roster"], returned["cars"], returned["npcs"])
        print("ROSTER", name, "outbound", rows["outbound-roster"], "return", returned["cars"], returned["npcs"], flush=True)
        if reference is None:
            reference = shape
        elif reference != shape:
            failures.append(f"{name} route ticks or roster differ from legacy1: {shape} vs {reference}")
        for leg in LEGS:
            print("ROUTE", name, leg, rows[leg], flush=True)
        for stage in STAGES:
            print("MEM", name, stage,
                  *(rows[stage][key] for key in ("physicalBytes", "mallocLiveBytes", "deviceAllocatedBytes")), flush=True)
    for arm in ("legacy", "typed"):
        rows = [load(root / f"{arm}{i}", "resident-stages.plist") for i in range(1, 4)]
        for leg in LEGS:
            assert len({row[leg]["ticks"] for row in rows}) == 1
            for kind in ("tickMs", "synchronousFrameMs"):
                print("TIMING", arm, leg, kind,
                      {key: round(statistics.median(row[leg][kind][key] for row in rows), 3)
                       for key in ("p50", "p95", "p99", "max", "over16ms")},
                      "worstMs", round(max(row[leg][kind]["max"] for row in rows), 3), flush=True)
    assert not failures, failures


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("root", type=Path)
    parser.add_argument("mode", choices=("continuity", "summary"))
    args = parser.parse_args()
    {"continuity": continuity, "summary": summary}[args.mode](args.root)
